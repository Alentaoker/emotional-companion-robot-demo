import type { ApiConfig } from '../models/ProviderConfig';
import type { MemorySearchEntry } from './MemorySearch';
import type { SemanticMemoryVectors } from './VectorSearch';

const INDEX_LIMIT = 80;
const BATCH_DOCUMENTS = 8;
const DOCUMENT_CHARS = 480;
const RETRY_DELAY_MS = 30000;
export const MAX_EMBEDDING_DIMENSIONS = 4096;

export interface CachedEmbedding {
  id: string;
  signature: string;
  values: number[];
}

export interface EmbeddingIndexStore {
  read(namespace: string): CachedEmbedding[];
  write(namespace: string, entries: CachedEmbedding[]): void;
}

export interface EmbeddingGateway {
  embed(config: ApiConfig, input: string[]): Promise<number[][]>;
}

interface EmbeddingDocument {
  id: string;
  signature: string;
  text: string;
}

export function validEmbedding(values: number[]): boolean {
  if (!Array.isArray(values) || values.length === 0 || values.length > MAX_EMBEDDING_DIMENSIONS) {
    return false;
  }
  let squaredNorm = 0;
  for (const value of values) {
    if (!Number.isFinite(value)) {
      return false;
    }
    squaredNorm += value * value;
  }
  return squaredNorm > 0 && Number.isFinite(squaredNorm);
}

function textSignature(text: string): string {
  let first = 0x811c9dc5;
  let second = 0;
  for (let i = 0; i < text.length; i++) {
    const ch = text.charCodeAt(i);
    first = Math.imul(first ^ ch, 0x01000193);
    second = (Math.imul(second, 31) + ch) | 0;
  }
  return `${text.length}:${first}:${second}`;
}

function chooseDocuments(candidates: MemorySearchEntry[]): EmbeddingDocument[] {
  const ordered = candidates.slice().sort((left: MemorySearchEntry, right: MemorySearchEntry): number =>
    right.createdAt - left.createdAt);
  const ids = new Set<string>();
  const result: EmbeddingDocument[] = [];
  for (const entry of ordered) {
    const text = entry.text.trim().slice(0, DOCUMENT_CHARS);
    if (!text || ids.has(entry.id)) {
      continue;
    }
    ids.add(entry.id);
    result.push({ id: entry.id, text, signature: textSignature(text) });
    if (result.length === INDEX_LIMIT) {
      break;
    }
  }
  return result;
}

export class SemanticMemory {
  private readonly gateway: EmbeddingGateway;
  private readonly store: EmbeddingIndexStore;
  private readonly cache: Map<string, CachedEmbedding> = new Map<string, CachedEmbedding>();
  private namespace: string = '';
  private retryAfter: number = 0;
  private running: boolean = false;

  constructor(gateway: EmbeddingGateway, store: EmbeddingIndexStore) {
    this.gateway = gateway;
    this.store = store;
  }

  async vectors(config: ApiConfig, query: string, candidates: MemorySearchEntry[]): Promise<SemanticMemoryVectors | undefined> {
    const base = config.embeddingsBaseUrl?.trim().replace(/\/+$/, '') ?? '';
    const model = config.embeddingsModel?.trim() ?? '';
    const sample = query.trim().slice(0, DOCUMENT_CHARS);
    if (config.embeddingsEnabled !== true || !base || !model || !sample || !candidates.length || this.running) {
      return undefined;
    }
    const namespace = `${base}\n${model}`;
    if (namespace !== this.namespace) {
      this.load(namespace);
    }
    if (this.retryAfter > Date.now()) {
      return undefined;
    }
    const documents = chooseDocuments(candidates);
    if (documents.length === 0) {
      return undefined;
    }
    const pending = documents.filter((doc: EmbeddingDocument): boolean =>
      this.cache.get(doc.id)?.signature !== doc.signature).slice(0, BATCH_DOCUMENTS);
    const input = [sample].concat(pending.map((doc: EmbeddingDocument): string => doc.text));
    this.running = true;
    try {
      const vectors = await this.gateway.embed(config, input);
      const queryVector = vectors[0];
      if (vectors.length !== input.length || !queryVector || !vectors.every((row: number[]): boolean =>
        row.length === queryVector.length && validEmbedding(row))) {
        throw new Error('向量维度不一致。');
      }
      let indexChanged = pending.length > 0;
      for (const row of this.cache.values()) {
        if (row.values.length !== queryVector.length) {
          this.cache.delete(row.id);
          indexChanged = true;
        }
      }
      pending.forEach((doc: EmbeddingDocument, index: number): void => {
        this.cache.delete(doc.id);
        this.cache.set(doc.id, { id: doc.id, signature: doc.signature, values: vectors[index + 1] });
      });
      if (this.cache.size > INDEX_LIMIT) {
        const activeIds = new Set<string>(documents.map((doc: EmbeddingDocument): string => doc.id));
        for (const id of this.cache.keys()) {
          if (!activeIds.has(id)) {
            this.cache.delete(id);
          }
          if (this.cache.size <= INDEX_LIMIT) {
            break;
          }
        }
      }
      if (indexChanged) {
        this.persist();
      }
      const documentVectors = new Map<string, number[]>();
      for (const doc of documents) {
        const cached = this.cache.get(doc.id);
        if (cached && cached.signature === doc.signature) {
          documentVectors.set(doc.id, cached.values);
        }
      }
      return { query: queryVector, documents: documentVectors };
    } catch (_) {
      this.retryAfter = Date.now() + RETRY_DELAY_MS;
      return undefined;
    } finally {
      this.running = false;
    }
  }

  private load(namespace: string): void {
    this.namespace = namespace;
    this.retryAfter = 0;
    this.cache.clear();
    try {
      for (const row of this.store.read(namespace).slice(-INDEX_LIMIT)) {
        if (row.id && row.signature && validEmbedding(row.values)) {
          this.cache.set(row.id, row);
        }
      }
    } catch (_) {
      this.cache.clear();
    }
  }

  private persist(): void {
    try {
      this.store.write(this.namespace, Array.from(this.cache.values()));
    } catch (_) {
      // Index writes are disposable. Keep the in-memory vectors for this app process.
    }
  }
}
