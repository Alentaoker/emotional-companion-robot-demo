import { ApiConfig } from '../../models/ProviderConfig';
import { publicSearch, SearchSource, safeSearchUrl, searchConfigured, searchEndpoint } from '../../models/SearchModels';
import { careQuery } from '../../memory/CareTopics';

interface SearchRow {
  name?: string;
  title?: string;
  url?: string;
  snippet?: string;
  content?: string;
  datePublished?: string;
  date?: string;
  type?: string;
  published_date?: string;
}

interface WebPages {
  value: SearchRow[];
}

interface BochaResult {
  webPages?: WebPages;
}

interface SearchResponse {
  code?: number | string;
  data?: BochaResult;
  results?: SearchRow[];
  references?: SearchRow[];
}

interface BaiduMessage {
  role: string;
  content: string;
}

interface BaiduResource {
  type: string;
  top_k: number;
}

interface BaiduRequest {
  messages: BaiduMessage[];
  search_source: string;
  resource_type_filter: BaiduResource[];
}

interface BochaRequest {
  query: string;
  count: number;
}

interface TavilyRequest {
  query: string;
  max_results: number;
}

export interface SearchRequest {
  url: string;
  body: string;
}

const LIMIT: number = 5;

export function searchError(kind: string, message: string): Error {
  const error = new Error(message);
  error.name = 'Search.' + kind;
  return error;
}

export function searchRequest(config: ApiConfig, query: string): SearchRequest {
  if (!searchConfigured(config)) {
    throw searchError('config', '请先配置搜索服务的 HTTPS 地址和 API Key。');
  }
  if (!query || careQuery(query) !== query) {
    throw searchError('config', '请使用 1 至 60 字的普通话题，不要包含敏感或私人信息。');
  }
  const provider = config.searchProvider ?? 'so';
  if (provider === 'so') {
    return { url: searchEndpoint(provider) + '?q=' + encodeURIComponent(query), body: '' };
  }
  if (provider === 'cctv') {
    // Keep the host fixed. No user credentials or journal fields are sent to the public API.
    const url = searchEndpoint('cctv') + '?qtext=' + encodeURIComponent(query) + '&type=web';
    return { url, body: '' };
  }
  const url = (config.searchBaseUrl ?? searchEndpoint(provider)).trim();
  if (provider === 'baidu') {
    if (query.replace(/[^\x00-\x7f]/g, 'xx').length > 72) {
      throw searchError('length', '百度搜索最多支持 36 个汉字，请缩短搜索词。');
    }
    const request: BaiduRequest = {
      messages: [{ role: 'user', content: query }],
      search_source: 'baidu_search_v2',
      resource_type_filter: [{ type: 'web', top_k: LIMIT }]
    };
    return { url, body: JSON.stringify(request) };
  }
  if (provider === 'tavily') {
    const body: TavilyRequest = { query, max_results: LIMIT };
    return { url, body: JSON.stringify(body) };
  }
  const body: BochaRequest = { query, count: LIMIT };
  return { url, body: JSON.stringify(body) };
}

function plainText(raw: string | undefined, limit: number): string {
  if (typeof raw !== 'string') {
    return '';
  }
  return raw.replace(/<[^>]*>/g, '').replace(/&quot;/g, '"').replace(/&#39;|&apos;/g, "'")
    .replace(/&nbsp;/g, ' ').replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&amp;/g, '&')
    .replace(/[\u0000-\u001f\u007f\u202a-\u202e\u2066-\u2069]/g, ' ').replace(/\s+/g, ' ').trim().slice(0, limit);
}

function sourceDate(raw: string | undefined): string {
  if (typeof raw !== 'string' || !raw) {
    return '';
  }
  const iso = /^\d{4}-\d{2}-\d{2}/.exec(raw);
  if (iso && Number.isFinite(Date.parse(iso[0]))) {
    return iso[0];
  }
  const time = Date.parse(raw);
  return Number.isFinite(time) ? new Date(time).toISOString().slice(0, 10) : '';
}

function checkStatus(provider: string, code: number, raw: string): void {
  if (code >= 200 && code < 300) {
    return;
  }
  if (code === 402 || code === 429 || code === 432 ||
    (provider === 'bocha' && code === 403 && /not enough money|do not have enough money|余额不足/i.test(raw))) {
    throw searchError('quota', '搜索服务配额不足，今天先不搜了。');
  }
  if (code === 401 || code === 403 || (code === 400 && /API KEY is missing/i.test(raw))) {
    if (publicSearch(provider)) {
      throw searchError('network', '该搜索站点暂时无法访问，请稍后重试或切换搜索服务。');
    }
    throw searchError('auth',
      '搜索服务鉴权失败，去设置检查一下 API Key？');
  }
  if (code >= 300 && code < 500) {
    throw searchError('config', '搜索服务请求失败（' + code.toString() + '），请检查 API 地址和搜索词。');
  }
  throw searchError('network', '搜索服务暂时不可用，稍后可以重试。');
}

export function parseSearchResponse(provider: string, status: number, raw: string): SearchSource[] {
  checkStatus(provider, status, raw);
  if (provider === 'cctv') {
    return parseCctv(raw);
  }
  if (provider === 'so') {
    return parseSo(raw);
  }
  let response: SearchResponse;
  try {
    response = JSON.parse(raw) as SearchResponse;
  } catch {
    throw searchError('config', '搜索服务返回的格式不正确，请检查 API 地址。');
  }
  if (provider === 'bocha' && response?.code !== undefined) {
    checkStatus(provider, Number(response.code), raw);
  }
  if (provider === 'baidu' && response?.code && !response.references) {
    const code = String(response.code);
    if (/auth|invalidapi|216003/i.test(code)) {
      throw searchError('auth', '请检查百度千帆 API Key。');
    }
    if (/quota|billing|limit/i.test(code)) {
      throw searchError('quota', '百度搜索额度不足。');
    }
    throw searchError(code === 'InvalidArgument' ? 'config' : 'network', '百度搜索暂不可用，请检查服务配置。');
  }
  const rows = provider === 'baidu' ? response?.references :
    (provider === 'tavily' ? response?.results : response?.data?.webPages?.value);
  if (!Array.isArray(rows)) {
    throw searchError('config', '搜索结果格式不正确，请检查服务商和 API 地址。');
  }
  const sources: SearchSource[] = [];
  for (const row of rows.slice(0, LIMIT)) {
    if (!row || (provider === 'baidu' && row.type && row.type !== 'web')) {
      continue;
    }
    const title = plainText(row.title ?? row.name, 96);
    const snippet = plainText(row.snippet || row.content, 480);
    const url = row.url;
    if (!title || !snippet || typeof url !== 'string' || !safeSearchUrl(url) ||
      sources.some((item: SearchSource): boolean => item.url === url)) {
      continue;
    }
    sources.push({ title, url, snippet, date: sourceDate(row.datePublished ?? row.published_date ?? row.date) });
  }
  return sources;
}

// Read the public result page as inert text. Never execute HTML or follow tracking redirects.
function parseCctv(raw: string): SearchSource[] {
  const results: SearchSource[] = [];
  const blocks = raw.split('<span lanmu1="').slice(1, 21);
  for (const block of blocks) {
    const link = /^([^"\s]+)"/.exec(block);
    if (!link || !/^https:\/\/(?:[a-z0-9-]+\.)+cctv\.com\//i.test(link[1]) || !safeSearchUrl(link[1])) {
      continue;
    }
    const url = link[1];
    const heading = /<a\s+id="web_content_\d+"[^>]*>([\s\S]*?)<\/a>/.exec(block);
    const summary = /<p class="bre">([\s\S]*?)<\/p>/.exec(block);
    const published = /<span class="tim">发布时间：(\d{4}-\d{2}-\d{2})/.exec(block);
    const title = plainText(heading?.[1], 96);
    const snippet = plainText(summary?.[1], 480);
    if (title && snippet && !results.some((item: SearchSource): boolean => item.url === url)) {
      results.push({ title, url, snippet, date: sourceDate(published?.[1]) });
    }
    if (results.length === LIMIT) {
      break;
    }
  }
  if (!results.length && !/抱歉，没有找到|全部网页结果共0条/.test(raw)) {
    throw searchError('network', '暂时无法读取央视网搜索结果，请稍后重试。');
  }
  return results;
}

// Use the original destination supplied by 360, never a generated or ad redirect URL.
function parseSo(raw: string): SearchSource[] {
  const results: SearchSource[] = [];
  const blocks = raw.split(/<h3\s+class="res-title\s*"\s*>/i).slice(1, 21);
  for (const value of blocks) {
    const block = value.split('</li>', 1)[0].slice(0, 16000);
    const link = /<a\s[^>]*?\bdata-mdurl="([^"]+)"[^>]*>([\s\S]*?)<\/a>/i.exec(block);
    const excerpt = /<span\b[^>]*\bdata-result-summary[^>]*>([\s\S]*?)<\/span>/i.exec(block);
    if (!link || !excerpt) {
      continue;
    }
    const url = link[1].replace(/&amp;/g, '&');
    const title = plainText(link[2], 96);
    const snippet = plainText(excerpt[1], 480);
    if (!title || !snippet || !safeSearchUrl(url) || results.some((item: SearchSource): boolean => item.url === url)) {
      continue;
    }
    const when = />(\d{4})年(\d{1,2})月(\d{1,2})日/.exec(block.slice(0, excerpt.index));
    const date = when ? sourceDate(when[1] + '-' + when[2].padStart(2, '0') + '-' + when[3].padStart(2, '0')) : '';
    results.push({ title, url, snippet, date });
    if (results.length === LIMIT) {
      break;
    }
  }
  if (!results.length && !/未找到相关结果|没有找到相关结果|没有找到和.{1,100}相关的网页/.test(raw)) {
    throw searchError('network', '暂时无法读取 360 搜索结果，请稍后重试或切换搜索服务。');
  }
  return results;
}
