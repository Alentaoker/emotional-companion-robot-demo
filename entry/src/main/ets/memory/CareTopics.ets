import type { Memory, Message, Moment } from '../models/CompanionModels';
import { CareCardData, CareHistory, CarePreferences, CareSource, CareState, CareTopic } from '../models/CareModels';
import { localDate } from '../infrastructure/storage/StorageDate';

const HOUR = 3600000;
const DAY = 24 * HOUR;
const SENSITIVE = /就诊|药|治疗|医嘱|医学|病历|化疗|放疗|精神障碍|心理咨询|心理疾病|心理治疗|焦虑症|创伤后|过敏|痛风|失眠症|心梗|心肌|哮喘|癫痫|绝食|急救|诊所|症状|处方|自伤|自尽|寻死|不想再活|伤害他人|割腕|跳楼|诊断|确诊|复诊|看病|看医生|病情|体检|复查|手术|住院|医院|门诊|疾病|医疗|癌|肿瘤|抑郁|焦虑|精神科|自残|自杀|轻生|崩溃|伤害自己|不想活|想死|活不下去|结束生命|过量|心理危机|孕检|怀孕|流产|血压|心脏病|糖尿病|suicid|depress|selfharm|diagnos|medicat|cancer|hospital|anxiety|prescription|symptom|therapy|overdose|diabetes|medical|psychiatr|healthcare/i;
const PRIVATE_QUERY = /[0-9]{7,}|身份证|银行卡|家庭住址|手机号|密码|密钥|验证码|api.?key|bearer|https?:|[@<>]|www\.|sk-|tvly-/i;
// Never turn arbitrary n-grams (names, addresses or a journal sentence) into a network query.
const INTERESTS = [
  '露营', '徒步', '骑行', '爬山', '登山', '野餐', '观鸟', '钓鱼', '跑步', '马拉松', '游泳',
  '羽毛球', '乒乓球', '网球', '篮球', '足球', '滑雪', '瑜伽', '攀岩', '健身', '滑板', '潜水',
  '旅行', '旅游', '自驾游', '摄影', '拍照', '胶片', '观星', '天文', '烘焙', '做饭', '美食',
  '咖啡', '手冲咖啡', '咖啡豆', '乌龙茶', '绿茶', '红茶', '面包', '蛋糕', '甜点', '园艺',
  '种花', '养花', '多肉植物', '绿植', '桂花', '养猫', '养狗', '猫咪', '狗狗', '养鱼',
  '钢琴', '吉他', '古筝', '小提琴', '唱歌', '音乐', '音乐会', '演唱会', '爵士乐', '古典乐',
  '绘画', '画画', '水彩', '油画', '书法', '手工', '陶艺', '编织', '拼图', '围棋', '象棋',
  '电影', '纪录片', '话剧', '动画', '动漫', '小说', '科幻', '科幻小说', '阅读', '读书', '写作',
  '博物馆', '展览', '历史', '考古', '英语', '日语', '法语', '编程', '人工智能', '机器人',
  '游戏开发', '游戏设计', '鸿蒙开发', '鸿蒙', '桌游', '桌面收纳', '装修', '插花', '舞蹈',
  '跳舞', '剪辑', '模型制作', '3D打印', 'Python', 'Godot', 'Unity', 'Rust', 'HarmonyOS'
];
const DATE_TERM = /(?:\d{4}年)?\d{1,2}月\d{1,2}[日号]|(?:下下|下|本|这)?(?:个)?(?:周|星期|礼拜)[一二三四五六日天]|大后天|后天|明天|明早|明晚|今天|今晚/;
const EVENT_TERM = /面试|笔试|复试|答辩|考试|考研|出差|搬家|入职|报到|开学|毕业典礼|生日|婚礼|比赛|演出|演讲|汇报|出发|旅行|约会|家长会|体检|复查|手术|复诊|看病|就诊|看医生|住院|去医院/;

export function careDay(now: number): string {
  return localDate(new Date(now));
}

function midnight(time: number): number {
  const date = new Date(time);
  return new Date(date.getFullYear(), date.getMonth(), date.getDate()).getTime();
}

function shiftDay(time: number, amount: number): number {
  const date = new Date(time);
  date.setDate(date.getDate() + amount);
  return date.getTime();
}

export function careQuery(input: string): string {
  const text = input.trim().replace(/\s+/g, ' ');
  const compact = text.replace(/[\s_\-，、。·.]/g, '');
  if (text.length > 60 || !compact || SENSITIVE.test(compact) || PRIVATE_QUERY.test(text) ||
    PRIVATE_QUERY.test(compact) || /[\u0000-\u001f\u007f\u200b-\u200f\u202a-\u202e\ufeff]/.test(text)) {
    return '';
  }
  return text;
}

export function eventDate(term: string, createdAt: number): number {
  const today = midnight(createdAt);
  const parts = term.match(/^(?:(\d{4})年)?(\d{1,2})月(\d{1,2})[日号]$/);
  if (parts) {
    const month = Number(parts[2]) - 1;
    const day = Number(parts[3]);
    let year = parts[1] ? Number(parts[1]) : new Date(today).getFullYear();
    if (!parts[1] && new Date(year, month, day).getTime() < today) {
      year++;
    }
    const date = new Date(year, month, day);
    return date.getMonth() === month && date.getDate() === day && date.getTime() >= today ? date.getTime() : 0;
  }
  if (term === '大后天' || term === '后天' || /^明[天早晚]$/.test(term) || /^今[天晚]$/.test(term)) {
    return shiftDay(today, term === '大后天' ? 3 : term === '后天' ? 2 : term.startsWith('明') ? 1 : 0);
  }
  const dayOfWeek = '一二三四五六日'.indexOf(term.slice(-1).replace('天', '日'));
  if (dayOfWeek < 0 || !DATE_TERM.test(term)) {
    return 0;
  }
  const offset = dayOfWeek - ((new Date(today).getDay() + 6) % 7);
  const weeks = term.startsWith('下下') ? 2 : term.startsWith('下') ? 1 : 0;
  if (offset < 0 && /^[本这]/.test(term)) {
    return 0;
  }
  return shiftDay(today, offset + (weeks || (offset < 0 ? 1 : 0)) * 7);
}

function eventFrom(source: CareSource): CareTopic | undefined {
  const text = source.text.slice(0, 600);
  for (const clause of text.split(/[。！？；\n]/)) {
    const when = clause.match(DATE_TERM);
    const event = clause.match(EVENT_TERM);
    if (!when || !event || /上周|上星期|上礼拜|上个星期|上个礼拜|上个周|去年|上个月|取消|推迟|改期|不去|不用|没有|结束了|已经|[过完]了|没去/.test(clause)) {
      continue;
    }
    const time = eventDate(when[0], source.createdAt);
    if (!time) {
      continue;
    }
    const t = new CareTopic();
    t.kind = 'event';
    t.eventAt = time;
    t.keyword = event[0];
    t.sensitive = SENSITIVE.test(text);
    t.title = when[0] + (t.sensitive ? '的事' : event[0]);
    t.id = 'event:' + careDay(time) + ':' + (t.sensitive ? 'private' : event[0]);
    t.sources = [source];
    return t;
  }
  return undefined;
}

export function careSources(moments: Moment[], memories: Memory[], now: number): CareSource[] {
  const sources: CareSource[] = [];
  const seen = new Set<string>();
  for (const moment of moments) {
    if (moment.createdAt <= now && moment.text.trim() && !seen.has(moment.id)) {
      seen.add(moment.id);
      sources.push({ kind: 'journal', id: moment.id, text: moment.text.trim(), createdAt: moment.createdAt });
    }
  }
  for (const memory of memories) {
    const key = memory.sourceId || memory.id;
    if (memory.createdAt <= now && memory.text.trim() && !seen.has(key)) {
      seen.add(key);
      sources.push({ kind: 'memory', id: memory.id, text: memory.text.trim(), createdAt: memory.createdAt });
    }
  }
  return sources.sort((a: CareSource, b: CareSource): number => b.createdAt - a.createdAt);
}

function publicTerms(source: CareSource): string[] {
  if (SENSITIVE.test(source.text.replace(/\s/g, ''))) {
    return [];
  }
  const content = source.text.slice(0, 1200).toLowerCase();
  return INTERESTS.filter((item: string): boolean => content.includes(item.toLowerCase()));
}

function describe(t: CareTopic, state: CareState, now: number): void {
  const h = state.history.find((item: CareHistory): boolean => item.id === t.id);
  t.disabled = h?.disabled === true;
  t.completed = t.completed || h?.completed === true;
  if (t.disabled) {
    t.status = '已停用';
  } else if (t.completed) {
    t.status = '已跟进';
  } else if (h && h.until > now) {
    const d = new Date(h.until);
    t.status = careDay(h.until) === careDay(now) ?
      '冷却中，稍后再提' : '冷却中，' + (d.getMonth() + 1) + ' 月 ' + d.getDate() + ' 日后可再提';
  } else if (t.kind === 'event' && shiftDay(t.eventAt, 3) <= now) {
    t.status = '已过期';
  }
}

export function recognizeTopics(sources: CareSource[], messages: Message[], state: CareState, now: number): CareTopic[] {
  const events = new Map<string, CareTopic>();
  const interests = new Map<string, CareTopic>();
  const cutoff = now - 14 * DAY;
  // Rebuild titles and sources from the original records, never from a persisted copy of their text.
  const retained = new Set<string>(state.history.filter((h: CareHistory): boolean =>
    h.disabled || h.until > now).map((h: CareHistory): string => h.id));
  for (const source of sources) {
    const event = eventFrom(source);
    if (event && (shiftDay(event.eventAt, 30) > now || retained.has(event.id))) {
      const previous = events.get(event.id);
      if (previous) {
        if (source.kind === 'memory') {
          previous.sources.unshift(source);
        } else {
          previous.sources.push(source);
        }
      } else {
        events.set(event.id, event);
      }
    }
    if (source.createdAt < cutoff && retained.size === 0) {
      continue;
    }
    for (const term of publicTerms(source)) {
      const id = 'interest:' + term;
      if (source.createdAt < cutoff && !retained.has(id)) {
        continue;
      }
      let topic = interests.get(id);
      if (!topic) {
        topic = new CareTopic();
        topic.kind = 'interest';
        topic.title = term;
        topic.id = id;
        interests.set(id, topic);
      }
      if (topic.sources.length < 3) {
        topic.sources.push(source);
      }
    }
  }
  const result = Array.from(events.values());
  for (const t of result) {
    t.completed = messages.some((m: Message): boolean => m.role === 'user' && m.createdAt >= t.eventAt &&
      m.createdAt <= now && m.content.includes(t.keyword));
    describe(t, state, now);
  }
  result.sort((a: CareTopic, b: CareTopic): number => {
    const aManual = a.sources[0].kind === 'memory';
    const bManual = b.sources[0].kind === 'memory';
    return aManual !== bManual ? (aManual ? -1 : 1) : b.eventAt - a.eventAt;
  });
  const candidates = Array.from(interests.values()).filter((t: CareTopic): boolean =>
    t.sources.length >= 3 || retained.has(t.id));
  for (const t of candidates) {
    if (candidates.some((other: CareTopic): boolean => other.title !== t.title && other.title.includes(t.title) &&
      other.sources.length >= 3 && !retained.has(t.id))) {
      continue;
    }
    describe(t, state, now);
    result.push(t);
  }
  return result;
}

export function validPreferences(p: CarePreferences): boolean {
  return !!p && typeof p.enabled === 'boolean' && ['off', 'ask', 'auto'].includes(p.mode) &&
    [1, 2, 3, 4, 5].includes(p.dailyLimit) && [12, 24, 48].includes(p.idleHours);
}

export function refreshDay(state: CareState, now: number): void {
  const day = careDay(now);
  if (state.day !== day) {
    state.day = day;
    state.localCount = 0;
    state.searches = 0;
    state.greeted = [];
    state.anniversaryShown = false;
    state.quotaBlocked = false;
    state.history = state.history.filter((item: CareHistory): boolean => item.disabled || item.query !== '' ||
      item.declines > 0 || item.until > now || (item.completed && item.id.slice(6, 16) >= careDay(shiftDay(now, -30))));
  }
}

export function historyFor(state: CareState, id: string): CareHistory {
  let h = state.history.find((item: CareHistory): boolean => item.id === id);
  if (!h) {
    h = new CareHistory();
    h.id = id;
    state.history.push(h);
  }
  return h;
}

function quoteSource(source: CareSource): string {
  const text = source.text.replace(/\s+/g, ' ');
  return careDay(source.createdAt) + (source.kind === 'journal' ? ' 随记' : ' 记忆') +
    '「' + text.slice(0, 35) + (text.length > 35 ? '…' : '') + '」';
}

function reasonFor(topic: CareTopic): string {
  return topic.sources.slice(0, 3).map((s: CareSource): string => quoteSource(s)).join('\n');
}

function followUp(t: CareTopic, now: number): string {
  const day = t.eventAt === midnight(now) ? '今天' : shiftDay(t.eventAt, 1) === midnight(now) ? '昨天' : '前天';
  if (t.sensitive) {
    return day + '的事，想聊聊吗？不想说也没关系。';
  }
  if (t.keyword === '生日') {
    return day + '的生日，过得怎么样？';
  }
  const nervous = t.sources.some((s: CareSource): boolean => /有点紧张|很紧张|好紧张/.test(s.text));
  return day + t.keyword + '怎么样？' + (nervous ? '之前的紧张，有没有缓和一点？' : '');
}

function anniversary(moments: Moment[], now: number): Moment | undefined {
  const current = new Date(now);
  const matches = moments.filter((m: Moment): boolean => {
    const d = new Date(m.createdAt);
    const months = (current.getFullYear() - d.getFullYear()) * 12 + current.getMonth() - d.getMonth();
    return (months === 1 || months === 12) && current.getDate() === d.getDate() &&
      (m.photoPath !== '' || m.text.trim() !== '');
  });
  return matches.sort((a: Moment, b: Moment): number => {
    if (!!a.photoPath !== !!b.photoPath) {
      return a.photoPath ? -1 : 1;
    }
    return b.text.trim().length - a.text.trim().length;
  })[0];
}

function greeting(card: CareCardData, sources: CareSource[], messages: Message[], prefs: CarePreferences,
  now: number): boolean {
  let last = 0;
  for (const m of messages) {
    if (m.role === 'user' && m.createdAt > last && m.createdAt <= now) {
      last = m.createdAt;
    }
  }
  if (!last || now - last < prefs.idleHours * HOUR) {
    return false;
  }
  card.kind = 'greeting';
  card.id = 'greeting:' + card.partnerId;
  card.title = '问候';
  card.reason = '上次聊天是 ' + careDay(last) + '，已经有 ' + Math.floor((now - last) / HOUR) + ' 小时没聊了。';
  const recent = sources.find((s: CareSource): boolean => s.createdAt >= now - 30 * DAY &&
    !SENSITIVE.test(s.text) && !PRIVATE_QUERY.test(s.text));
  if (recent) {
    const text = recent.text.replace(/\s+/g, ' ');
    card.lead = '你之前记下了「' + text.slice(0, 40) + (text.length > 40 ? '…' : '') + '」。今天过得怎么样？';
    card.reason += '\n' + quoteSource(recent);
  } else {
    card.lead = now - last >= DAY ? '有一阵子没聊了。今天过得怎么样？' : '有一会儿没聊了。今天过得怎么样？';
  }
  return true;
}

export function searchAllowed(state: CareState, card: CareCardData, now: number): boolean {
  const item = state.history.find((h: CareHistory): boolean => h.id === card.id);
  return card.kind === 'interest' && card.day === careDay(now) && card.day === state.day &&
    state.prefs.enabled && state.prefs.mode !== 'off' && !state.quotaBlocked &&
    state.searches < state.prefs.dailyLimit && !!item && !item.disabled && item.shownDay === card.day &&
    careQuery(card.query) !== '';
}

// Called only when no live card is present. Reserve local exposure before rendering, not after dismissal.
export function chooseCare(state: CareState, partnerId: string, moments: Moment[], sources: CareSource[],
  messages: Message[], topics: CareTopic[], searchReady: boolean, now: number): CareCardData | undefined {
  refreshDay(state, now);
  if (!state.prefs.enabled || !partnerId) {
    return undefined;
  }
  const card = new CareCardData();
  card.partnerId = partnerId;
  card.day = state.day;
  if (state.localCount < 2) {
    const due = topics.find((t: CareTopic): boolean => t.kind === 'event' && !t.completed && !t.disabled &&
      now >= t.eventAt && now < shiftDay(t.eventAt, 3) && (midnight(now) !== t.eventAt || new Date(now).getHours() >= 18));
    const moment = !due && !state.anniversaryShown ? anniversary(moments, now) : undefined;
    if (due) {
      card.kind = 'event';
      card.id = due.id;
      card.title = due.title;
      card.reason = reasonFor(due);
      card.lead = followUp(due, now);
      historyFor(state, due.id).completed = true;
    } else if (moment) {
      card.kind = 'anniversary';
      card.id = 'anniversary:' + moment.id;
      card.title = new Date(moment.createdAt).getMonth() === new Date(now).getMonth() ? '去年今天' : '一个月前的今天';
      card.lead = card.title + (moment.photoPath ? '，你留下了这张照片。再看它，是什么感觉？' :
        '，你记下了这段文字。现在读起来是什么感觉？');
      card.moment = moment;
      card.reason = '来自 ' + careDay(moment.createdAt) + ' 的随记' +
        (moment.text.trim() ? '「' + moment.text.trim().slice(0, 35) + '」' : '照片。');
      state.anniversaryShown = true;
    } else if (!state.greeted.includes(partnerId) && greeting(card, sources, messages, state.prefs, now)) {
      state.greeted.push(partnerId);
    }
    if (card.kind) {
      state.localCount++;
      return card;
    }
  }
  if (!searchReady || state.prefs.mode === 'off' || state.quotaBlocked || state.searches >= state.prefs.dailyLimit) {
    return undefined;
  }
  for (const topic of topics) {
    if (topic.kind !== 'interest' || topic.disabled || topic.sources.length < 3 || topic.sources[2].createdAt < now - 14 * DAY) {
      continue;
    }
    const h = historyFor(state, topic.id);
    const query = careQuery(h.query || topic.title);
    if (h.shownDay === state.day || h.until > now || !query) {
      continue;
    }
    card.kind = 'interest';
    card.id = topic.id;
    card.title = topic.title;
    card.reason = reasonFor(topic);
    card.query = query;
    card.firstSearch = !state.notedSearch && state.prefs.mode === 'ask';
    card.lead = '你最近几次记录都提到了' + topic.title +
      (state.prefs.mode === 'ask' ? '。想让我帮你搜搜吗？' : '。我来帮你留意一下。');
    h.shownDay = state.day;
    state.notedSearch = state.notedSearch || card.firstSearch;
    return card;
  }
  return undefined;
}

export function recordSearch(state: CareState, card: CareCardData, outcome: string, now: number): void {
  if (card.day !== careDay(now) || card.kind !== 'interest' || state.day !== card.day ||
    !['success', 'empty', 'digest', 'recovered', 'failure', 'quota'].includes(outcome)) {
    return;
  }
  const h = historyFor(state, card.id);
  if (outcome === 'quota') {
    state.quotaBlocked = true;
    return;
  }
  if (outcome === 'empty' || outcome === 'success' || outcome === 'digest') {
    state.searches++;
  }
  if (outcome === 'failure' || outcome === 'digest') {
    h.until = now + HOUR;
  } else {
    h.until = shiftDay(now, 7);
  }
}

export function rejectInterest(state: CareState, id: string, now: number): void {
  const h = historyFor(state, id);
  h.declines++;
  h.disabled = h.declines >= 2;
  h.until = shiftDay(now, 30);
}
