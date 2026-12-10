// SPDX-License-Identifier: AGPL-3.0-or-later
// MMR reranking adapted from BaiShou, Copyright (C) 2026 郑州市金水区狐信网络科技工作室 (Foxletters).
// https://github.com/foxletters-hq/BaiShou/blob/931a6e8c9269be5dec380413f70b9310ed9b2d23/packages/ai/src/rag/search-rerank.util.ts
import type { MemoryVectorIndex, MemoryVectorMatch, SemanticMemoryVectors } from './VectorSearch';
import { rankSemanticVectors } from './VectorSearch';

export interface MemorySearchEntry {
  id: string;
  text: string;
  sourceId: string;
  createdAt: number;
  kind: string;
}

export interface MemorySearchSignals {
  vectorIndex?: MemoryVectorIndex;
  semantic?: SemanticMemoryVectors;
  relatedIds?: Set<string>;
}

interface TermMatch {
  count: number;
  position: number;
}

interface DocumentMatch {
  entry: MemorySearchEntry;
  length: number;
  terms: Map<string, TermMatch>;
}

interface ScoredEntry {
  entry: MemorySearchEntry;
  score: number;
}

interface RankedEntry {
  entry: MemorySearchEntry;
  relevance: number;
  grams: Set<string>;
  maxSimilarity: number;
}

const MAX_QUERY_CHARS = 480;
const MAX_EXCERPT_CHARS = 480;
const BM25_K = 1.2;
const BM25_B = 0.75;
const MMR_RELEVANCE = 0.75;
const NEAR_DUPLICATE = 0.82;
const MIN_RELATIVE_SCORE = 0.18;
const RRF_K = 60;
const GRAPH_BOOST = 1.08;
const COMMON_QUERY_PHRASES =
  /(?:你还记得|还记不记得|还记得|想不起来|想知道|能不能|帮我想想|能帮我|请告诉我|告诉我|我想起|我想|我觉得|跟我说|说过|记住|记得|知道|什么|怎么|哪个|哪些|为什么|是不是|是什么|有没有|有点|一下|这个|那个|一个|还是|已经|现在|最近|今天|昨天|前天|明天|之前|以前|当时|时候|刚刚|自己|我们|我的|你的|真的|感觉|好像|然后|这样|那样|可以|想问|说说)/g;
const ENGLISH_STOP_WORDS = new Set<string>([
  'the', 'and', 'with', 'that', 'this', 'have', 'you', 'for', 'not', 'but', 'what', 'how', 'are', 'was',
  'it', 'to', 'is', 'of', 'in', 'on', 'my', 'me', 'so', 'do', 'at', 'up', 'an', 'be', 'as', 'or',
  'did', 'can', 'could', 'any', 'some', 'about', 'when', 'where', 'remember', 'recent', 'again'
]);
const COMMON_HAN_CHAR = /^[的了呢啊呀吗到我你他她它这那就也都又和有还会可很在为跟是说得将去与之于所把给对而]$/;

function lexicalRuns(): RegExp {
  return /[a-z0-9]+|[\u3400-\u9fff]+/g;
}

function han(run: string): boolean {
  return /^[\u3400-\u9fff]/.test(run);
}

function queryTerms(query: string): Map<string, number> {
  const result = new Map<string, number>();
  const half = MAX_QUERY_CHARS / 2;
  const sample = query.length > MAX_QUERY_CHARS ? query.slice(0, half) + ' ' + query.slice(-half) : query;
  const runs = sample.toLowerCase().replace(COMMON_QUERY_PHRASES, ' ').match(lexicalRuns()) || [];
  if (runs.length === 1 && /^[\u3400-\u9fff]$/.test(runs[0]) && !COMMON_HAN_CHAR.test(runs[0])) {
    result.set(runs[0], 0.6);
  }
  for (const run of runs) {
    if (!han(run)) {
      if (run.length >= 2 && !ENGLISH_STOP_WORDS.has(run)) {
        result.set(run, 1.2);
      }
      continue;
    }
    for (let index = 0; index + 1 < run.length; index++) {
      const leftIsCommon = COMMON_HAN_CHAR.test(run[index]);
      const rightIsCommon = COMMON_HAN_CHAR.test(run[index + 1]);
      if (!leftIsCommon || !rightIsCommon) {
        result.set(run.slice(index, index + 2), leftIsCommon || rightIsCommon ? 0.35 : 0.65);
        if (index + 2 < run.length) {
          const weakened = leftIsCommon || rightIsCommon || COMMON_HAN_CHAR.test(run[index + 2]);
          result.set(run.slice(index, index + 3), weakened ? 1.0 : 1.55);
        }
      }
    }
  }
  return result;
}

function matchDocument(entry: MemorySearchEntry, wanted: Map<string, number>, singleHan: boolean): DocumentMatch {
  const terms = new Map<string, TermMatch>();
  let length = 0;
  const record = (term: string, position: number): void => {
    if (!wanted.has(term)) {
      return;
    }
    const old = terms.get(term);
    if (old) {
      old.count = Math.min(3, old.count + 1);
    } else {
      terms.set(term, { count: 1, position });
    }
  };
  // Fold ASCII case without shifting the offsets used to extract the original text.
  const text = entry.text.replace(/[A-Z]/g, (letter: string): string => letter.toLowerCase());
  const runs = lexicalRuns();
  let match = runs.exec(text);
  while (match) {
    const run = match[0];
    if (!han(run)) {
      length++;
      record(run, match.index);
    } else {
      length += run.length;
      for (let index = 0; index < run.length; index++) {
        if (singleHan) {
          record(run[index], match.index + index);
        }
        if (index + 1 < run.length) {
          record(run.slice(index, index + 2), match.index + index);
        }
        if (index + 2 < run.length) {
          record(run.slice(index, index + 3), match.index + index);
        }
      }
    }
    match = runs.exec(text);
  }
  return { entry, length, terms };
}

function excerpt(text: string, around: number): string {
  if (text.length <= MAX_EXCERPT_CHARS) {
    return text.trim();
  }
  const width = MAX_EXCERPT_CHARS - 2;
  const start = Math.max(0, Math.min(around - Math.floor(width / 3), text.length - width));
  const end = start + width;
  const visible = text.slice(start, end).replace(/^[\udc00-\udfff]|[\ud800-\udbff]$/g, '').trim();
  return (start > 0 ? '…' : '') + visible + (end < text.length ? '…' : '');
}

function includeExcerpt(entry: MemorySearchEntry, anchor: number): MemorySearchEntry {
  return { id: entry.id, text: excerpt(entry.text, anchor), sourceId: entry.sourceId, createdAt: entry.createdAt,
    kind: entry.kind };
}

function scoreDocument(document: DocumentMatch, weights: Map<string, number>,
  averageLength: number): ScoredEntry {
  let score = 0;
  let bestTermScore = 0;
  let anchor = 0;
  const normalization = BM25_K * (1 - BM25_B + BM25_B * document.length / averageLength);
  document.terms.forEach((hit: TermMatch, term: string): void => {
    const contribution = (weights.get(term) ?? 0) * hit.count * (BM25_K + 1) / (hit.count + normalization);
    score += contribution;
    if (contribution > bestTermScore) {
      bestTermScore = contribution;
      anchor = hit.position;
    }
  });
  const entry = includeExcerpt(document.entry, anchor);
  return { entry, score: score * (entry.kind === 'explicit' ? 1.24 : 1) };
}

function charTrigrams(text: string): Set<string> {
  const normalized = text.toLowerCase().replace(/[\s\p{P}]+/gu, '');
  const chars = Array.from(normalized);
  const grams = new Set<string>();
  if (chars.length > 0 && chars.length < 3) {
    grams.add(normalized);
  }
  for (let index = 0; index + 2 < chars.length; index++) {
    grams.add(chars[index] + chars[index + 1] + chars[index + 2]);
  }
  return grams;
}

function jaccard(left: Set<string>, right: Set<string>): number {
  const smaller = left.size <= right.size ? left : right;
  const larger = left.size <= right.size ? right : left;
  let intersection = 0;
  for (const gram of smaller) {
    if (larger.has(gram)) {
      intersection++;
    }
  }
  const union = left.size + right.size - intersection;
  return union > 0 ? intersection / union : 0;
}

function relativeRank(left: ScoredEntry, right: ScoredEntry): number {
  return right.score - left.score || right.entry.createdAt - left.entry.createdAt || left.entry.id.localeCompare(right.entry.id);
}

function rerank(candidates: ScoredEntry[], limit: number): MemorySearchEntry[] {
  if (candidates.length === 0) {
    return [];
  }
  candidates.sort(relativeRank);
  const bestScore = candidates[0].score;
  const pool: RankedEntry[] = [];
  const seenSources = new Set<string>();
  const examined = Math.max(30, limit * 4);
  for (const candidate of candidates) {
    if (candidate.score < bestScore * MIN_RELATIVE_SCORE || pool.length >= examined) {
      break;
    }
    const source = candidate.entry.sourceId.trim() || candidate.entry.id;
    if (source !== '' && seenSources.has(source)) {
      continue;
    }
    if (source !== '') {
      seenSources.add(source);
    }
    pool.push({ entry: candidate.entry, relevance: candidate.score / bestScore,
      grams: charTrigrams(candidate.entry.text), maxSimilarity: 0 });
  }

  const selected: MemorySearchEntry[] = [];
  while (selected.length < limit && pool.length > 0) {
    let bestIndex = -1;
    let bestMmr = -Infinity;
    for (let index = 0; index < pool.length; index++) {
      const candidate = pool[index];
      if (candidate.maxSimilarity >= NEAR_DUPLICATE) {
        continue;
      }
      const mmr = MMR_RELEVANCE * candidate.relevance - (1 - MMR_RELEVANCE) * candidate.maxSimilarity;
      if (mmr > bestMmr) {
        bestMmr = mmr;
        bestIndex = index;
      }
    }
    if (bestIndex < 0) {
      break;
    }
    const chosen = pool.splice(bestIndex, 1)[0];
    selected.push(chosen.entry);
    for (const candidate of pool) {
      candidate.maxSimilarity = Math.max(candidate.maxSimilarity, jaccard(candidate.grams, chosen.grams));
    }
  }
  return selected;
}

function lexicalCandidates(terms: Map<string, number>, entries: MemorySearchEntry[]): ScoredEntry[] {
  if (terms.size === 0) {
    return [];
  }
  const frequencies = new Map<string, number>();
  const matched: DocumentMatch[] = [];
  const singleHan = terms.size === 1 && /^[\u3400-\u9fff]$/.test(Array.from(terms.keys())[0]);
  let totalLength = 0;
  let documentCount = 0;
  for (const entry of entries) {
    const document = matchDocument(entry, terms, singleHan);
    if (document.length === 0) {
      continue;
    }
    documentCount++;
    totalLength += document.length;
    if (document.terms.size > 0) {
      matched.push(document);
      document.terms.forEach((_hit: TermMatch, term: string): void => {
        frequencies.set(term, (frequencies.get(term) ?? 0) + 1);
      });
    }
  }
  if (matched.length === 0) {
    return [];
  }

  // Robertson IDF multiplied by the query term's lexical weight.
  const weights = new Map<string, number>();
  frequencies.forEach((frequency: number, term: string): void => {
    const idf = Math.log(1 + (documentCount - frequency + 0.5) / (frequency + 0.5));
    weights.set(term, idf * (terms.get(term) ?? 0));
  });
  const averageLength = totalLength / documentCount;
  return matched.map((document: DocumentMatch): ScoredEntry => scoreDocument(document, weights, averageLength));
}

function addVectorRank(mixed: Map<string, ScoredEntry>, sources: Map<string, MemorySearchEntry>,
  matches: MemoryVectorMatch[], weight: number): void {
  matches.forEach((match: MemoryVectorMatch, index: number): void => {
    const score = weight / (RRF_K + index + 1);
    const old = mixed.get(match.id);
    if (old) {
      old.score += score;
    } else {
      const entry = sources.get(match.id);
      if (entry) {
        mixed.set(match.id, { entry: includeExcerpt(entry, match.anchor), score });
      }
    }
  });
}

// Reciprocal rank fusion follows BaiShou's independent lexical and vector rankings.
// https://github.com/foxletters-hq/BaiShou/blob/931a6e8c9269be5dec380413f70b9310ed9b2d23/packages/ai/src/rag/hybrid-search.ts
function fuseRanks(lexical: ScoredEntry[], local: MemoryVectorMatch[], semantic: MemoryVectorMatch[],
  entries: MemorySearchEntry[], limit: number): ScoredEntry[] {
  if (local.length === 0 && semantic.length === 0) {
    return lexical;
  }
  const mixed = new Map<string, ScoredEntry>();
  const sources = new Map<string, MemorySearchEntry>();
  for (const entry of entries) {
    sources.set(entry.id, entry);
  }
  lexical.sort(relativeRank);
  const lexicalWeight = semantic.length > 0 ? 0.35 : 0.70;
  const bestLexical = lexical[0]?.score ?? 0;
  for (let index = 0; index < Math.min(lexical.length, limit); index++) {
    const candidate = lexical[index];
    if (candidate.score < bestLexical * MIN_RELATIVE_SCORE) {
      break;
    }
    mixed.set(candidate.entry.id, { entry: candidate.entry, score: lexicalWeight / (RRF_K + index + 1) });
  }
  addVectorRank(mixed, sources, local, semantic.length > 0 ? 0.12 : 0.30);
  addVectorRank(mixed, sources, semantic, 0.65);
  return Array.from(mixed.values());
}

export function searchMemory(query: string, entries: MemorySearchEntry[], limit: number,
  signals?: MemorySearchSignals): MemorySearchEntry[] {
  const count = Math.trunc(limit);
  if (!Number.isFinite(count) || count < 1 || entries.length === 0 || query.trim() === '') {
    return [];
  }
  const terms = queryTerms(query);
  const lexical = lexicalCandidates(terms, entries);
  if (signals === undefined) {
    return rerank(lexical, count);
  }
  const oversample = Math.min(200, Math.max(30, count * 4));
  const local = signals.vectorIndex?.rank(terms, entries, oversample) ?? [];
  const semantic = signals.semantic ? rankSemanticVectors(signals.semantic, entries, oversample) : [];
  const candidates = fuseRanks(lexical, local, semantic, entries, oversample);
  for (const candidate of candidates) {
    if (signals.relatedIds?.has(candidate.entry.id)) {
      candidate.score *= GRAPH_BOOST;
    }
  }
  return rerank(candidates, count);
}
