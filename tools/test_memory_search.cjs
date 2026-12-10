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

const { searchMemory } = loadEtsModule(path.join(etsDirectory, 'memory/MemorySearch.ets'));
const { MemoryService } = loadEtsModule(path.join(etsDirectory, 'memory/MemoryService.ets'));
const { ConversationService } = loadEtsModule(path.join(etsDirectory, 'application/ConversationService.ets'));
const { emptyApiConfig } = loadEtsModule(path.join(etsDirectory, 'models/ProviderConfig.ets'));

function item(id, text, { sourceId = id, createdAt = 1, kind = 'chat' } = {}) {
  return { id, text, sourceId, createdAt, kind };
}

test('查不到词时不给聊天塞入手动记忆', () => {
  const saved = [item('tea', '我喜欢桂花乌龙茶。', { kind: 'explicit' })];
  assert.deepEqual(searchMemory('北欧极光', saved, 5), []);
  assert.deepEqual(searchMemory('你还记得吗？', saved, 5), []);
  assert.deepEqual(searchMemory('', saved, 5), []);
  assert.deepEqual(searchMemory('桂花', saved, 0), []);
});

test('中文短语、人名和英文整词都能匹配', () => {
  const notes = [
    item('garden', '和何之舟去了观鸟岛，回家喝了桂花乌龙。'),
    item('weekend', '周末去市场买了水果。'),
    item('tool', 'Obsidian 中写了新的日记。'),
    item('substring', 'ObsidianFlow 是另一个软件。')
  ];
  assert.equal(searchMemory('还记得何之舟吗？', notes, 5)[0].id, 'garden');
  assert.deepEqual(searchMemory('用过 OBSIDIAN 吗？', notes, 5).map((row) => row.id), ['tool']);
  assert.equal(searchMemory('茶', [item('tea', '桂花乌龙茶')], 5)[0].id, 'tea');
});

test('同源只留一个，相关性相同的手动记忆优先', () => {
  const rows = [
    item('original', '在桂花季喝桂花乌龙。'),
    item('saved', '在桂花季喝桂花乌龙。', { sourceId: 'original', kind: 'explicit' }),
    item('park', '桂花季在旧公园听了一场露天音乐会。'),
    item('irrelevant', '想学习冰球。', { kind: 'explicit' })
  ];
  const result = searchMemory('桂花季', rows, 5).map((row) => row.id);
  assert.equal(result[0], 'saved');
  assert.ok(!result.includes('original'));
  assert.ok(!result.includes('irrelevant'));
  assert.ok(result.includes('park'));
});

test('不同来源的近重复旧记录最多保留一个，仍能选出不同片段', () => {
  const note = '那天和舒然在城南植物园看桂花，沿着池塘走了一圈，坐在青瓦亭下喝了一杯热茶。';
  const rows = [
    item('first', note),
    item('copy', note + '好。'),
    item('other', '桂花盛开时，我把拾到的一小串落花装进奶白色信封，寄给广州的朋友。')
  ];
  const matches = searchMemory('桂花', rows, 5).map((row) => row.id);
  assert.equal(matches.filter((id) => id === 'first' || id === 'copy').length, 1);
  assert.ok(matches.includes('other'));
});

test('长文回传窗口保留命中，重复词不能压过短而相关的记录', () => {
  const long = '那天的车票还放在书桌上。'.repeat(180) + '石蒜花开在路边，照了三张照片。' + '后来忘了吃早饭。'.repeat(150);
  const excerpt = searchMemory('石蒜花', [item('long', long)], 1)[0];
  assert.ok(excerpt.text.length <= 480);
  assert.ok(excerpt.text.includes('石蒜花开在路边'));
  assert.ok(excerpt.text.startsWith('…'));
  const rows = [
    item('short', '石蒜花开在路边。'),
    item('repeated', '石蒜花石蒜花石蒜花。'.repeat(300))
  ];
  assert.equal(searchMemory('石蒜花', rows, 1)[0].id, 'short');
});

test('相同分数按时间破局并遵守条数上限', () => {
  const rows = [
    item('old', '木槿边看到青鸟。', { createdAt: 1 }),
    item('fresh', '木槿边听见风声。', { createdAt: 2 })
  ];
  assert.deepEqual(searchMemory('木槿', rows, 1).map((row) => row.id), ['fresh']);
});

const now = new Date(2026, 11, 10, 12).getTime();
const day = 86400000;

function source({ sessions = [], messages = [], moments = [], memories = [] } = {}) {
  return {
    getSessions: () => sessions,
    getMessagesForPartner: () => messages,
    getMoments: () => moments,
    getMemories: () => memories,
  };
}

function session(id, partnerId) {
  return { id, partnerId, title: '', updatedAt: now };
}

function message(id, sessionId, content, options = {}) {
  return { id, sessionId, content, role: 'user', createdAt: now, ...options };
}

test('记忆服务隔离其他伙伴的聊天，保留同伙伴的相关用户原话', () => {
  const current = message('current', 'current', '雪山索道最近检修了。');
  const store = source({
    sessions: [session('current', 'he'), session('older', 'he'), session('foreign', 'moon')],
    messages: [
      message('other-user', 'older', '上次坐雪山索道时看到彩虹。'),
      message('excluded-role', 'older', '雪山索道排了两小时的队。', { role: 'assistant' }),
      message('excluded-partner', 'foreign', '雪山索道停了整整一天。'),
      current,
    ],
    memories: [item('visible-source', '雪山索道最近检修了。', { sourceId: 'current', kind: 'explicit' })],
  });
  const memory = new MemoryService(store);
  assert.deepEqual(memory.recallMemories('雪山索道', 'he', 'current', [current], 5).map(row => row.id), ['other-user']);
  assert.deepEqual(memory.recallMemories('雪山索道', 'he', 'foreign', [current], 5), []);
});

test('推荐近况保留近期用户表达并过滤引用内容与其他伙伴', () => {
  const store = source({
    sessions: [session('current', 'he'), session('older', 'he'), session('foreign', 'moon')],
    messages: [
      message('old', 'older', '已经过期', { createdAt: now - 31 * day }),
      message('prior', 'older', '上周看了灯展', { createdAt: now - 2 * day }),
      message('foreign', 'foreign', '另一个伙伴的对话'),
      message('own', 'current', '今天买了风铃'),
      message('photo', 'current', '想聊聊这段随记。', { recallMomentId: 'moment' }),
      message('draft', 'current', '更喜欢夜里散步', { sharedMemoryText: '原始随记内容' }),
      message('synthetic', 'current', '想聊聊这段时间的随记。', { sharedMemoryText: '原始随记内容' }),
    ],
    memories: [item('saved', '想留住的习惯', { kind: 'explicit' })],
  });
  const memory = new MemoryService(store);
  assert.deepEqual(memory.getRecallContext('he', 'current', now), {
    currentMessages: ['更喜欢夜里散步', '今天买了风铃'],
    recentMessages: ['上周看了灯展'],
    explicitMemories: ['想留住的习惯'],
  });
});

test('复用推荐去重状态并从数据源生成只含文字的共同回忆', () => {
  const memory = new MemoryService(source({
    moments: [
      { id: 'phone-photo', text: '', photoPath: 'file://private-fixture', createdAt: now },
      { id: 'day-note', text: '公园里的风铃响了。', photoPath: '', createdAt: now - day },
    ],
  }));
  assert.notEqual(memory.recommendRecall('he', 'current').id, memory.recommendRecall('he', 'current').id);
  const chronicle = memory.buildSharedMemory(now);
  assert.match(chronicle, /公园里的风铃响了/);
  assert.match(chronicle, /1 张照片/);
  assert.doesNotMatch(chronicle, /file:\/\//);
});

function conversationFixture() {
  const messages = [];
  const savedFacts = [];
  const requests = [];
  const photos = [];
  const currentPartner = { id: 'he', name: '小禾', prompt: '回答简明。' };
  const recall = { id: 'photo-entry', photoPath: 'file://fixture.jpg', text: '公园里的木槿', createdAt: now };
  const repository = {
    addSession: async (partnerId) => session('current', partnerId),
    addMessage: async (sessionId, role, content, recallMomentId, sharedMemoryText) => {
      const saved = message(`id-${messages.length}`, sessionId, content, { role, recallMomentId, sharedMemoryText });
      messages.push(saved);
      return saved;
    },
    getMessages: (sessionId) => messages.filter(item => item.sessionId === sessionId),
  };
  const memorySource = source({
    sessions: [session('current', 'he'), session('other', 'he')],
    messages: [message('match', 'other', '木槿盛开在老桥旁。')],
    moments: [recall],
  });
  const service = new ConversationService(repository,
    { getMoment: id => id === recall.id ? recall : undefined },
    { saveMemory: async (...args) => { savedFacts.push(args); } }, new MemoryService(memorySource),
    {
      checkImageSupport: () => {},
      chat: async (_config, prompt, onDelta) => { requests.push(prompt); onDelta('我听到了。'); return '我听到了。'; },
      cancelChat: () => {}, testChat: async () => {},
    },
    async path => { photos.push(path); return 'data:image/jpeg;base64,fixture'; });
  const config = { ...emptyApiConfig(), chatKey: 'test-only' };
  const send = (text, recallMomentId = '') => service.saveDraft({
    sessionId: '', partnerId: currentPartner.id, text, recallMomentId, sharedMemory: '',
  });
  const reply = (sent, isCancelled = () => false) => service.reply(sent, config, currentPartner.id, currentPartner,
    () => {}, isCancelled);
  return { service, send, reply, messages, savedFacts, requests, photos };
}

test('对话流程保留来源与记忆召回，回复完成后才存储回复', async () => {
  const fixture = conversationFixture();
  const sent = await fixture.send('记住：我喜欢木槿。');
  assert.equal(sent.role, 'user');
  assert.equal(await fixture.service.rememberRequestedFact(sent.content, sent), true);
  assert.deepEqual(fixture.savedFacts, [['我喜欢木槿。', sent.id, sent.sessionId]]);
  assert.equal((await fixture.reply(sent)).saved, true);
  assert.match(fixture.requests[0][0].content, /以往对话/);
  assert.equal(fixture.messages[1].role, 'assistant');
});

test('主动引用照片时只为当轮附上图片，后续回复仍保留文字引用', async () => {
  const fixture = conversationFixture();
  const withPhoto = await fixture.send('想看看木槿。', 'photo-entry');
  await fixture.reply(withPhoto);
  assert.doesNotMatch(fixture.requests[0][0].content, /以往对话/);
  assert.equal(fixture.requests[0].at(-1).imageDataUrl, 'data:image/jpeg;base64,fixture');
  const next = await fixture.send('真好。');
  await fixture.reply(next);
  assert.deepEqual(fixture.photos, ['file://fixture.jpg']);
  assert.match(fixture.requests[1][1].content, /公园里的木槿/);
  assert.equal(fixture.requests[1].some(item => item.imageDataUrl), false);
});

test('在照片准备阶段取消时保留用户消息，模型网关没有收到请求', async () => {
  const fixture = conversationFixture();
  const sent = await fixture.send('看看照片。', 'photo-entry');
  const result = await fixture.reply(sent, () => true);
  assert.equal(result.canRetry, true);
  assert.equal(fixture.requests.length, 0);
  assert.deepEqual(fixture.messages, [sent]);
});