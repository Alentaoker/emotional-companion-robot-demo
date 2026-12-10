import { abilityAccessCtrl, common, Permissions } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { fileIo } from '@kit.CoreFileKit';
import { media } from '@kit.MediaKit';
import { rcp } from '@kit.RemoteCommunicationKit';
import type { ApiConfig } from '../../models/ProviderConfig';
import { MAX_AUDIO_BYTES, closeFile, removeFile } from './ProviderAudioFiles';
import { assertSuccess, closeSession, createDirectSession, decodeText, endpoint, headers, requireModel } from './ProviderHttp';

interface TranscriptResponse {
  text?: string;
}

interface Recording {
  path: string;
  file: fileIo.File;
  recorder: media.AVRecorder;
  startedAt: number;
  stopTask?: Promise<void>;
  timer: number;
}

const MAX_TRANSCRIPT_BYTES = 1024 * 1024;
const MAX_RECORDING_TIME = 60000;
const MIN_RECORDING_TIME = 350;

function parseTranscript(body: ArrayBuffer | undefined, contentType: string): string {
  if (body && body.byteLength > MAX_TRANSCRIPT_BYTES) {
    throw new Error('转写 API 的返回内容过长。');
  }
  const value = body ? decodeText(body) : '';
  let transcript = value;
  if (value && (contentType.includes('json') || value.startsWith('{') || value.startsWith('[') || value.startsWith('"'))) {
    try {
      const parsed = JSON.parse(value) as TranscriptResponse;
      if (!parsed || typeof parsed.text !== 'string') {
        throw new Error('Missing transcript text');
      }
      transcript = parsed.text.trim();
    } catch {
      throw new Error('转写 API 的返回格式无法读取。');
    }
  } else if (contentType.includes('html') || /^\s*<(?:!doctype|html|head|body)/i.test(value)) {
    throw new Error('转写 API 返回了网页，请检查接口地址。');
  }
  if (!transcript) {
    throw new Error('没有识别出文字，可以再说一次。');
  }
  return transcript;
}

function readAudio(path: string): ArrayBuffer {
  const size = fileIo.statSync(path).size;
  if (size < 128 || size > MAX_AUDIO_BYTES) {
    throw new Error('录音内容为空或太长，请重新录制。');
  }
  const file = fileIo.openSync(path, fileIo.OpenMode.READ_ONLY);
  try {
    const output = new Uint8Array(size);
    const chunk = new ArrayBuffer(Math.min(65536, size));
    let offset = 0;
    while (offset < size) {
      const count = fileIo.readSync(file.fd, chunk, { length: Math.min(chunk.byteLength, size - offset) });
      if (count <= 0) {
        throw new Error('读取录音失败，请重新录制。');
      }
      output.set(new Uint8Array(chunk, 0, count), offset);
      offset += count;
    }
    return output.buffer;
  } finally {
    closeFile(file);
  }
}

function multipartRecording(audio: ArrayBuffer, model: string, boundary: string): ArrayBuffer {
  // Model is text in its own form part, never an HTTP header or a file name.
  const encoder = new util.TextEncoder();
  const prefix = encoder.encodeInto(`--${boundary}\r\nContent-Disposition: form-data; name="model"\r\n\r\n` +
    `${model}\r\n--${boundary}\r\nContent-Disposition: form-data; name="response_format"\r\n\r\njson\r\n` +
    `--${boundary}\r\nContent-Disposition: form-data; name="file"; filename="speech.m4a"\r\n` +
    `Content-Type: audio/mp4\r\n\r\n`);
  const suffix = encoder.encodeInto(`\r\n--${boundary}--\r\n`);
  const result = new Uint8Array(prefix.byteLength + audio.byteLength + suffix.byteLength);
  result.set(prefix, 0);
  result.set(new Uint8Array(audio), prefix.byteLength);
  result.set(suffix, prefix.byteLength + audio.byteLength);
  return result.buffer;
}

export class SpeechRecognitionService {
  private readonly context: common.UIAbilityContext;
  private recording?: Recording;
  private recordStarting: boolean = false;
  private recordRevision: number = 0;
  private recognitionSession?: rcp.Session;

  constructor(context: common.UIAbilityContext) {
    this.context = context;
    // Remove a recording left by an interrupted app process.
    removeFile(`${this.context.cacheDir}/companion-transcription.m4a`);
  }

  async startRecording(): Promise<void> {
    if (this.recording || this.recordStarting || this.recognitionSession) {
      throw new Error('上一段语音还在处理。');
    }
    this.recordStarting = true;
    const revision = ++this.recordRevision;
    const path = `${this.context.cacheDir}/companion-transcription.m4a`;
    let file: fileIo.File | undefined;
    let recorder: media.AVRecorder | undefined;
    try {
      const permission: Permissions = 'ohos.permission.MICROPHONE';
      const allowed = await abilityAccessCtrl.createAtManager().requestPermissionsFromUser(this.context, [permission]);
      if (allowed.authResults[0] !== 0) {
        throw new Error('请允许麦克风权限后再使用语音转文字。');
      }
      if (revision !== this.recordRevision) {
        throw new Error('已取消录音。');
      }
      file = fileIo.openSync(path, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
      recorder = await media.createAVRecorder();
      const profile: media.AVRecorderProfile = {
        audioBitrate: 64000,
        audioChannels: 1,
        audioCodec: media.CodecMimeType.AUDIO_AAC,
        audioSampleRate: 44100,
        fileFormat: media.ContainerFormatType.CFT_MPEG_4A
      };
      const settings: media.AVRecorderConfig = {
        audioSourceType: media.AudioSourceType.AUDIO_SOURCE_TYPE_MIC,
        profile: profile,
        url: `fd://${file.fd}`
      };
      await recorder.prepare(settings);
      if (revision !== this.recordRevision) {
        throw new Error('已取消录音。');
      }
      await recorder.start();
      if (revision !== this.recordRevision) {
        throw new Error('已取消录音。');
      }
      const current: Recording = { path: path, file: file, recorder: recorder, startedAt: Date.now(), timer: -1 };
      current.timer = setTimeout((): void => {
        this.stopCapture(current).catch((): void => {});
      }, MAX_RECORDING_TIME);
      this.recording = current;
    } catch (error) {
      if (recorder) {
        await this.releaseRecorder(recorder);
      }
      if (file) {
        closeFile(file);
      }
      removeFile(path);
      throw error as Error;
    } finally {
      this.recordStarting = false;
    }
  }

  private stopCapture(recording: Recording): Promise<void> {
    clearTimeout(recording.timer);
    if (!recording.stopTask) {
      recording.stopTask = this.stopRecorder(recording.recorder);
    }
    return recording.stopTask;
  }

  private async stopRecorder(recorder: media.AVRecorder): Promise<void> {
    const state = recorder.state;
    if (state === 'stopped') {
      return;
    }
    if (state !== 'started' && state !== 'paused') {
      throw new Error('录音已中断，请重新录制。');
    }
    await recorder.stop();
  }

  private async releaseRecorder(recorder: media.AVRecorder): Promise<void> {
    try {
      await recorder.release();
    } catch {
      // The microphone can be released by the system during interruption.
    }
  }

  private async finishRecording(recording: Recording): Promise<void> {
    try {
      await this.stopCapture(recording);
    } finally {
      await this.releaseRecorder(recording.recorder);
      closeFile(recording.file);
    }
  }

  async stopAndTranscribe(config: ApiConfig): Promise<string> {
    const recording = this.recording;
    if (!recording) {
      throw new Error('没有可转写的录音。');
    }
    this.recording = undefined;
    this.recordStarting = true;
    const revision = this.recordRevision;
    const tooShort = Date.now() - recording.startedAt < MIN_RECORDING_TIME;
    try {
      try {
        await this.finishRecording(recording);
      } catch {
        if (revision !== this.recordRevision) {
          throw new Error('已取消语音转文字。');
        }
        throw new Error(tooShort ? '录音太短，请重新录制。' : '录音已中断，请重新录制。');
      }
      if (revision !== this.recordRevision) {
        throw new Error('已取消语音转文字。');
      }
      if (tooShort) {
        throw new Error('录音太短，请重新录制。');
      }
      const url = endpoint(config.asrBaseUrl, '/audio/transcriptions', '语音转文字');
      const model = requireModel(config.asrModel, '语音转文字');
      const boundary = `CompanionForm${Date.now()}${Math.random().toString(36).slice(2)}`;
      const body = multipartRecording(readAudio(recording.path), model, boundary);
      const request = new rcp.Request(url, 'POST',
        headers(config.asrKey, `multipart/form-data; boundary=${boundary}`, 'application/json, text/plain'), body);
      const session = createDirectSession(url);
      this.recognitionSession = session;
      let result: rcp.Response;
      try {
        result = await session.fetch(request);
      } catch {
        throw new Error(revision === this.recordRevision ? '连接转写 API 失败，请检查网络和设置。' : '已取消语音转文字。');
      } finally {
        if (this.recognitionSession === session) {
          this.recognitionSession = undefined;
          closeSession(session);
        }
      }
      if (revision !== this.recordRevision) {
        throw new Error('已取消语音转文字。');
      }
      assertSuccess(result.statusCode, '语音转文字');
      const contentType = result.headers['content-type'] ?? '';
      return parseTranscript(result.body, contentType.toLowerCase());
    } finally {
      removeFile(recording.path);
      this.recordStarting = false;
    }
  }

  async cancelRecording(): Promise<void> {
    this.recordRevision += 1;
    if (this.recognitionSession) {
      const session = this.recognitionSession;
      this.recognitionSession = undefined;
      closeSession(session);
    }
    const recording = this.recording;
    if (!recording) {
      return;
    }
    this.recording = undefined;
    this.recordStarting = true;
    try {
      await this.finishRecording(recording);
    } catch {
      // The user already cancelled, so no failed recording is presented.
    } finally {
      removeFile(recording.path);
      this.recordStarting = false;
    }
  }
}
