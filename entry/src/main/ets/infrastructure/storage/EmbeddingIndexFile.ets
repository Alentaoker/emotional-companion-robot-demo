import type { CachedEmbedding, EmbeddingIndexStore } from '../../memory/SemanticMemory';
import { atomicWrite, ensureDirectory, readText } from './LocalFiles';

interface StoredEmbeddings {
  namespace: string;
  entries: CachedEmbedding[];
}

export class EmbeddingIndexFile implements EmbeddingIndexStore {
  private readonly library: string;

  constructor(library: string) {
    this.library = library;
  }

  read(namespace: string): CachedEmbedding[] {
    const raw = readText(`${this.library}/embeddings.v1.json`);
    if (!raw) {
      return [];
    }
    const data = JSON.parse(raw) as StoredEmbeddings;
    return data?.namespace === namespace && Array.isArray(data.entries) ? data.entries : [];
  }

  write(namespace: string, entries: CachedEmbedding[]): void {
    ensureDirectory(this.library);
    const data: StoredEmbeddings = { namespace, entries };
    atomicWrite(`${this.library}/embeddings.v1.json`, JSON.stringify(data));
  }
}
