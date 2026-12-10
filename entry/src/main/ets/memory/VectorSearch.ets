// SPDX-License-Identifier: AGPL-3.0-or-later
import type { MemorySearchEntry } from './MemorySearch';

export interface MemoryVectorMatch {
  id: string;
  anchor: number;
  score: number;
}

export interface SemanticMemoryVectors {
  query: number[];
  documents: Map<string, number[]>;
}

interface SparseVector {
  values: Map<number, number>;
  norm: number;
}

interface VectorWindow {
  anchor: number;
  vector: SparseVector;
}

interface IndexedDocument {
  text: string;
  windows: VectorWindow[];
}

const MAX_LOCAL_DOCUMENTS = 320;
const MAX_WINDOWS = 6;
const WINDOW_LENGTH = 240;
const WINDOW_STRIDE = 190;
const MAX_SEMANTIC_DIMENSIONS = 4096;
const MIN_LOCAL_SIMILARITY = 0.16;
const MIN_SEMANTIC_SIMILARITY = 0.55;
const COMMON_HAN = /^[的了呢啊呀吗到我你他她它这那就也都又和有还会可很在为跟是说得将去与之于所把给对而]$/;
const ENGLISH_STOP_WORDS = new Set<string>([
  'the', 'and', 'with', 'that', 'this', 'have', 'you', 'for', 'not', 'but', 'what', 'how', 'are', 'was',
  'it', 'to', 'is', 'of', 'in', 'on', 'my', 'me', 'so', 'do', 'at', 'up', 'be', 'as', 'or', 'did', 'can', 'a'
]);

// Hash into a sparse coordinate space so that nearby English spellings can share subword coordinates.
function coordinate(feature: string): number {
  let hash = 2166136261;
  for (let index = 0; index < feature.length; index++) {
    hash = Math.imul(hash ^ feature.charCodeAt(index), 16777619);
  }
  return hash >>> 0;
}

function addFeature(values: Map<number, number>, feature: string, weight: number): void {
  const index = coordinate(feature);
  values.set(index, Math.max(values.get(index) ?? 0, weight));
}

function addAsciiWord(values: Map<number, number>, word: string, weight: number): void {
  addFeature(values, word, weight);
  if (word.length >= 4 && /^[a-z]+$/.test(word)) {
    const end = Math.min(word.length, 40);
    for (let index = 0; index + 2 < end; index++) {
      addFeature(values, '-' + word.slice(index, index + 3), weight * 0.62);
    }
  }
}

function sparse(values: Map<number, number>): SparseVector {
  let squared = 0;
  values.forEach((value: number): void => { squared += value * value; });
  return { values, norm: Math.sqrt(squared) };
}

function queryVector(terms: Map<string, number>): SparseVector {
  const values = new Map<number, number>();
  terms.forEach((weight: number, term: string): void => {
    if (/^[a-z0-9]+$/.test(term)) {
      addAsciiWord(values, term, weight);
    } else {
      addFeature(values, term, weight);
    }
  });
  return sparse(values);
}

function documentVector(text: string): SparseVector {
  const runs = text.toLowerCase().match(/[a-z0-9]+|[\u3400-\u9fff]+/g) ?? [];
  const values = new Map<number, number>();
  for (const run of runs) {
    if (/^[a-z0-9]/.test(run)) {
      if (run.length >= 2 && !ENGLISH_STOP_WORDS.has(run)) {
        addAsciiWord(values, run, 1.2);
      }
      continue;
    }
    for (let index = 0; index < run.length; index++) {
      const common = COMMON_HAN.test(run[index]);
      if (!common) {
        addFeature(values, run[index], 0.35);
      }
      if (index + 1 < run.length) {
        const nextCommon = COMMON_HAN.test(run[index + 1]);
        if (!common || !nextCommon) {
          addFeature(values, run.slice(index, index + 2), common || nextCommon ? 0.35 : 0.65);
          if (index + 2 < run.length) {
            const weak = common || nextCommon || COMMON_HAN.test(run[index + 2]);
            addFeature(values, run.slice(index, index + 3), weak ? 1.0 : 1.55);
          }
        }
      }
    }
  }
  return sparse(values);
}

function createWindows(text: string): VectorWindow[] {
  const lastStart = Math.max(0, text.length - WINDOW_LENGTH);
  const count = Math.min(MAX_WINDOWS, Math.ceil(lastStart / WINDOW_STRIDE) + 1);
  const windows: VectorWindow[] = [];
  for (let index = 0; index < count; index++) {
    const start = count === 1 ? 0 : Math.round(index * lastStart / (count - 1));
    const window = text.slice(start, start + WINDOW_LENGTH);
    windows.push({ anchor: start + Math.floor(window.length / 2), vector: documentVector(window) });
  }
  return windows;
}

function sparseCosine(query: SparseVector, document: SparseVector): number {
  if (query.norm === 0 || document.norm === 0) {
    return 0;
  }
  let dot = 0;
  query.values.forEach((weight: number, index: number): void => {
    dot += weight * (document.values.get(index) ?? 0);
  });
  return dot / (query.norm * document.norm);
}

function bestMatches(matches: MemoryVectorMatch[], limit: number): MemoryVectorMatch[] {
  matches.sort((left: MemoryVectorMatch, right: MemoryVectorMatch): number =>
    right.score - left.score || left.id.localeCompare(right.id));
  return matches.slice(0, limit);
}

export class MemoryVectorIndex {
  private readonly index: Map<string, IndexedDocument> = new Map<string, IndexedDocument>();

  rank(terms: Map<string, number>, entries: MemorySearchEntry[], limit: number): MemoryVectorMatch[] {
    if (terms.size === 0 || limit < 1) {
      return [];
    }
    const query = queryVector(terms);
    const documents = entries.slice().sort((left: MemorySearchEntry, right: MemorySearchEntry): number =>
      right.createdAt - left.createdAt || left.id.localeCompare(right.id)).slice(0, MAX_LOCAL_DOCUMENTS);
    const activeKeys = new Set<string>(documents.map((entry: MemorySearchEntry): string => this.keyFor(entry)));
    for (const key of this.index.keys()) {
      if (!activeKeys.has(key)) {
        this.index.delete(key);
      }
    }
    const matches: MemoryVectorMatch[] = [];
    for (const entry of documents) {
      let score = 0;
      let anchor = 0;
      for (const window of this.windowsFor(entry)) {
        const similarity = sparseCosine(query, window.vector);
        if (similarity > score) {
          score = similarity;
          anchor = window.anchor;
        }
      }
      if (score >= MIN_LOCAL_SIMILARITY) {
        matches.push({ id: entry.id, anchor, score });
      }
    }
    return bestMatches(matches, limit);
  }

  private keyFor(entry: MemorySearchEntry): string {
    return entry.kind + ':' + entry.id;
  }

  private windowsFor(entry: MemorySearchEntry): VectorWindow[] {
    const key = this.keyFor(entry);
    const indexed = this.index.get(key);
    if (indexed && indexed.text === entry.text) {
      return indexed.windows;
    }
    const windows = createWindows(entry.text);
    this.index.set(key, { text: entry.text, windows });
    return windows;
  }
}

function denseNorm(values: number[]): number {
  let squared = 0;
  for (const value of values) {
    if (typeof value !== 'number' || !Number.isFinite(value)) {
      return 0;
    }
    squared += value * value;
  }
  return Number.isFinite(squared) ? Math.sqrt(squared) : 0;
}

export function rankSemanticVectors(vectors: SemanticMemoryVectors, entries: MemorySearchEntry[],
  limit: number): MemoryVectorMatch[] {
  const query = vectors.query;
  if (!Array.isArray(query) || query.length === 0 || query.length > MAX_SEMANTIC_DIMENSIONS || limit < 1) {
    return [];
  }
  const queryNorm = denseNorm(query);
  if (queryNorm === 0) {
    return [];
  }
  const matches: MemoryVectorMatch[] = [];
  for (const entry of entries) {
    const document = vectors.documents.get(entry.id);
    if (!Array.isArray(document) || document.length !== query.length) {
      continue;
    }
    const norm = denseNorm(document);
    if (norm === 0) {
      continue;
    }
    let dot = 0;
    for (let index = 0; index < query.length; index++) {
      dot += query[index] * document[index];
    }
    const score = dot / (queryNorm * norm);
    if (Number.isFinite(score) && score >= MIN_SEMANTIC_SIMILARITY) {
      matches.push({ id: entry.id, anchor: 0, score: Math.min(1, score) });
    }
  }
  return bestMatches(matches, limit);
}
