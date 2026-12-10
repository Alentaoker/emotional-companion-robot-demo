import { rcp } from '@kit.RemoteCommunicationKit';
import type { ApiConfig } from '../../models/ProviderConfig';
import { EmbeddingGateway, validEmbedding } from '../../memory/SemanticMemory';
import { assertSuccess, closeSession, decodeText, endpoint, headers, requireModel } from './ProviderHttp';

interface EmbeddingRequest {
  model: string;
  input: string[];
}

interface EmbeddingItem {
  index: number;
  embedding: number[];
}

interface EmbeddingResponse {
  data?: EmbeddingItem[];
}

const MAX_RESPONSE_BYTES = 2 * 1024 * 1024;

export class EmbeddingClient implements EmbeddingGateway {
  async embed(config: ApiConfig, input: string[]): Promise<number[][]> {
    const url = endpoint(config.embeddingsBaseUrl ?? '', '/embeddings', '向量');
    const model = requireModel(config.embeddingsModel ?? '', '向量');
    const payload: EmbeddingRequest = { model, input };
    const request = new rcp.Request(url, 'POST',
      headers(config.embeddingsKey ?? '', 'application/json', 'application/json'), JSON.stringify(payload));
    const session = rcp.createSession({ requestConfiguration: {
      transfer: { autoRedirect: false, timeout: { connectMs: 2000, transferMs: 4000 } },
      proxy: url.startsWith('http://') ? 'no-proxy' : 'system'
    } });
    let response: rcp.Response;
    try {
      response = await session.fetch(request);
    } catch (_) {
      throw new Error('连接向量 API 失败，请检查地址和网络。');
    } finally {
      closeSession(session);
    }
    assertSuccess(response.statusCode, '向量');
    if (!response.body || response.body.byteLength > MAX_RESPONSE_BYTES) {
      throw new Error('向量 API 的返回大小无效。');
    }
    const data = (JSON.parse(decodeText(response.body)) as EmbeddingResponse)?.data;
    if (!Array.isArray(data) || data.length !== input.length) {
      throw new Error('向量 API 未返回完整结果。');
    }
    const sorted = data.slice().sort((left: EmbeddingItem, right: EmbeddingItem): number => left.index - right.index);
    const dimensions = sorted[0]?.embedding?.length;
    if (!sorted.every((item: EmbeddingItem, index: number): boolean =>
      item?.index === index && item.embedding?.length === dimensions && validEmbedding(item.embedding))) {
      throw new Error('向量 API 的返回格式无效。');
    }
    return sorted.map((item: EmbeddingItem): number[] => item.embedding);
  }
}
