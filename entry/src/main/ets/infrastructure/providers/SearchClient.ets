import { rcp } from '@kit.RemoteCommunicationKit';
import { ApiConfig } from '../../models/ProviderConfig';
import { publicSearch, SearchSource } from '../../models/SearchModels';
import { closeSession, decodeText, headers } from './ProviderHttp';
import { parseSearchResponse, searchError, searchRequest } from './SearchProtocol';

export function searchFailure(error: Error): string {
  return error.name?.startsWith('Search.') ? error.name.slice(7) : 'network';
}

export class SearchClient {
  private active?: rcp.Session;

  async test(config: ApiConfig): Promise<string> {
    const rows = await this.search(config, '露营');
    if (!rows.length) {
      throw new Error('已连接，但没有可用结果，请检查服务。');
    }
    return '搜索连接成功 · ' + rows.length + ' 条结果\n' + rows[0].title;
  }

  async search(config: ApiConfig, query: string): Promise<SearchSource[]> {
    this.cancel();
    const payload = searchRequest(config, query);
    const provider = config.searchProvider ?? 'so';
    const publicHeaders: Record<string, string> = {
      'User-Agent': 'SuiBan/0.2 (https://github.com/Alentaoker/emotional-companion-robot-demo)',
      'Accept': 'text/html', 'Cache-Control': 'no-store'
    };
    const request = publicSearch(provider) ? new rcp.Request(payload.url, 'GET', publicHeaders) :
      new rcp.Request(payload.url, 'POST', headers(config.searchKey ?? '', 'application/json', 'application/json'),
        payload.body);
    const session = rcp.createSession({
      requestConfiguration: {
        transfer: { autoRedirect: false, timeout: { connectMs: 8000, transferMs: 18000 } },
        proxy: 'no-proxy'
      }
    });
    this.active = session;
    try {
      const response = await session.fetch(request);
      if (this.active !== session) {
        throw searchError('cancel', '已取消搜索。');
      }
      if (response.body && response.body.byteLength > (provider === 'so' ? 4 : 2) * 1024 * 1024) {
        throw searchError('network', '搜索结果太大，换个搜索词试试？');
      }
      return parseSearchResponse(provider, response.statusCode, response.body ? decodeText(response.body) : '');
    } catch (error) {
      if (this.active !== session) {
        throw searchError('cancel', '已取消搜索。');
      }
      const failure = error as Error;
      if (failure.name?.startsWith('Search.')) {
        throw failure;
      }
      throw searchError('network', '没连上网。这条先放一放，稍后可以重试。');
    } finally {
      if (this.active === session) {
        this.active = undefined;
        closeSession(session);
      }
    }
  }

  cancel(): void {
    const session = this.active;
    this.active = undefined;
    if (session) {
      try {
        session.cancel();
      } catch {
        // The transfer may have completed between the user action and cancellation.
      }
      closeSession(session);
    }
  }
}
