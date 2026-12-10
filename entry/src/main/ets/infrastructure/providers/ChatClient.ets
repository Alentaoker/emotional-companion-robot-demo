import { util } from '@kit.ArkTS';
import { http } from '@kit.NetworkKit';
import { rcp } from '@kit.RemoteCommunicationKit';
import type { ChatGateway } from '../../application/ConversationPorts';
import type { ApiConfig, PromptMessage } from '../../models/ProviderConfig';
import { applyThinking, isDeepSeekFlash, isOfficialDeepSeek, ThinkingParameters } from '../../models/ProviderConfig';
import { CONNECT_TIMEOUT, READ_TIMEOUT, assertSuccess, closeSession, createDirectSession, endpoint, headers,
  requireModel } from './ProviderHttp';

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

interface ChatRequestBody extends ThinkingParameters {
  model: string;
  messages: ChatRequestMessage[];
  stream: boolean;
  max_tokens?: number;
}

const MAX_CHAT_BYTES = 4 * 1024 * 1024;
const MAX_CHAT_IMAGE_BYTES = 10 * 1024 * 1024;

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

function chatPayload(config: ApiConfig, url: string, model: string, messages: PromptMessage[], stream: boolean): ChatRequestBody {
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
  applyThinking(payload, config);
  if (!stream) {
    // The connection probe must leave room for reasoning before the final OK.
    payload.max_tokens = payload.thinking?.type === 'enabled' ? 1024 : 16;
  }
  return payload;
}

function destroyRequest(request: http.HttpRequest): void {
  try {
    request.destroy();
  } catch {
    // The native request may already be closed.
  }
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

export class ChatClient implements ChatGateway {
  private chatAbort?: () => void;

  checkImageSupport(config: ApiConfig): void {
    checkChatImageSupport(config.chatBaseUrl, config.chatModel);
  }

  async chat(config: ApiConfig, messages: PromptMessage[], onDelta: (text: string) => void): Promise<string> {
    const url = endpoint(config.chatBaseUrl, '/chat/completions', '对话');
    const model = requireModel(config.chatModel, '对话');
    const payload = chatPayload(config, url, model, messages, true);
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
    await this.complete(config, [{ role: 'user', content: '请只回复 OK。' }]);
  }

  summarizeMemory(config: ApiConfig, messages: PromptMessage[]): Promise<string> {
    return this.complete(config, messages, 1000);
  }

  private async complete(config: ApiConfig, messages: PromptMessage[], summaryTokenLimit?: number): Promise<string> {
    const url = endpoint(config.chatBaseUrl, '/chat/completions', '对话');
    const model = requireModel(config.chatModel, '对话');
    const payload = chatPayload(config, url, model, messages, false);
    if (summaryTokenLimit !== undefined) {
      payload.max_tokens = summaryTokenLimit;
      if (payload.thinking) {
        payload.thinking.type = 'disabled';
        payload.reasoning_effort = undefined;
      }
    }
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
    return reply.finish();
  }
}
