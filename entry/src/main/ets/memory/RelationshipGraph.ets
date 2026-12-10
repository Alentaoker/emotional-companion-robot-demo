// SPDX-License-Identifier: AGPL-3.0-or-later
// Uses the exact-name anchor and bounded-neighbor design from BaiShou's GraphRAG.
// https://github.com/foxletters-hq/BaiShou/blob/931a6e8c9269be5dec380413f70b9310ed9b2d23/packages/core/src/graph/graph-rag.service.ts
import type { MemorySearchEntry } from './MemorySearch';

export interface RelationshipEdge {
  from: string;
  relation: string;
  to: string;
  evidence: MemorySearchEntry;
}

interface RelationKind {
  id: string;
  aliases: string[];
  singleValue: boolean;
}

interface RelationStatement {
  from: string;
  relation: RelationKind;
  to: string;
  revoked: boolean;
}

const MAX_SOURCE_COUNT = 480;
const MAX_SOURCE_TEXT = 1600;
const MAX_RESULTS = 4;
const SELF = '__self__';
const PERSON_NAME = '[\\u3400-\\u9fff]{2,5}?|[A-Za-z][A-Za-z-]{1,23}(?: [A-Za-z][A-Za-z-]{1,23})?';
const PERSON = `(${PERSON_NAME})`;
const PLACE = '([\\u3400-\\u9fffA-Za-z0-9· -]{2,28})';
const AT_WORK = /(?:公司|工作室|出版社|学校|学院|大学|医院|研究所|实验室|集团|工厂|门店|团队|银行|餐厅|咖啡店|事务所)$/;
const PERSONAL_RELATIONS: RelationKind[] = [
  { id: 'mother', aliases: ['妈妈', '母亲', 'mother', 'mom'], singleValue: true },
  { id: 'father', aliases: ['爸爸', '父亲', 'father', 'dad'], singleValue: true },
  { id: 'older-sister', aliases: ['姐姐'], singleValue: false },
  { id: 'younger-sister', aliases: ['妹妹'], singleValue: false },
  { id: 'older-brother', aliases: ['哥哥'], singleValue: false },
  { id: 'younger-brother', aliases: ['弟弟'], singleValue: false },
  { id: 'sister', aliases: ['sister'], singleValue: false },
  { id: 'brother', aliases: ['brother'], singleValue: false },
  { id: 'friend', aliases: ['朋友', '好友', 'friend'], singleValue: false },
  { id: 'colleague', aliases: ['同事', 'colleague', 'coworker'], singleValue: false },
  { id: 'teammate', aliases: ['队友', 'teammate'], singleValue: false },
  { id: 'roommate', aliases: ['室友', 'roommate'], singleValue: false },
  { id: 'partner', aliases: ['伴侣', 'partner'], singleValue: false }
];
const RESIDENCE: RelationKind = { id: 'lives-in', aliases: ['住在', '住哪', '住哪里', '居住', '哪里住', 'lives in', 'live in', 'live'], singleValue: true };
const WORK: RelationKind = { id: 'works-at', aliases: ['工作', '上班', '就职', 'work', 'works at', 'employment'], singleValue: false };
const ALL_RELATIONS: RelationKind[] = PERSONAL_RELATIONS.concat([RESIDENCE, WORK]);
const PERSONAL_PATTERN = PERSONAL_RELATIONS.map((kind: RelationKind): string => kind.aliases.join('|')).join('|');
const MUTUAL_RELATIONS: string[] = ['friend', 'colleague', 'teammate', 'roommate'];

const FAMILY_FORWARD_CN = new RegExp(`^我的?(${PERSONAL_PATTERN}) *(?:叫|名叫|名字是|是|不叫|不是) *${PERSON}$`, 'i');
const FAMILY_REVERSE_CN = new RegExp(`^${PERSON} *(?:是|不是|不再是) *我的?(${PERSONAL_PATTERN})$`, 'i');
const FAMILY_FORWARD_EN = new RegExp(`^my (${PERSONAL_PATTERN}) (?:is|is named|is called|is not|is no longer) ${PERSON}$`, 'i');
const FAMILY_REVERSE_EN = new RegExp(`^${PERSON} (?:is|is not|is no longer) my (${PERSONAL_PATTERN})$`, 'i');
const CORRECT_NAME_CN = new RegExp(`^我的?(${PERSONAL_PATTERN}) *(?:不叫|不是) *${PERSON} *[，,] *(?:而是|是|叫|其实叫) *${PERSON}$`, 'i');
const MUTUAL_CN = new RegExp(`^(我|${PERSON_NAME})(?:和|与)(我|${PERSON_NAME})(?:是|不是|不再是)(${PERSONAL_PATTERN})$`, 'i');
const MUTUAL_EN = new RegExp(`^${PERSON} and ${PERSON} (?:are|are not|are no longer) (${PERSONAL_PATTERN})s?$`, 'i');
const RESIDENCE_CN = new RegExp(`^(我|${PERSON_NAME})(?:现在|目前)?(?:住在|搬到|改住|不再住在|不住在)${PLACE}$`, 'i');
const WORK_CN = new RegExp(`^(我|${PERSON_NAME})(?:现在|目前)?(?:在|不在|不再在)${PLACE}(?:工作|上班)了?$`, 'i');
const RESIDENCE_EN = new RegExp(`^(I|${PERSON_NAME}) (?:live in|lives in|moved to|do not live in|does not live in|no longer lives? in) ${PLACE}$`, 'i');
const WORK_EN = new RegExp(`^(I|${PERSON_NAME}) (?:works? at|works? for|no longer works? at|no longer works? for) ${PLACE}$`, 'i');
const SPECULATION = /^(?:假设|假如|如果|据说|有人说|梦见|想象|从前|if\b|maybe\b|suppose\b|i heard\b)|(?:以前|曾经|可能|好像|听说|大概|或许|打算|计划|不想|将要|曾住在|曾在|used to\b|might\b|probably\b|\bwill\b|\bwould\b)/i;
const REVOKED = /(?:不叫|不是|不再|不住在|不在|\b(?:is|are|do|does) not\b|\bno longer\b)/i;
const INVALID_ENTITY = /^(?:(?:我|我的|这位|那位)?(?:朋友|同事|姐姐|弟弟|家人)|这个人|那个人|某人|那边|这里|那里|自己|我们|他们|她们|他|她|它|我家|公司|家里|他家|她家|myself|someone|nobody|they|he|she|here|there|home|that|a friend|a coworker)$/i;

function normalize(value: string): string {
  return value.trim().toLowerCase();
}

function relationFor(name: string): RelationKind | undefined {
  const label = normalize(name);
  return PERSONAL_RELATIONS.find((relation: RelationKind): boolean => relation.aliases.includes(label));
}

function statement(from: string, relation: RelationKind, to: string, revoked: boolean): RelationStatement | undefined {
  const source = normalize(from);
  if (INVALID_ENTITY.test(source) || INVALID_ENTITY.test(to) || normalize(to) === source) {
    return undefined;
  }
  return { from: source === '我' || source === 'i' ? SELF : from, relation, to, revoked };
}

function extractStatement(clause: string): RelationStatement | undefined {
  if (SPECULATION.test(clause)) {
    return undefined;
  }
  const revoked = REVOKED.test(clause);
  const fromSelf = FAMILY_FORWARD_CN.exec(clause) ?? FAMILY_FORWARD_EN.exec(clause);
  if (fromSelf) {
    const relation = relationFor(fromSelf[1]);
    return relation ? statement(SELF, relation, fromSelf[2], revoked) : undefined;
  }
  const toSelf = FAMILY_REVERSE_CN.exec(clause) ?? FAMILY_REVERSE_EN.exec(clause);
  if (toSelf) {
    const relation = relationFor(toSelf[2]);
    return relation ? statement(SELF, relation, toSelf[1], revoked) : undefined;
  }
  const mutual = MUTUAL_CN.exec(clause) ?? MUTUAL_EN.exec(clause);
  if (mutual) {
    const relation = relationFor(mutual[3]);
    if (relation && MUTUAL_RELATIONS.includes(relation.id)) {
      const from = mutual[2] === '我' ? mutual[2] : mutual[1];
      const to = mutual[2] === '我' ? mutual[1] : mutual[2];
      return statement(from, relation, to, revoked);
    }
  }
  const residence = RESIDENCE_CN.exec(clause) ?? RESIDENCE_EN.exec(clause);
  if (residence) {
    return statement(residence[1], RESIDENCE, residence[2], revoked);
  }
  const workCn = WORK_CN.exec(clause);
  if (workCn && AT_WORK.test(workCn[2])) {
    return statement(workCn[1], WORK, workCn[2], revoked);
  }
  const workEn = WORK_EN.exec(clause);
  return workEn && /^[A-Z]/.test(workEn[2]) ? statement(workEn[1], WORK, workEn[2], revoked) : undefined;
}

interface Mention {
  statement: RelationStatement;
  text: string;
}

function extractMentions(line: string): Mention[] {
  let original = line.trim();
  if (/[？?]/.test(original) || SPECULATION.test(original)) {
    return [];
  }
  original = original.replace(/^(?:(?:请)?记住[：:\s]+|更正一下[，,：:\s]+)/, '');
  const correction = CORRECT_NAME_CN.exec(original);
  const relation = correction ? relationFor(correction[1]) : undefined;
  const mentions: Mention[] = [];
  if (correction && relation) {
    const previous = statement(SELF, relation, correction[2], true);
    const next = statement(SELF, relation, correction[3], false);
    if (next) {
      mentions.push({ statement: next, text: line.trim() });
    }
    if (previous) {
      mentions.push({ statement: previous, text: line.trim() });
    }
    return mentions;
  }
  for (const raw of original.split(/[，,]/).reverse()) {
    const text = raw.trim();
    const found = extractStatement(text);
    if (found) {
      mentions.push({ statement: found, text });
    }
  }
  return mentions;
}

export function buildRelationshipGraph(entries: MemorySearchEntry[]): RelationshipEdge[] {
  const recent = entries.slice().sort((left: MemorySearchEntry, right: MemorySearchEntry): number =>
    right.createdAt - left.createdAt).slice(0, MAX_SOURCE_COUNT);
  const claimed = new Set<string>();
  const edges: RelationshipEdge[] = [];
  for (const entry of recent) {
    const lines = entry.text.slice(0, MAX_SOURCE_TEXT).split(/[。.!！；;\r\n]+/);
    if (entry.text.length > MAX_SOURCE_TEXT) {
      lines.pop();
    }
    for (const line of lines.reverse()) {
      for (const mention of extractMentions(line)) {
        const found = mention.statement;
        const from = normalize(found.from);
        const to = normalize(found.to);
        const base = `${from}:${found.relation.id}`;
        const mutual = from !== SELF && MUTUAL_RELATIONS.includes(found.relation.id);
        const edge = mutual ? [from, to].sort().join(':') + ':' + found.relation.id : `${base}:${to}`;
        if (claimed.has(base)) {
          continue;
        }
        if (claimed.has(edge)) {
          // A superseded unique value cannot make an even older value current again.
          if (found.relation.singleValue && !found.revoked) {
            claimed.add(base);
          }
          continue;
        }
        claimed.add(edge);
        if (!found.revoked) {
          if (found.relation.singleValue) {
            claimed.add(base);
          }
          const evidence: MemorySearchEntry = {
            id: entry.id, sourceId: entry.sourceId, kind: entry.kind, createdAt: entry.createdAt, text: mention.text
          };
          edges.push({ from: found.from, relation: found.relation.id, to: found.to, evidence });
        }
      }
    }
  }
  return edges;
}

function queryNames(query: string, label: string): boolean {
  if (label === SELF) {
    return false;
  }
  const name = normalize(label);
  return /[\u3400-\u9fff]/.test(name) ? query.includes(name) : (` ${query.replace(/[^a-z0-9 -]/g, ' ')} `).includes(` ${name} `);
}

function mentionedKinds(query: string): Set<string> {
  const result = new Set<string>();
  for (const kind of ALL_RELATIONS) {
    if (kind.aliases.some((alias: string): boolean => queryNames(query, alias))) {
      result.add(kind.id);
    }
  }
  return result;
}

function requestedSelfKinds(query: string): Set<string> {
  const kinds = new Set<string>();
  for (const kind of PERSONAL_RELATIONS) {
    if (kind.aliases.some((label: string): boolean =>
      query.includes(`我${label}`) || query.includes(`我的${label}`) || queryNames(query, `my ${label}`))) {
      kinds.add(kind.id);
    }
  }
  if (/(?:我.{0,4}住哪|我.{0,4}住在.{0,2}哪里|我的住址|where do i live)/.test(query)) {
    kinds.add(RESIDENCE.id);
  }
  if (/(?:我.{0,4}在哪.{0,2}(?:工作|上班)|我的工作单位|where do i work)/.test(query)) {
    kinds.add(WORK.id);
  }
  return kinds;
}

export function recallRelationships(query: string, entries: MemorySearchEntry[], limit: number = 2): MemorySearchEntry[] {
  const count = Math.min(MAX_RESULTS, Math.trunc(limit));
  const text = normalize(query.slice(0, 480));
  if (!Number.isFinite(limit) || count < 1 || text === '') {
    return [];
  }
  const edges = buildRelationshipGraph(entries);
  const mentioned = mentionedKinds(text);
  const selfKinds = requestedSelfKinds(text);
  const ranked = edges.filter((edge: RelationshipEdge): boolean =>
    queryNames(text, edge.from) || queryNames(text, edge.to) || (edge.from === SELF && selfKinds.has(edge.relation)));
  // From a named person or relationship label, expand to a property requested in the same question.
  const people = new Map<string, RelationshipEdge>();
  for (const edge of ranked) {
    if (mentioned.has(edge.relation) && (edge.from === SELF || MUTUAL_RELATIONS.includes(edge.relation))) {
      const other = queryNames(text, edge.to) ? edge.from : edge.to;
      if (other !== SELF) {
        people.set(normalize(other), edge);
      }
    }
  }
  const selected: MemorySearchEntry[] = [];
  const push = (edge: RelationshipEdge): void => {
    const evidence = edge.evidence;
    const source = evidence.sourceId || evidence.id;
    const old = selected.find((entry: MemorySearchEntry): boolean => (entry.sourceId || entry.id) === source);
    if (old) {
      if (!old.text.includes(evidence.text) && old.text.length + evidence.text.length < 480) {
        old.text += `；${evidence.text}`;
      }
    } else if (selected.length < count) {
      selected.push({ id: evidence.id, text: evidence.text, sourceId: evidence.sourceId,
        kind: evidence.kind, createdAt: evidence.createdAt });
    }
  };
  const expansion = edges.find((edge: RelationshipEdge): boolean =>
    people.has(normalize(edge.from)) && mentioned.has(edge.relation) &&
    (edge.relation === RESIDENCE.id || edge.relation === WORK.id));
  if (count >= 2 && expansion) {
    const bridge = people.get(normalize(expansion.from));
    if (bridge) {
      push(bridge);
      push(expansion);
    }
  }
  for (const edge of ranked) {
    if (mentioned.has(edge.relation) && (queryNames(text, edge.from) || queryNames(text, edge.to))) {
      push(edge);
    }
  }
  for (const edge of ranked) {
    push(edge);
  }
  return selected;
}
