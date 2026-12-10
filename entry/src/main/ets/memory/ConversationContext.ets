// SPDX-License-Identifier: AGPL-3.0-or-later
// Conversation context layering follows BaiShou's context-window builder.
// https://github.com/foxletters-hq/BaiShou/blob/931a6e8c9269be5dec380413f70b9310ed9b2d23/packages/ai/src/agent/context-window.builder.ts
import type { Message } from '../models/CompanionModels';

export interface ConversationContext {
  summary: string;
  recent: Message[];
}

interface Excerpt {
  text: string;
  key: string;
  order: number;
  score: number;
  remembered: boolean;
}

const RECENT_LIMIT = 18;
const EXCERPT_LIMIT = 5;
const SOURCE_LIMIT = 600;
const EXCERPT_LENGTH = 132;
const REMEMBER_PREFIX = /^(?:(?:请|帮我|替我)\s*)?记住(?:[：:\s]+|(?=我))/;
const LEGACY_RECALL = /\n\n(?:\d{4}年\d{1,2}月\d{1,2}日的随记[：:]|【引用随记】)[\s\S]*$/;
const SUBSTANTIVE_CUE = /(?:我(?:叫|住|喜欢|不喜欢|讨厌|希望|想要|打算|决定|习惯|担心|害怕|在意|难过|开心|焦虑|答应|搬到)|(?:决定|约好|计划|约定|在意|担心|难过|开心|焦虑))/;
const COMMON_CHARACTERS = '我你他她它们的得地了和是在有不就还可以吗对什么这那个着也都过吧啊哦会要能';

function findRecentStart(messages: Message[]): number {
  const earliest = Math.max(0, messages.length - RECENT_LIMIT);
  for (let i = earliest; i < messages.length; i++) {
    if (messages[i].role === 'user' && (i === 0 || messages[i - 1].role !== 'user')) {
      return i;
    }
  }
  // A long run of user messages can exceed the cap on its own.
  for (let i = earliest; i < messages.length; i++) {
    if (messages[i].role === 'user') {
      return i;
    }
  }
  return messages.length;
}

export function memoryTextFromMessage(message: Message): string {
  if (message.role !== 'user') {
    return '';
  }
  const original = message.content.trim();
  const text = original.replace(LEGACY_RECALL, '').trim();
  const recallPrompt = text === '想聊聊这段随记。' && (message.recallMomentId !== undefined || text !== original);
  const sharedPrompt = text === '想聊聊这段时间的随记。' && message.sharedMemoryText !== undefined;
  const carePrompt = text === '想聊聊这个。' && message.careQuote !== undefined;
  return recallPrompt || sharedPrompt || carePrompt ? '' : text;
}

function extractSentences(text: string, remembered: boolean): string[] {
  return remembered ? [text] : (text.match(/[^。！？!?；;\r\n]+[。！？!?；;]?/g) ?? []);
}

function excerptText(sentence: string): string {
  const text = sentence.trim().replace(/\s+/g, ' ');
  return text.length > EXCERPT_LENGTH ? `${text.slice(0, EXCERPT_LENGTH - 1)}…` : text;
}

function excerptKey(text: string): string {
  return text.replace(REMEMBER_PREFIX, '').toLowerCase().replace(/[\s。！？!?；;：:，,.、…]/g, '');
}

function queryTerms(query: string): Set<string> {
  const terms = new Set<string>();
  const words = query.slice(0, 160).toLowerCase().match(/[a-z0-9]{2,}|[\u3400-\u9fff]+/g) ?? [];
  for (const word of words) {
    if (/^[a-z0-9]/.test(word)) {
      terms.add(word);
      continue;
    }
    for (let i = 0; i < word.length; i++) {
      const character = word.charAt(i);
      if (!COMMON_CHARACTERS.includes(character)) {
        terms.add(character);
      }
      if (i + 1 < word.length) {
        const next = word.charAt(i + 1);
        if (!COMMON_CHARACTERS.includes(character) || !COMMON_CHARACTERS.includes(next)) {
          terms.add(character + next);
        }
      }
    }
  }
  return terms;
}

function scoreExcerpt(text: string, key: string, remembered: boolean, terms: Set<string>): number {
  let relevance = 0;
  for (const term of terms) {
    if (key.includes(term)) {
      relevance += term.length > 1 ? 3 : 1;
    }
    if (relevance >= 12) {
      break;
    }
  }
  const substantive = SUBSTANTIVE_CUE.test(text) ? 3 : key.length >= 12 ? 1 : 0;
  return Math.min(relevance, 12) + substantive + (remembered ? 14 : 0);
}

export function buildConversationContext(messages: Message[], query: string): ConversationContext {
  const start = findRecentStart(messages);
  const recent = messages.slice(start);
  const recentKeys = new Set<string>();
  for (const message of recent) {
    const text = memoryTextFromMessage(message).slice(0, SOURCE_LIMIT);
    for (const sentence of extractSentences(text, REMEMBER_PREFIX.test(text))) {
      recentKeys.add(excerptKey(excerptText(sentence)));
    }
  }

  const terms = queryTerms(query);
  const excerpts: Excerpt[] = [];
  for (let i = start - 1; i >= 0; i--) {
    const original = memoryTextFromMessage(messages[i]).slice(0, SOURCE_LIMIT);
    const remembered = REMEMBER_PREFIX.test(original);
    for (const sentence of extractSentences(original, remembered)) {
      const text = excerptText(sentence);
      const key = excerptKey(text);
      if (key.length < (remembered ? 2 : 5) || recentKeys.has(key) || (!remembered && /[？?]$/.test(text))) {
        continue;
      }
      const score = scoreExcerpt(text, key, remembered, terms);
      if (score === 0 || (excerpts.length === EXCERPT_LIMIT && score <= excerpts[excerpts.length - 1].score)) {
        continue;
      }
      const duplicate = excerpts.findIndex((item: Excerpt): boolean => item.key === key);
      if (duplicate >= 0) {
        if (excerpts[duplicate].score >= score) {
          continue;
        }
        excerpts.splice(duplicate, 1);
      }
      excerpts.push({ text, key, score, order: i, remembered });
      excerpts.sort((left: Excerpt, right: Excerpt): number => right.score - left.score || right.order - left.order);
      if (excerpts.length > EXCERPT_LIMIT) {
        excerpts.pop();
      }
    }
  }

  excerpts.sort((left: Excerpt, right: Excerpt): number => left.order - right.order);
  const summary = excerpts.map((item: Excerpt): string =>
    `- ${item.remembered ? '用户明确请记住的原话' : '用户原话'}「${item.text}」`).join('\n');
  return { summary, recent };
}
