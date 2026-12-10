export interface ApiConfig {
  chatBaseUrl: string;
  chatKey: string;
  chatModel: string;
  thinkingEnabled?: boolean;
  thinkingEffort?: string;
  asrBaseUrl: string;
  asrKey: string;
  asrModel: string;
  ttsBaseUrl: string;
  ttsKey: string;
  ttsModel: string;
  ttsVoice: string;
  ttsProvider?: string;
  searchProvider?: string;
  searchBaseUrl?: string;
  searchKey?: string;
  rollingSummaryEnabled?: boolean;
  embeddingsEnabled?: boolean;
  embeddingsBaseUrl?: string;
  embeddingsModel?: string;
  embeddingsKey?: string;
}

export interface PromptMessage {
  role: string;
  content: string;
  imageDataUrl?: string;
}

export const DEEPSEEK_BASE_URL: string = 'https://api.deepseek.com';
export const DEEPSEEK_MODEL: string = 'deepseek-flash';
export const SO_SEARCH_URL: string = 'https://www.so.com/s';
export const CCTV_SEARCH_URL: string = 'https://search.cctv.com/search.php';
export const BOCHA_SEARCH_URL: string = 'https://api.bocha.cn/v1/web-search';

export function emptyApiConfig(): ApiConfig {
  return {
    chatBaseUrl: DEEPSEEK_BASE_URL, chatKey: '', chatModel: DEEPSEEK_MODEL,
    thinkingEnabled: false, thinkingEffort: 'high',
    asrBaseUrl: '', asrKey: '', asrModel: '',
    ttsBaseUrl: '', ttsKey: '', ttsModel: '', ttsVoice: '', ttsProvider: 'volcengine',
    searchProvider: 'so', searchBaseUrl: SO_SEARCH_URL, searchKey: '',
    rollingSummaryEnabled: false, embeddingsEnabled: false,
    embeddingsBaseUrl: '', embeddingsModel: '', embeddingsKey: ''
  };
}

export function isOfficialDeepSeek(url: string): boolean {
  return /^https:\/\/api\.deepseek\.com(?::443)?(?:\/|$)/i.test(url.trim());
}

export function isDeepSeekFlash(model: string): boolean {
  return model === 'deepseek-flash' || model === 'deepseek-v4-flash' || model === 'deepseek-v4-flash-vision-exp';
}

export function supportsThinking(url: string, model: string): boolean {
  return isOfficialDeepSeek(url) && (isDeepSeekFlash(model.trim()) || model.trim() === 'deepseek-v4-pro');
}

export function normalizeEffort(value?: string): string {
  return value === 'low' || value === 'max' ? value : 'high';
}

interface DeepSeekThinking {
  type: string;
}

export interface ThinkingParameters {
  thinking?: DeepSeekThinking;
  reasoning_effort?: string;
}

// Apply only to a new payload for a supported official DeepSeek endpoint.
export function applyThinking(payload: ThinkingParameters, config: ApiConfig): void {
  if (!supportsThinking(config.chatBaseUrl, config.chatModel)) {
    return;
  }
  if (config.thinkingEnabled === true) {
    payload.thinking = { type: 'enabled' };
    payload.reasoning_effort = normalizeEffort(config.thinkingEffort);
  } else {
    payload.thinking = { type: 'disabled' };
  }
}
