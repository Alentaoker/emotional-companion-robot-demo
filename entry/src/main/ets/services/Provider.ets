import { abilityAccessCtrl, common, Permissions } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { fileIo } from '@kit.CoreFileKit';
import { media } from '@kit.MediaKit';
import { http } from '@kit.NetworkKit';
import { rcp } from '@kit.RemoteCommunicationKit';
import type { ApiConfig } from './AppStore';

export interface PromptMessage {
  role: string;
  content: string;
  imageDataUrl?: string;
}

interface ChatReplyMessage {
  content?: string;
  refusal?: string;
}

interface ChatChoice {
  delta?: ChatReplyMessage;
  message?: ChatReplyMessage;
  finish_reason?: string;
}

interface ChatResponse {
  choices?: ChatChoice[];
}

interface TranscriptResponse {
  text?: string;
}

interface ChatImageUrl {
  url: string;
}

interface ChatContentPart {
  type: string;
  text?: string;
  image_url?: ChatImageUrl;
}

interface ChatRequestMessage {
  role: string;
  content: string | ChatContentPart[];
}

interface ChatRequestBody {
  model: string;
  messages: ChatRequestMessage[];
  stream: boolean;
  max_tokens?: number;
  thinking?: DeepSeekThinking;
}

interface DeepSeekThinking {
  type: string;
}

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

interface Recording {
  path: string;
  file: fileIo.File;
  recorder: media.AVRecorder;
  startedAt: number;
  stopTask?: Promise<void>;
  timer: number;
}

const MAX_AUDIO_BYTES = 8 * 1024 * 1024;
const MAX_CHAT_BYTES = 4 * 1024 * 1024;
const MAX_CHAT_IMAGE_BYTES = 10 * 1024 * 1024;
const MAX_TRANSCRIPT_BYTES = 1024 * 1024;
const CONNECT_TIMEOUT = 15000;
const READ_TIMEOUT = 90000;
const MAX_RECORDING_TIME = 60000;
const MIN_RECORDING_TIME = 350;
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

function endpoint(baseUrl: string, route: string, serviceName: string): string {
  const base = baseUrl.trim().replace(/\/+$/, '');
  if (!/^https?:\/\/[^/\\\s?#@]+(?:\/[^\\\s?#]*)?$/.test(base)) {
    throw new Error(`请在设置中填写有效的${serviceName} API 地址。`);
  }
  if (base.startsWith('http://') && !/^http:\/\/(?:localhost|\[::1\]|127\.\d+\.\d+\.\d+|10\.\d+\.\d+\.\d+|192\.168\.\d+\.\d+|172\.(?:1[6-9]|2\d|3[01])\.\d+\.\d+)(?::\d+)?(?:\/|$)/.test(base)) {
    throw new Error('外部服务请使用 HTTPS。HTTP 适用于本机或内网调试。');
  }
  return base.endsWith(route) ? base : `${base}${route}`;
}

function headers(key: string, contentType: string, accept: string): Record<string, string> {
  const result: Record<string, string> = { 'Content-Type': contentType, 'Accept': accept };
  if (key.trim()) {
    result['Authorization'] = `Bearer ${key.trim()}`;
  }
  return result;
}

function assertSuccess(code: number, serviceName: string): void {
  if (code >= 200 && code < 300) {
    return;
  }
  if (code === 401 || code === 403) {
    throw new Error(`${serviceName} API 鉴权失败（${code}），请检查密钥和权限。`);
  }
  if (code === 402) {
    throw new Error(`${serviceName} API 余额不足（402）。`);
  }
  if (code === 404) {
    throw new Error(`${serviceName} API 地址或模型不可用（404）。`);
  }
  if (code === 429) {
    throw new Error(`${serviceName} API 请求受限（429），请检查服务配额。`);
  }
  if (code >= 300 && code < 400) {
    throw new Error(`${serviceName} API 地址发生跳转（${code}），请填写服务的实际地址。`);
  }
  if (code === 400 || code === 422) {
    throw new Error(`${serviceName} API 请求参数无效（${code}），请检查模型和接口配置。`);
  }
  throw new Error(`${serviceName} API 返回错误（${code}）。`);
}

function requireModel(model: string, serviceName: string): string {
  const cleaned = model.trim();
  if (!cleaned) {
    throw new Error(`请在设置中填写${serviceName}模型。`);
  }
  return cleaned;
}

function isOfficialDeepSeek(url: string): boolean {
  return /^https:\/\/api\.deepseek\.com(?::443)?(?:\/|$)/i.test(url);
}

function isDeepSeekFlash(model: string): boolean {
  return model === 'deepseek-flash' || model === 'deepseek-v4-flash' || model === 'deepseek-v4-flash-vision-exp';
}

export function checkChatImageSupport(baseUrl: string, rawModel: string): void {
  const url = endpoint(baseUrl, '/chat/completions', '对话');
  const model = requireModel(rawModel, '对话');
  if (url.startsWith('http://') &&
    !/^http:\/\/(?:localhost|127\.0\.0\.1|\[::1\])(?::\d{1,5})?\//.test(url)) {
    throw new Error('发送照片需要使用 HTTPS 对话地址。');
  }
  if (isOfficialDeepSeek(url) && !isDeepSeekFlash(model)) {
    throw new Error('当前 DeepSeek 模型不支持照片，请在对话设置中选择 deepseek-flash。');
  }
}

function checkChatImageDataUrl(dataUrl: string): void {
  const prefix = /^data:image\/(?:jpeg|png|gif|webp);base64,/.exec(dataUrl);
  if (!prefix) {
    throw new Error('照片格式无法发送，请重新选择照片。');
  }
  const encoded = dataUrl.substring(prefix[0].length);
  const padding = encoded.endsWith('==') ? 2 : (encoded.endsWith('=') ? 1 : 0);
  if (Math.floor(encoded.length * 3 / 4) - padding > MAX_CHAT_IMAGE_BYTES) {
    throw new Error('照片超过 10 MB，请选择较小的照片。');
  }
  if (encoded.length % 4 !== 0 || !/^[A-Za-z0-9+/]+={0,2}$/.test(encoded)) {
    throw new Error('照片数据无法发送，请重新选择照片。');
  }
}

function chatPayload(url: string, model: string, messages: PromptMessage[], stream: boolean,
  maxTokens?: number): ChatRequestBody {
  const requestMessages = messages.map((message: PromptMessage, index: number): ChatRequestMessage => {
    const imageUrl = message.imageDataUrl;
    if (imageUrl === undefined) {
      return { role: message.role, content: message.content };
    }
    if (message.role !== 'user' || index !== messages.length - 1) {
      throw new Error('照片只能随本次用户消息发送。');
    }
    checkChatImageSupport(url, model);
    checkChatImageDataUrl(imageUrl);
    const parts: ChatContentPart[] = [];
    if (message.content !== '') {
      parts.push({ type: 'text', text: message.content });
    }
    parts.push({ type: 'image_url', image_url: { url: imageUrl } });
    return { role: message.role, content: parts };
  });
  const payload: ChatRequestBody = { model: model, messages: requestMessages, stream: stream };
  if (isOfficialDeepSeek(url) && (isDeepSeekFlash(model) || model === 'deepseek-v4-pro')) {
    payload.thinking = { type: 'disabled' };
  }
  if (maxTokens !== undefined) {
    payload.max_tokens = maxTokens;
  }
  return payload;
}

function createDirectSession(url: string, events?: rcp.HttpEventsHandler): rcp.Session {
  const requestConfiguration: rcp.Configuration = {
    transfer: { autoRedirect: false, timeout: { connectMs: CONNECT_TIMEOUT, transferMs: READ_TIMEOUT } },
    proxy: url.startsWith('http://') ? 'no-proxy' : 'system'
  };
  if (events) {
    requestConfiguration.tracing = { httpEventsHandler: events };
  }
  return rcp.createSession({ requestConfiguration });
}

function decodeText(body: ArrayBuffer): string {
  return util.TextDecoder.create('utf-8').decodeToString(new Uint8Array(body)).trim();
}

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

function closeFile(file: fileIo.File): void {
  try {
    fileIo.closeSync(file);
  } catch {
    // Cleanup may race with a system release.
  }
}

function removeFile(path: string): void {
  try {
    fileIo.unlinkSync(path);
  } catch {
    // The app cache may already have been cleared.
  }
}

function destroyRequest(request: http.HttpRequest): void {
  try {
    request.destroy();
  } catch {
    // The native request may already be closed.
  }
}

function closeSession(session: rcp.Session): void {
  try {
    session.close();
  } catch {
    // A cancelled session may already be closed.
  }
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

class ChatResponseDecoder {
  private readonly decoder: util.TextDecoder = util.TextDecoder.create('utf-8');
  private pendingLine: string = '';
  private eventLines: string[] = [];
  private jsonBody: string = '';
  private seenStream: boolean = false;
  private bytes: number = 0;
  private reply: string = '';
  private readonly onDelta: (delta: string) => void;

  constructor(onDelta: (delta: string) => void) {
    this.onDelta = onDelta;
  }

  push(chunk: ArrayBuffer): void {
    this.bytes += chunk.byteLength;
    if (this.bytes > MAX_CHAT_BYTES) {
      throw new Error('对话回复超过可处理的大小。');
    }
    this.processText(this.decoder.decodeToString(new Uint8Array(chunk), { stream: true }) || '');
  }

  private processText(content: string): void {
    if (!this.seenStream) {
      this.jsonBody += content;
    }
    this.pendingLine += content;
    let index = this.pendingLine.indexOf('\n');
    while (index >= 0) {
      const line = this.pendingLine.slice(0, index).replace(/\r$/, '');
      this.pendingLine = this.pendingLine.slice(index + 1);
      this.processLine(line);
      index = this.pendingLine.indexOf('\n');
    }
  }

  private processLine(line: string): void {
    if (line.startsWith('data:')) {
      this.seenStream = true;
      this.jsonBody = '';
      this.eventLines.push(line.slice(5).replace(/^ /, ''));
    } else if (line.length === 0) {
      this.dispatchEvent();
    }
  }

  private dispatchEvent(): void {
    if (this.eventLines.length === 0) {
      return;
    }
    const payload = this.eventLines.join('\n').trim();
    this.eventLines = [];
    if (!payload || payload === '[DONE]') {
      return;
    }
    this.acceptJson(payload, true);
  }

  private acceptJson(json: string, streamed: boolean): void {
    let decoded: ChatResponse;
    try {
      decoded = JSON.parse(json) as ChatResponse;
    } catch {
      throw new Error('对话 API 的返回格式无法读取。');
    }
    const first = decoded?.choices?.[0];
    if (first?.finish_reason === 'content_filter' || first?.delta?.refusal || first?.message?.refusal) {
      throw new Error('对话模型拒绝了本次请求，请调整内容后重试。');
    }
    const text = streamed ? (first?.delta?.content ?? first?.message?.content) : first?.message?.content;
    if (typeof text === 'string' && text.length > 0) {
      this.reply += text;
      this.onDelta(text);
    }
  }

  finish(): string {
    this.processText(this.decoder.decodeToString(new Uint8Array(0)) || '');
    if (this.pendingLine) {
      this.processLine(this.pendingLine.replace(/\r$/, ''));
    }
    if (this.seenStream) {
      this.dispatchEvent();
    } else {
      this.acceptJson(this.jsonBody, false);
    }
    if (!this.reply.trim()) {
      throw new Error('对话 API 没有返回可显示的内容。');
    }
    return this.reply;
  }
}

export class Provider {
  private readonly context: common.UIAbilityContext;
  private chatAbort?: () => void;
  private recording?: Recording;
  private recordStarting: boolean = false;
  private recordRevision: number = 0;
  private recognitionSession?: rcp.Session;
  private speechRevision: number = 0;
  private speechSession?: rcp.Session;
  private playbackAbort?: () => void;

  constructor(context: common.UIAbilityContext) {
    this.context = context;
    // Clear our scratch files left by an interrupted prior app process.
    removeFile(`${this.context.cacheDir}/companion-transcription.m4a`);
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

  async chat(config: ApiConfig, messages: PromptMessage[], onDelta: (text: string) => void): Promise<string> {
    const url = endpoint(config.chatBaseUrl, '/chat/completions', '对话');
    const model = requireModel(config.chatModel, '对话');
    const payload = chatPayload(url, model, messages, true);
    this.cancelChat();
    if (messages[messages.length - 1]?.imageDataUrl !== undefined) {
      return this.chatWithImage(url, config.chatKey, payload, onDelta);
    }
    const options: http.HttpRequestOptions = {
      method: http.RequestMethod.POST,
      header: headers(config.chatKey, 'application/json', 'text/event-stream, application/json'),
      extraData: JSON.stringify(payload),
      connectTimeout: CONNECT_TIMEOUT,
      readTimeout: READ_TIMEOUT,
      usingCache: false
    };
    const request = http.createHttp();
    const response = new ChatResponseDecoder(onDelta);
    return new Promise<string>((resolve, reject) => {
      let settled = false;
      let transferEnded = false;
      let statusReceived = false;
      const cleanup = (): void => {
        if (this.chatAbort === abort) {
          this.chatAbort = undefined;
        }
        try {
          request.off('dataReceive');
          request.off('dataEnd');
        } catch {
          // The native stream may already have been freed.
        } finally {
          destroyRequest(request);
        }
      };
      const fail = (error: Error): void => {
        if (!settled) {
          settled = true;
          cleanup();
          reject(error);
        }
      };
      const abort = (): void => fail(new Error('已停止生成。'));
      const finish = (): void => {
        if (settled || !transferEnded || !statusReceived) {
          return;
        }
        try {
          const answer = response.finish();
          settled = true;
          cleanup();
          resolve(answer);
        } catch (error) {
          fail(error as Error);
        }
      };
      this.chatAbort = abort;
      try {
        request.on('dataReceive', (chunk: ArrayBuffer): void => {
          if (!settled) {
            try {
              response.push(chunk);
            } catch (error) {
              fail(error as Error);
            }
          }
        });
        request.on('dataEnd', (): void => {
          transferEnded = true;
          finish();
        });
        request.requestInStream(url, options).then((code: number): void => {
          try {
            assertSuccess(code, '对话');
            statusReceived = true;
            finish();
          } catch (error) {
            fail(error as Error);
          }
        }).catch((): void => fail(new Error('连接对话 API 失败，请检查网络和设置。')));
      } catch {
        fail(new Error('无法发起对话请求，请检查 API 设置。'));
      }
    });
  }

  private async chatWithImage(url: string, key: string, payload: ChatRequestBody,
    onDelta: (text: string) => void): Promise<string> {
    const request = new rcp.Request(url, 'POST',
      headers(key, 'application/json', 'text/event-stream, application/json'), JSON.stringify(payload));
    const decoder = new ChatResponseDecoder(onDelta);
    let cancelled = false;
    let receivedChunks = false;
    let failedResponse = false;
    let decodeError: Error | undefined;
    // Do not follow redirects when the request carries a selected photo.
    const events: rcp.HttpEventsHandler = {
      onStatusCodeReceive: (code: number): void => {
        failedResponse = code < 200 || code >= 300;
      },
      onDataReceive: (chunk: ArrayBuffer): void => {
        if (cancelled || failedResponse || decodeError || chunk.byteLength === 0) {
          return;
        }
        receivedChunks = true;
        try {
          decoder.push(chunk);
        } catch (error) {
          decodeError = error as Error;
        }
      }
    };
    const session = createDirectSession(url, events);
    const abort = (): void => {
      if (!cancelled) {
        cancelled = true;
        closeSession(session);
      }
    };
    this.chatAbort = abort;
    let response: rcp.Response;
    try {
      response = await session.fetch(request);
    } catch {
      throw new Error(cancelled ? '已停止生成。' : '连接对话 API 失败，请检查网络和设置。');
    } finally {
      if (this.chatAbort === abort) {
        this.chatAbort = undefined;
      }
      if (!cancelled) {
        closeSession(session);
      }
    }
    if (cancelled) {
      throw new Error('已停止生成。');
    }
    const code = response.statusCode;
    if (code === 413) {
      throw new Error('对话服务认为照片过大（413），请重新选择。');
    }
    if (code === 400 || code === 415 || code === 422) {
      throw new Error('对话服务未能处理照片（' + code + '），请确认模型支持图片输入。');
    }
    assertSuccess(code, '对话');
    if (decodeError) {
      throw decodeError;
    }
    if (!receivedChunks && response.body) {
      decoder.push(response.body);
    }
    return decoder.finish();
  }

  cancelChat(): void {
    this.chatAbort?.();
  }

  async testChat(config: ApiConfig): Promise<void> {
    const url = endpoint(config.chatBaseUrl, '/chat/completions', '对话');
    const model = requireModel(config.chatModel, '对话');
    const payload = chatPayload(url, model, [{ role: 'user', content: '请只回复 OK。' }], false, 16);
    const request = new rcp.Request(url, 'POST', headers(config.chatKey, 'application/json', 'application/json'),
      JSON.stringify(payload));
    const session = createDirectSession(url);
    let response: rcp.Response;
    try {
      response = await session.fetch(request);
    } catch {
      throw new Error('连接对话 API 失败，请检查网络和设置。');
    } finally {
      closeSession(session);
    }
    assertSuccess(response.statusCode, '对话');
    const reply = new ChatResponseDecoder((): void => {});
    if (!response.body || response.body.byteLength === 0) {
      throw new Error('对话 API 没有返回可显示的内容。');
    }
    reply.push(response.body);
    reply.finish();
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
