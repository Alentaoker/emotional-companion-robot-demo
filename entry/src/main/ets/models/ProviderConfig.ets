export interface ApiConfig {
  chatBaseUrl: string;
  chatKey: string;
  chatModel: string;
  asrBaseUrl: string;
  asrKey: string;
  asrModel: string;
  ttsBaseUrl: string;
  ttsKey: string;
  ttsModel: string;
  ttsVoice: string;
  ttsProvider?: string;
}

export interface PromptMessage {
  role: string;
  content: string;
  imageDataUrl?: string;
}

export const DEEPSEEK_BASE_URL: string = 'https://api.deepseek.com';
export const DEEPSEEK_MODEL: string = 'deepseek-flash';

export function emptyApiConfig(): ApiConfig {
  return {
    chatBaseUrl: DEEPSEEK_BASE_URL, chatKey: '', chatModel: DEEPSEEK_MODEL,
    asrBaseUrl: '', asrKey: '', asrModel: '',
    ttsBaseUrl: '', ttsKey: '', ttsModel: '', ttsVoice: '', ttsProvider: 'volcengine'
  };
}

export function isOfficialDeepSeek(url: string): boolean {
  return /^https:\/\/api\.deepseek\.com(?::443)?(?:\/|$)/i.test(url.trim());
}
