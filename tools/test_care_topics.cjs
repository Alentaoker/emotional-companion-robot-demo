const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');

const sdk = process.env.DEVECO_SDK_HOME ??
  (process.env.DEVECO_HOME ? path.join(process.env.DEVECO_HOME, 'sdk') : '');
const ts = sdk ? require(path.join(sdk,
  'default/openharmony/ets/build-tools/ets-loader/node_modules/typescript')) : require('typescript');
const etsDirectory = path.join(__dirname, '../entry/src/main/ets');
const modules = new Map();

function loadEtsModule(filePath) {
  if (modules.has(filePath)) {
    return modules.get(filePath);
  }
  const { outputText, diagnostics } = ts.transpileModule(fs.readFileSync(filePath, 'utf8'), {
    fileName: path.basename(filePath, '.ets') + '.ts',
    reportDiagnostics: true,
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
  });
  assert.deepEqual(diagnostics, []);
  const exports = {};
  const loadDependency = (id) => {
    assert.match(id, /^\.\.?\//, 'logic under test must not load a platform SDK or network client');
    const dependency = path.resolve(path.dirname(filePath), id + '.ets');
    assert.ok(dependency.startsWith(etsDirectory + path.sep));
    return loadEtsModule(dependency);
  };
  new Function('exports', 'require', outputText)(exports, loadDependency);
  modules.set(filePath, exports);
  return exports;
}

const { CareState } = loadEtsModule(path.join(etsDirectory, 'models/CareModels.ets'));
const {
  careDay, careQuery, careSources, chooseCare, eventDate, historyFor, recognizeTopics, recordSearch,
  refreshDay, rejectInterest, searchAllowed, validPreferences
} = loadEtsModule(path.join(etsDirectory, 'memory/CareTopics.ets'));

const at = (day, hour = 19) => new Date(2026, 11, day, hour).getTime();
const note = (id, text, createdAt = at(8), photoPath = '') => ({ id, text, createdAt, photoPath });
const message = (content, createdAt, role = 'user') => ({ content, createdAt, role });
const camping = [note('a', '想去露营'), note('b', '露营装备'), note('c', '问过朋友怎么露营')];

function evaluate(state, moments, { memories = [], messages = [], now = at(11), ready = true, partner = 'he' } = {}) {
  const sources = careSources(moments, memories, now);
  const topics = recognizeTopics(sources, messages, state, now);
  return chooseCare(state, partner, moments, sources, messages, topics, ready, now);
}

function ask() {
  const state = new CareState();
  state.prefs.mode = 'ask';
  return state;
}

test('日历日期按设备本地时区计算，周日、年末与非法日期', () => {
  assert.equal(eventDate('周五', at(8)), at(11, 0));
  assert.equal(eventDate('下周三', at(8)), at(16, 0));
  assert.equal(eventDate('星期天', at(8)), at(13, 0));
  assert.equal(eventDate('下星期一', at(13)), at(14, 0));
  assert.equal(eventDate('明天', at(31)), at(32, 0));
  assert.equal(eventDate('1月1日', at(31)), at(32, 0));
  assert.equal(eventDate('2月30日', at(8)), 0);
  assert.equal(eventDate('2025年12月10日', at(8)), 0);
  assert.equal(careDay(at(31, 23)), '2026-12-31');
});

test('从事件当晚至后两日只跟进一次，过时或取消不问', () => {
  const n = [note('a', '周五要去面试，有点紧张。')];
  const state = new CareState();
  assert.equal(evaluate(state, n, { now: at(11, 17) }), undefined);
  const card = evaluate(state, n, { now: at(11, 18) });
  assert.equal(card.kind, 'event');
  assert.match(card.lead, /今天面试.*紧张/);
  assert.match(card.reason, /2026-12-08.*面试/);
  assert.equal(evaluate(JSON.parse(JSON.stringify(state)), n, { now: at(12) }), undefined);
  assert.match(evaluate(new CareState(), n, { now: at(12) }).lead, /^昨天/);
  assert.match(evaluate(new CareState(), n, { now: at(13) }).lead, /^前天/);
  assert.equal(evaluate(new CareState(), n, { now: at(14) }), undefined);
  assert.equal(evaluate(new CareState(), [note('b', '周五面试取消了')]), undefined);
});

test('只认事件日后本人的消息；手动记忆优先，医疗只做温和本机关怀', () => {
  const event = [note('a', '周五面试')];
  assert.equal(evaluate(new CareState(), event, { messages: [message('面试结束了', at(11, 11))] }), undefined);
  assert.equal(evaluate(new CareState(), event, { messages: [message('面试怎么样', at(11), 'assistant')] }).kind, 'event');
  const memories = [note('b', '记住：周五妈妈生日')];
  assert.match(evaluate(new CareState(), event, { memories }).lead, /生日/);
  const card = evaluate(ask(), [note('a', '周五去医院复查')]);
  assert.equal(card.kind, 'event');
  assert.doesNotMatch(card.lead, /复查|医院|建议/);
  assert.equal(card.query, '');
});

test('周年跨年按月日匹配，照片优先，缺图保留文字，不自动补到短月最后一天', () => {
  const notes = [
    note('b', '一段较长的文字', new Date(2025, 11, 11).getTime()),
    note('a', '窗边', new Date(2026, 10, 11).getTime(), 'file://photo')
  ];
  const ledger = new CareState();
  assert.equal(evaluate(ledger, notes).moment.id, 'a');
  assert.equal(evaluate(ledger, notes), undefined);
  notes[1].photoPath = '';
  assert.equal(evaluate(new CareState(), notes).moment.id, 'b');
  assert.equal(evaluate(new CareState(), [note('c', '一月末', new Date(2026, 0, 31).getTime())],
    { now: new Date(2026, 1, 28).getTime() }), undefined);
  assert.equal(evaluate(new CareState(), [note('d', '十二月', at(11))], { now: at(42) }).kind, 'anniversary');
});

test('无数据保持隐形，问候计算最后一次用户开口，按伙伴且受总预算限制', () => {
  const ledger = new CareState();
  assert.equal(evaluate(ledger, []), undefined);
  assert.equal(evaluate(ledger, [], { messages: [message('你好', at(10, 20))] }), undefined);
  const messages = [message('你好', at(10, 18)), message('你好', at(11), 'assistant')];
  assert.equal(evaluate(ledger, [], { messages }).kind, 'greeting');
  assert.equal(evaluate(ledger, [], { messages }), undefined);
  assert.equal(evaluate(ledger, [], { messages, partner: 'two' }).kind, 'greeting');
  assert.equal(evaluate(ledger, [], { messages, partner: 'three' }), undefined);
  assert.equal(evaluate(ledger, [], { messages, now: at(12) }).kind, 'greeting');
});

test('事件 > 周年 > 问候 > 兴趣，合计最多两张本机卡', () => {
  const state = ask();
  const n = [...camping, note('d', '周五考试'), note('e', '去年', new Date(2025, 11, 11).getTime())];
  const messages = [message('你好', at(8))];
  assert.equal(evaluate(state, n, { messages }).kind, 'event');
  assert.equal(evaluate(state, n, { messages }).kind, 'anniversary');
  assert.equal(evaluate(state, n, { messages }).kind, 'interest');
  assert.equal(evaluate(ask(), camping, { messages }).kind, 'greeting');
  assert.equal(evaluate(state, n, { messages }), undefined);
});

test('跨三条不同来源，14 天内计数，不把私人记录或敏感话题派生成查询词', () => {
  const twice = [note('a', '露营露营露营'), note('b', '露营')];
  assert.equal(evaluate(ask(), twice), undefined);
  assert.equal(evaluate(ask(), twice, { memories: [{ ...note('c', '露营'), sourceId: 'a' }] }), undefined);
  assert.equal(evaluate(ask(), [...twice, note('c', '露营', at(-4))]), undefined);
  assert.equal(evaluate(ask(), [...twice, note('c', '抑郁时想露营')]), undefined);
  assert.equal(evaluate(ask(), ['a', 'b', 'c'].map(id => note(id, '张小某家在平安路'))), undefined);
  const c = evaluate(ask(), twice, { memories: [{ ...note('c', '和张三在老家露营'), sourceId: 'm' }] });
  assert.equal(c.query, '露营');
  assert.match(c.reason, /记忆/);
  assert.equal(c.firstSearch, true);
  assert.equal(evaluate(new CareState(), camping), undefined);
  assert.equal(evaluate(ask(), camping, { ready: false }), undefined);
});

test('查询词只接受可见、非敏感、至多 60 字的文本', () => {
  assert.equal(careQuery('  露营   防潮垫 '), '露营 防潮垫');
  assert.equal(careQuery('甲'.repeat(60)).length, 60);
  for (const invalid of ['甲'.repeat(61), '  ', '自 杀', '复诊', '药物', '138 1234 5678', '露营\u200b', 'user@example.com']) {
    assert.equal(careQuery(invalid), '');
  }
});

test('仅保留冷却与计数，取消/断网/额度不扣费，空结果和摘要失败计入搜索，重整不重复计费', () => {
  const state = ask();
  const card = evaluate(state, camping);
  assert.equal(state.searches, 0);
  assert.equal(evaluate(JSON.parse(JSON.stringify(state)), camping), undefined);
  assert.equal(searchAllowed(state, card, at(11)), true);
  recordSearch(state, card, 'failure', at(11));
  assert.equal(state.history[0].until, at(11, 20));
  assert.equal(state.searches, 0);
  recordSearch(state, card, 'empty', at(11));
  assert.equal(state.history[0].until, at(18));
  assert.equal(searchAllowed(state, card, at(11)), true);
  recordSearch(state, card, 'digest', at(11));
  recordSearch(state, card, 'recovered', at(11));
  assert.equal(state.searches, 2);
  assert.equal(searchAllowed(state, card, at(11)), false);
  assert.doesNotMatch(JSON.stringify(state), /想去露营|问过朋友|最近几次/);
  assert.equal(evaluate(state, camping, { now: at(17) }), undefined);
  assert.equal(evaluate(state, camping, { now: at(18) }).firstSearch, false);
  assert.equal(state.searches, 0);
  const other = ask();
  recordSearch(other, evaluate(other, camping), 'quota', at(11));
  assert.equal(other.searches, 0);
  assert.equal(other.quotaBlocked, true);
  refreshDay(other, at(12));
  assert.equal(other.quotaBlocked, false);
});

test('30 天拒绝与两次停用可跨重启，设置值校验', () => {
  const state = ask();
  const card = evaluate(state, camping);
  rejectInterest(state, card.id, at(11));
  assert.equal(historyFor(state, card.id).until, at(41));
  const restored = JSON.parse(JSON.stringify(state));
  refreshDay(restored, at(42));
  rejectInterest(restored, card.id, at(42));
  assert.equal(historyFor(restored, card.id).disabled, true);
  assert.equal(validPreferences(state.prefs), true);
  assert.equal(validPreferences({ ...state.prefs, mode: 'open' }), false);
  assert.equal(validPreferences({ ...state.prefs, dailyLimit: 6 }), false);
  assert.equal(validPreferences({ ...state.prefs, idleHours: 1 }), false);
});

const protocol = loadEtsModule(path.join(etsDirectory, 'infrastructure/providers/SearchProtocol.ets'));
const { emptyApiConfig } = loadEtsModule(path.join(etsDirectory, 'models/ProviderConfig.ets'));

test('默认搜索只包含可见查询词，公开站点地址固定', () => {
  const config = emptyApiConfig();
  config.searchBaseUrl = 'https://invalid.example/';
  const request = protocol.searchRequest(config, '露营 防潮垫');
  const url = new URL(request.url);
  assert.equal(url.origin, 'https://www.so.com');
  assert.equal(url.searchParams.get('q'), '露营 防潮垫');
  assert.deepEqual([...url.searchParams.keys()], ['q']);
  assert.equal(request.body, '');
  assert.throws(() => protocol.searchRequest(config, '医院 诊断'));
  assert.throws(() => protocol.searchRequest(config, '露营 13812345678'));
});

test('百度搜索使用原词，限制搜索数量，超长查询拒绝发送', () => {
  const config = { ...emptyApiConfig(), searchProvider: 'baidu', searchBaseUrl: undefined, searchKey: 'not-sent' };
  const request = protocol.searchRequest(config, '新手露营');
  assert.equal(request.url, 'https://qianfan.baidubce.com/v2/ai_search/web_search');
  const body = JSON.parse(request.body);
  assert.deepEqual(body.messages, [{role: 'user', content: '新手露营'}]);
  assert.deepEqual(body.resource_type_filter, [{type: 'web', top_k: 5}]);
  assert.ok(!request.body.includes(config.searchKey));
  assert.throws(() => protocol.searchRequest(config, '花'.repeat(37)), { name: 'Search.length' });
});

if (process.env.SUIBAN_LIVE_SEARCH === '1') {
  test('直连 360 搜索，读取全网原始链接和摘要', async () => {
    const request = protocol.searchRequest(emptyApiConfig(), '露营');
    const response = await fetch(request.url, {
      headers: { 'User-Agent': 'SuiBan/0.2 (https://github.com/Alentaoker/emotional-companion-robot-demo)',
        'Accept': 'text/html', 'Cache-Control': 'no-store' },
      redirect: 'error', signal: AbortSignal.timeout(18000)
    });
    const rows = protocol.parseSearchResponse('so', response.status, await response.text());
    assert.ok(rows.length > 0 && rows.length <= 5);
    assert.ok(rows.every(r => r.title && r.snippet && !/<[^>]*>/.test(r.snippet) &&
      !r.url.includes('www.so.com/link?') && /^https?:\/\//.test(r.url)));
    assert.ok(rows.some(r => (r.title + r.snippet).includes('露营')));
  });

  test('直连央视网，验证真实搜索结果与原文地址', async () => {
    const request = protocol.searchRequest({ ...emptyApiConfig(), searchProvider: 'cctv' }, '露营');
    const response = await fetch(request.url, {
      headers: { 'User-Agent': 'SuiBan/0.2 (https://github.com/Alentaoker/emotional-companion-robot-demo)' },
      redirect: 'error', signal: AbortSignal.timeout(18000)
    });
    const rows = protocol.parseSearchResponse('cctv', response.status, await response.text());
    assert.ok(rows.length > 0 && rows.length <= 5);
    assert.ok(rows.every(r => r.title && r.snippet && !/<[^>]*>/.test(r.snippet) &&
      /^https:\/\/[\w.-]+\.cctv\.com\//.test(r.url)));
    assert.ok(rows.some(r => (r.title + r.snippet).includes('露营')));
    const article = await fetch(rows[0].url, { redirect: 'error', signal: AbortSignal.timeout(15000) });
    assert.equal(article.status, 200);
    assert.match(await article.text(), /<title[\s>]/i);
  });
}
