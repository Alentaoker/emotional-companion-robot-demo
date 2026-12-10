import { ApiConfig, SO_SEARCH_URL, CCTV_SEARCH_URL, BOCHA_SEARCH_URL, isOfficialDeepSeek } from './ProviderConfig';

export interface SearchSource {
  title: string;
  url: string;
  snippet: string;
  date: string;
}

export interface CareDigest {
  digest: string;
  sources: SearchSource[];
}

export function publicSearch(provider: string): boolean {
  return provider === 'so' || provider === 'cctv';
}

export function searchName(provider: string): string {
  switch (provider) {
    case 'baidu': return '百度搜索';
    case 'so': return '360 搜索';
    case 'cctv': return '央视网';
    case 'tavily': return 'Tavily';
    default: return '博查';
  }
}

export function searchEndpoint(provider: string): string {
  if (provider === 'cctv') {
    return CCTV_SEARCH_URL;
  }
  if (provider === 'so') {
    return SO_SEARCH_URL;
  }
  if (provider === 'baidu') {
    return 'https://qianfan.baidubce.com/v2/ai_search/web_search';
  }
  return provider === 'tavily' ? 'https://api.tavily.com/search' : BOCHA_SEARCH_URL;
}

export function searchConfigured(config: ApiConfig): boolean {
  const provider = config.searchProvider ?? 'so';
  if (publicSearch(provider)) {
    return true;
  }
  const address = (config.searchBaseUrl ?? searchEndpoint(provider)).trim();
  return (provider === 'bocha' || provider === 'tavily' || provider === 'baidu') &&
    /^https:\/\/[^/\\\s?#@]+(?:\/[^\\\s?#]*)?$/.test(address) && Boolean(config.searchKey?.trim());
}

export function chatConfigured(config: ApiConfig): boolean {
  return Boolean(config.chatBaseUrl.trim() && config.chatModel.trim() &&
    (!isOfficialDeepSeek(config.chatBaseUrl) || config.chatKey.trim()));
}

// Browser destinations must be web pages, never application links or local addresses.
export function safeSearchUrl(url: string): boolean {
  return url.length <= 2048 && /^https?:\/\/(?:[a-z\d][a-z\d-]*\.)+[a-z]{2,63}(?::(?:80|443))?(?:[/?#][^\s\\\u0000-\u001f]*)?$/i.test(url) &&
    !/^https?:\/\/[^/]+\.(?:localhost|internal|local|lan)(?:[:/?#]|$)/i.test(url);
}
