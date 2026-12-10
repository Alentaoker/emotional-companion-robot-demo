import type { Moment, RecallContext } from '../models/CompanionModels';

interface JournalSignal {
  id: string;
  terms: Set<string>;
  strength: number;
}

interface Candidate {
  moment: Moment;
  terms: Set<string>;
  weight: number;
}

const DAY_MS = 24 * 60 * 60 * 1000;
const RECENT_EXPOSURES = 8;
const COMMON_TERMS: Set<string> = new Set<string>([
  '一个', '一下', '什么', '怎么', '这个', '那个', '之前', '还是', '已经', '现在', '今天', '昨天', '最近', '明天',
  '记得', '记住', '告诉', '我的', '你的', '自己', '我们', '可以', '以前', '时候', '我说', '说过', '我想', '我觉得',
  '有点', '真的', '感觉', '好像', '然后', '这样', '那样', '不知道', '没什么', '为什么', '是不是',
  'the', 'and', 'with', 'that', 'this', 'have', 'you', 'for', 'not', 'but', 'what', 'how', 'are', 'was',
  'it', 'to', 'is', 'of', 'in', 'on', 'my', 'me', 'so', 'do', 'at', 'up', 'an', 'be', 'as', 'or'
]);

function termsFrom(text: string): Set<string> {
  const terms = new Set<string>();
  const runs = text.slice(0, 600).toLowerCase().match(/[a-z0-9]{2,}|[\u3400-\u9fff]+/g) || [];
  for (const run of runs) {
    if (!/^[\u3400-\u9fff]/.test(run)) {
      if (!COMMON_TERMS.has(run)) {
        terms.add(run);
      }
      continue;
    }
    for (let index = 0; index + 1 < run.length; index++) {
      const pair = run.substring(index, index + 2);
      if (!COMMON_TERMS.has(pair)) {
        terms.add(pair);
      }
      if (index + 2 < run.length) {
        const phrase = run.substring(index, index + 3);
        if (!COMMON_TERMS.has(phrase)) {
          terms.add(phrase);
        }
      }
    }
  }
  return terms;
}

function addContext(target: Map<string, number>, messages: string[], strength: number, limit: number): void {
  messages.slice(0, limit).forEach((message: string, position: number): void => {
    const weight = strength / (1 + position * 0.16);
    termsFrom(message).forEach((term: string): void => {
      target.set(term, Math.max(target.get(term) ?? 0, weight));
    });
  });
}

function recentJournal(moments: Moment[], now: number): JournalSignal[] {
  const recent = moments.filter((moment: Moment): boolean =>
    moment.createdAt >= now - 14 * DAY_MS && moment.text.trim() !== '');
  recent.sort((left: Moment, right: Moment): number => right.createdAt - left.createdAt);
  return recent.slice(0, 5).map((moment: Moment, index: number): JournalSignal => {
    return { id: moment.id, terms: termsFrom(moment.text), strength: 0.45 / (1 + index * 0.25) };
  });
}

function termStrength(term: string): number {
  if (/^[\u3400-\u9fff]/.test(term)) {
    return term.length >= 3 ? 0.8 : 0.25;
  }
  return term.length >= 4 ? 0.85 : 0.28;
}

export class RecallPicker {
  private readonly shown: Set<string> = new Set<string>();
  private readonly recent: string[] = [];

  pick(moments: Moment[], context: RecallContext, random: () => number = Math.random): Moment | undefined {
    const byId = new Map<string, Moment>();
    moments.forEach((moment: Moment): void => {
      if (!byId.has(moment.id) && (moment.text.trim() !== '' || moment.photoPath !== '')) {
        byId.set(moment.id, moment);
      }
    });
    const valid = Array.from(byId.values());
    if (valid.length === 0) {
      return undefined;
    }
    // With three or more records, keep at least two choices at the start of each round.
    const cooldownCount = valid.length === 2 ? 1 : Math.min(RECENT_EXPOSURES, Math.max(0, valid.length - 2));
    const cooldown = new Set<string>(this.recent.slice(this.recent.length - cooldownCount));
    let pool = valid.filter((moment: Moment): boolean => !this.shown.has(moment.id) && !cooldown.has(moment.id));
    if (pool.length === 0) {
      this.shown.clear();
      pool = valid.filter((moment: Moment): boolean => !cooldown.has(moment.id));
    }

    const now = Date.now();
    const conversation = new Map<string, number>();
    addContext(conversation, context.currentMessages, 1, 6);
    addContext(conversation, context.recentMessages, 0.65, 8);
    addContext(conversation, context.explicitMemories, 0.4, 8);
    const journal = recentJournal(valid, now);

    const frequency = new Map<string, number>();
    const candidates: Candidate[] = pool.map((moment: Moment): Candidate => {
      const terms = termsFrom(moment.text);
      terms.forEach((term: string): void => {
        frequency.set(term, (frequency.get(term) ?? 0) + 1);
      });
      return { moment, terms, weight: 0 };
    });
    let total = 0;
    candidates.forEach((candidate: Candidate): void => {
      let relevance = 0;
      candidate.terms.forEach((term: string): void => {
        let signal = conversation.get(term) ?? 0;
        journal.forEach((note: JournalSignal): void => {
          if (note.id !== candidate.moment.id && note.terms.has(term)) {
            signal = Math.max(signal, note.strength);
          }
        });
        const occurrences = frequency.get(term) ?? 1;
        relevance += signal * termStrength(term) / Math.sqrt(occurrences);
      });
      // Keep every candidate drawable, including photos without a caption.
      const age = candidate.moment.createdAt < now - 7 * DAY_MS ? 1.2 : 1;
      candidate.weight = age + Math.min(4, relevance);
      total += candidate.weight;
    });

    let threshold = random() * total;
    let selected = candidates[candidates.length - 1].moment;
    for (const candidate of candidates) {
      threshold -= candidate.weight;
      if (threshold < 0) {
        selected = candidate.moment;
        break;
      }
    }
    this.shown.add(selected.id);
    const previous = this.recent.indexOf(selected.id);
    if (previous >= 0) {
      this.recent.splice(previous, 1);
    }
    this.recent.push(selected.id);
    if (this.recent.length > RECENT_EXPOSURES) {
      this.recent.shift();
    }
    return selected;
  }
}
