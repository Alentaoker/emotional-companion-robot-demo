import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { fileIo } from '@kit.CoreFileKit';
import { media } from '@kit.MediaKit';
import { rcp } from '@kit.RemoteCommunicationKit';
import type { ApiConfig } from '../../models/ProviderConfig';
import { MAX_AUDIO_BYTES, closeFile, removeFile } from './ProviderAudioFiles';
import { assertSuccess, closeSession, createDirectSession, decodeText, endpoint, headers, requireModel } from './ProviderHttp';

interface SpeechRequestBody {
  model: string;
  voice: string;
  input: string;
  response_format: string;
}

interface VolcAudioParams {
  format: string;
  sample_rate: number;
}

interface VolcSpeechParameters {
  text: string;
  speaker: string;
  audio_params: VolcAudioParams;
}

interface VolcSpeechRequest {
  req_params: VolcSpeechParameters;
}

interface VolcSpeechPacket {
  code: number;
  data?: string | null;
}

const VOLC_SPEECH_ROUTE = '/api/v3/tts/unidirectional';
const VOLC_SPEECH_ORIGIN = 'https://openspeech.bytedance.com';
const VOLC_SPEECH_URL = `${VOLC_SPEECH_ORIGIN}${VOLC_SPEECH_ROUTE}`;
const VOLC_MOCK_KEY = 'companion-mock-key';

function volcSpeechUrl(override: string): string {
  const url = override.trim().replace(/\/+$/, '');
  if (!url || url === VOLC_SPEECH_ORIGIN || url === VOLC_SPEECH_URL) {
    return VOLC_SPEECH_URL;
  }
  const loopback = /^(http:\/\/(?:localhost|127\.0\.0\.1|\[::1\])(?::\d{1,5})?)(?:\/api\/v3\/tts\/unidirectional)?$/.exec(url);
  if (!loopback) {
    throw new Error('豆包语音使用官方 HTTPS 接口，本机测试仅接受环回 HTTP 地址。');
  }
  return `${loopback[1]}${VOLC_SPEECH_ROUTE}`;
}

function volcSpeechError(code: number): Error {
  if (code === 45000030) {
    return new Error('豆包语音未获资源授权（45000030），请在 API Key 所属项目开通对应的语音合成模型。');
  }
  if (code === 40402003) {
    return new Error('豆包语音朗读文本过长（40402003）。');
  }
  if (code === 45000000) {
    return new Error('豆包语音请求失败（45000000），请检查音色授权、资源 ID 和服务配置。');
  }
  if (code === 55000000) {
    return new Error('豆包语音服务暂时不可用（55000000），请稍后重试。');
  }
  return new Error(`豆包语音合成失败（${code}），请检查资源 ID、音色和服务配额。`);
}

function assertVolcSuccess(response: rcp.Response): void {
  for (const name of Object.keys(response.headers)) {
    if (name.toLowerCase() !== 'x-api-status-code') {
      continue;
    }
    const value = response.headers[name];
    const code = Number(Array.isArray(value) ? value[0] : value);
    if (Number.isFinite(code) && code !== 0 && code !== 20000000) {
      throw volcSpeechError(code);
    }
  }
  const status = response.statusCode;
  if (status === 400 || status === 403 || status >= 500) {
    let packet: VolcSpeechPacket | undefined;
    if (response.body && response.body.byteLength <= 16384) {
      try {
        packet = JSON.parse(decodeText(response.body)) as VolcSpeechPacket;
      } catch {
        // An HTTP gateway can return an ordinary HTML error page.
      }
    }
    if (packet && typeof packet.code === 'number' && packet.code !== 0 && packet.code !== 20000000) {
      throw volcSpeechError(packet.code);
    }
  }
  assertSuccess(status, '豆包语音');
}

function speechFileExtension(body: ArrayBuffer): string {
  const bytes = new Uint8Array(body);
  if (bytes.byteLength >= 16) {
    if (bytes[0] === 0x52 && bytes[1] === 0x49 && bytes[2] === 0x46 && bytes[3] === 0x46 &&
      bytes[8] === 0x57 && bytes[9] === 0x41 && bytes[10] === 0x56 && bytes[11] === 0x45) {
      return 'wav';
    }
    const id3 = bytes[0] === 0x49 && bytes[1] === 0x44 && bytes[2] === 0x33;
    const mp3Frame = bytes[0] === 0xff && (bytes[1] & 0xe0) === 0xe0 && (bytes[1] & 0x06) !== 0;
    if (id3 || mp3Frame) {
      return 'mp3';
    }
  }
  throw new Error('朗读 API 没有返回可播放的 WAV 或 MP3 音频。');
}

function collectVolcSpeech(body: ArrayBuffer): ArrayBuffer {
  if (body.byteLength > MAX_AUDIO_BYTES * 2) {
    throw new Error('豆包语音回复过长，请缩短需要朗读的内容。');
  }
  const text = util.TextDecoder.create('utf-8').decodeToString(new Uint8Array(body)).trim();
  const chunks: Uint8Array[] = [];
  const base64 = new util.Base64Helper();
  let byteLength = 0;
  const collect = (packet: VolcSpeechPacket): void => {
    if (!packet || typeof packet.code !== 'number') {
      throw new Error('豆包语音返回了无法识别的响应。');
    }
    // New audio packets use code 0. The V3 transport can end with code 20000000 and null data.
    if (packet.code !== 0 && packet.code !== 20000000) {
      throw volcSpeechError(packet.code);
    }
    if (typeof packet.data !== 'string' || !packet.data) {
      return;
    }
    let bytes: Uint8Array;
    try {
      bytes = base64.decodeSync(packet.data);
    } catch {
      throw new Error('豆包语音返回了无效的音频数据。');
    }
    byteLength += bytes.byteLength;
    if (byteLength > MAX_AUDIO_BYTES) {
      throw new Error('豆包语音回复过长，请缩短需要朗读的内容。');
    }
    chunks.push(bytes);
  };
  let packet: VolcSpeechPacket | undefined;
  try {
    packet = JSON.parse(text) as VolcSpeechPacket;
  } catch {
    // Audio normally arrives as a sequence of JSON lines.
  }
  if (packet) {
    collect(packet);
  } else {
    for (const line of text.split('\n')) {
      const trimmed = line.trim();
      const payload = trimmed.startsWith('data:') ? trimmed.slice(5).trim() : trimmed;
      if (!payload || payload === '[DONE]' || trimmed.startsWith('event:') || trimmed.startsWith(':')) {
        continue;
      }
      let decoded: VolcSpeechPacket;
      try {
        decoded = JSON.parse(payload) as VolcSpeechPacket;
      } catch {
        throw new Error('豆包语音返回的数据格式无法读取。');
      }
      collect(decoded);
    }
  }
  if (byteLength < 16) {
    throw new Error('豆包语音没有返回可播放的音频。');
  }
  const joined = new Uint8Array(byteLength);
  let offset = 0;
  for (const chunk of chunks) {
    joined.set(chunk, offset);
    offset += chunk.byteLength;
  }
  return joined.buffer;
}

export class SpeechSynthesisService {
  private readonly context: common.UIAbilityContext;
  private speechRevision: number = 0;
  private speechSession?: rcp.Session;
  private playbackAbort?: () => void;

  constructor(context: common.UIAbilityContext) {
    this.context = context;
    // Remove playback files left by an interrupted app process.
    try {
      for (const name of fileIo.listFileSync(this.context.cacheDir)) {
        if (/^companion-tts-\d+\.(?:wav|mp3)$/.test(name)) {
          removeFile(`${this.context.cacheDir}/${name}`);
        }
      }
    } catch {
      // Standard cache access will be attempted when the user requests playback.
    }
  }

  async speak(config: ApiConfig, text: string): Promise<void> {
    if (config.ttsProvider === 'volcengine') {
      await this.speakVolc(config, text);
      return;
    }
    const url = endpoint(config.ttsBaseUrl, '/audio/speech', '朗读');
    const model = requireModel(config.ttsModel, '朗读');
    const voice = config.ttsVoice.trim();
    if (!voice) {
      throw new Error('请在设置中填写朗读音色。');
    }
    if (!text.trim()) {
      return;
    }
    const revision = ++this.speechRevision;
    this.cancelActiveSpeech();
    const payload: SpeechRequestBody = { model: model, voice: voice, input: text, response_format: 'wav' };
    const request = new rcp.Request(url, 'POST',
      headers(config.ttsKey, 'application/json', 'audio/wav, audio/mpeg, application/octet-stream'), JSON.stringify(payload));
    const result = await this.requestSpeech(url, request, revision, '朗读 API');
    if (!result || revision !== this.speechRevision) {
      return;
    }
    assertSuccess(result.statusCode, '朗读');
    const audio = result.body;
    if (!audio || audio.byteLength > MAX_AUDIO_BYTES) {
      throw new Error('朗读 API 没有返回可播放的音频。');
    }
    await this.playSpeech(audio, revision, speechFileExtension(audio));
  }

  private async speakVolc(config: ApiConfig, text: string): Promise<void> {
    if (!text.trim()) {
      return;
    }
    const speaker = config.ttsVoice.trim();
    if (!speaker) {
      throw new Error('请在设置中填写豆包语音音色 ID。');
    }
    const url = volcSpeechUrl(config.ttsBaseUrl);
    const key = config.ttsKey.trim();
    if (url !== VOLC_SPEECH_URL && key !== VOLC_MOCK_KEY) {
      throw new Error('本机豆包语音测试只能使用测试凭据。');
    }
    if (!key) {
      throw new Error('请在设置中填写豆包语音 API Key。');
    }
    const revision = ++this.speechRevision;
    this.cancelActiveSpeech();
    const params: VolcSpeechParameters = { text: text, speaker: speaker, audio_params: { format: 'mp3', sample_rate: 24000 } };
    const body: VolcSpeechRequest = { req_params: params };
    const requestHeaders: rcp.RequestHeaders = {
      'content-type': 'application/json',
      'cache-control': 'no-store',
      'X-Api-Key': key,
      'X-Api-Resource-Id': config.ttsModel.trim() || 'seed-tts-2.0',
      'X-Api-Request-Id': util.generateRandomUUID()
    };
    const request = new rcp.Request(url, 'POST', requestHeaders, JSON.stringify(body));
    const response = await this.requestSpeech(url, request, revision, '豆包语音');
    if (!response || revision !== this.speechRevision) {
      return;
    }
    assertVolcSuccess(response);
    if (!response.body) {
      throw new Error('豆包语音没有返回可播放的音频。');
    }
    const audio = collectVolcSpeech(response.body);
    await this.playSpeech(audio, revision, speechFileExtension(audio));
  }

  private async requestSpeech(url: string, request: rcp.Request, revision: number, service: string):
    Promise<rcp.Response | undefined> {
    const session = createDirectSession(url);
    this.speechSession = session;
    try {
      return await session.fetch(request);
    } catch {
      if (revision !== this.speechRevision) {
        return undefined;
      }
      throw new Error(`连接${service}失败，请检查网络和朗读设置。`);
    } finally {
      if (this.speechSession === session) {
        this.speechSession = undefined;
        closeSession(session);
      }
    }
  }

  private async playSpeech(audio: ArrayBuffer, revision: number, extension: string): Promise<void> {
    const player = await media.createAVPlayer();
    if (revision !== this.speechRevision) {
      await player.release();
      return;
    }
    const path = `${this.context.cacheDir}/companion-tts-${revision}.${extension}`;
    let file: fileIo.File | undefined;
    try {
      const opened = fileIo.openSync(path, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
      file = opened;
      let offset = 0;
      while (offset < audio.byteLength) {
        const bytes = fileIo.writeSync(opened.fd, audio.slice(offset));
        if (bytes <= 0) {
          throw new Error('写入临时朗读音频失败。');
        }
        offset += bytes;
      }
      await new Promise<void>((resolve, reject) => {
        let ended = false;
        const stop = (): void => complete();
        const complete = (error?: Error): void => {
          if (ended) {
            return;
          }
          ended = true;
          if (this.playbackAbort === stop) {
            this.playbackAbort = undefined;
          }
          if (error) {
            reject(error);
          } else {
            resolve();
          }
        };
        const playbackError = (): void => complete(new Error('无法播放这段朗读音频。'));
        this.playbackAbort = stop;
        player.on('error', playbackError);
        player.on('stateChange', (state: media.AVPlayerState): void => {
          if (ended) {
            return;
          }
          if (state === 'initialized') {
            player.prepare().catch(playbackError);
          } else if (state === 'prepared') {
            player.play().catch(playbackError);
          } else if (state === 'completed' || state === 'stopped' || state === 'released') {
            complete();
          }
        });
        try {
          player.fdSrc = { fd: opened.fd, offset: 0, length: audio.byteLength };
        } catch {
          playbackError();
        }
      });
    } finally {
      try {
        await player.release();
      } finally {
        if (file) {
          closeFile(file);
        }
        removeFile(path);
      }
    }
  }

  async stopSpeaking(): Promise<void> {
    this.speechRevision += 1;
    this.cancelActiveSpeech();
  }

  private cancelActiveSpeech(): void {
    if (this.speechSession) {
      const session = this.speechSession;
      this.speechSession = undefined;
      closeSession(session);
    }
    this.playbackAbort?.();
  }
}
