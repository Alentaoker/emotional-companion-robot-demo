const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');

const sdk = process.env.DEVECO_SDK_HOME ??
  (process.env.DEVECO_HOME ? path.join(process.env.DEVECO_HOME, 'sdk') : '');
const ts = sdk ? require(path.join(sdk,
  'default/openharmony/ets/build-tools/ets-loader/node_modules/typescript')) : require('typescript');
const etsDirectory = path.join(__dirname, '../entry/src/main/ets');

function load(relativePath, localFiles) {
  const filePath = path.resolve(etsDirectory, relativePath);
  assert.ok(filePath.startsWith(etsDirectory + path.sep));
  const { outputText, diagnostics } = ts.transpileModule(fs.readFileSync(filePath, 'utf8'), {
    fileName: path.basename(filePath, '.ets') + '.ts',
    reportDiagnostics: true,
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
  });
  assert.deepEqual(diagnostics, []);
  const exports = {};
  new Function('exports', 'require', outputText)(exports, (id) => {
    if (id === './LocalFiles') {
      return localFiles;
    }
    assert.match(id, /^\.\.?\//);
    return load(path.join(path.dirname(relativePath), id + '.ets'), localFiles);
  });
  return exports;
}

const { RollingSummaryService } = load('memory/RollingSummary.ets');

function turns(sessionId, count) {
  const messages = [];
  for (let index = 1; index <= count; index++) {
    const createdAt = new Date(2026, 11, 10, 10, index).getTime();
    messages.push({ id: `${sessionId}-u${index}`, sessionId, role: 'user', createdAt, content: `用户事实${index}` });
    messages.push({ id: `${sessionId}-a${index}`, sessionId, role: 'assistant', createdAt, content: `模型推测${index}` });
  }
  return messages;
}

function storeFixture() {
  const rows = new Map();
  return {
    rows,
    service: new RollingSummaryService({ read: id => rows.get(id), save: record => rows.set(record.sessionId, record) })
  };
}

test('旧对话兼容，无快照时先处理最近窗口之外的有限用户原话，再从游标增量更新', async () => {
  const { rows, service } = storeFixture();
  const messages = turns('current', 35);
  const recent = messages.slice(-18);
  messages[0].content = '用户事实1\n\n【引用随记】未分享给摘要的原随记';
  messages[4].content = '用户事实3' + '长'.repeat(314) + '🌙';
  messages[20].sharedMemoryText = '未分享给摘要的共同回忆';
  messages[22].careQuote = '未分享给摘要的关怀卡片';
  assert.equal(service.previous('current', messages, recent), '');
  await service.schedule('current', messages, recent, async (prompt) => {
    assert.equal(prompt[0].role, 'system');
    assert.match(prompt[0].content, /明确纠正/);
    assert.doesNotMatch(prompt[1].content, /模型推测|未分享给摘要|用户事实27/);
    const input = JSON.parse(prompt[1].content);
    assert.equal(input.previous, '');
    assert.equal(input.messages.length, 24);
    assert.equal(input.messages[0].text, '用户事实1');
    assert.ok(input.messages[2].text.length <= 320);
    assert.doesNotMatch(input.messages[2].text, /[\uD800-\uDBFF]$/);
    return '{"summary":"首批摘要"}';
  });
  assert.equal(rows.get('current').throughMessageId, 'current-u24');
  assert.equal(service.previous('current', messages, recent), '首批摘要');

  const next = [...messages, ...turns('current', 41).slice(messages.length)];
  await service.schedule('current', next, next.slice(-18), async (prompt) => {
    const input = JSON.parse(prompt[1].content);
    assert.equal(input.previous, '首批摘要');
    assert.deepEqual(input.messages.map(row => row.text),
      Array.from({ length: 8 }, (_, index) => `用户事实${index + 25}`));
    return '```json\n{"summary":"包含后续更正的摘要"}\n```';
  });
  assert.equal(rows.get('current').throughMessageId, 'current-u32');
  assert.equal(service.previous('current', next, next.slice(-18)), '包含后续更正的摘要');
});

test('摘要服务失败后保留已有文本和游标，未处理内容可在后续重试', async () => {
  const { rows, service } = storeFixture();
  const initial = turns('current', 15);
  await service.schedule('current', initial, initial.slice(-18), async () => '{"summary":"旧摘要"}');
  const previous = rows.get('current');
  const next = turns('current', 21);
  const failures = [async () => { throw new Error('网络错误'); }, async () => '模型返回了非结构化文本',
    async () => '{"summary":""}', async () => JSON.stringify({ summary: '过'.repeat(1001) })];
  for (const generate of failures) {
    await service.schedule('current', next, next.slice(-18), generate);
    assert.equal(rows.get('current'), previous);
  }
  await service.schedule('current', next, next.slice(-18), async (prompt) => {
    assert.equal(JSON.parse(prompt[1].content).messages[0].text, '用户事实7');
    return '{"summary":"新摘要"}';
  });
  assert.equal(rows.get('current').throughMessageId, 'current-u12');
  assert.equal(service.previous('current', next, next.slice(-18)), '新摘要');
});

test('同一时间只运行一项摘要生成，会话互相隔离，游标移入最近窗口或丢失时回退', async () => {
  const { rows, service } = storeFixture();
  const current = turns('current', 15);
  const other = turns('other', 15);
  let respond;
  const pending = service.schedule('current', current, current.slice(-18), () =>
    new Promise(resolve => { respond = resolve; }));
  let extraCalls = 0;
  await service.schedule('other', other, other.slice(-18), async () => { extraCalls++; return '{}'; });
  assert.equal(extraCalls, 0);
  respond('{"summary":"当前会话"}');
  await pending;
  assert.equal(rows.has('other'), false);
  assert.equal(service.previous('other', current, current.slice(-18)), '');
  assert.equal(service.previous('current', current, current.slice(-20)), '');
  current[10].id = 'changed-anchor';
  assert.equal(service.previous('current', current, current.slice(-18)), '');
  await service.schedule('other', other, other.slice(-18), async () => '{"summary":"其他会话"}');
  assert.equal(service.previous('other', other, other.slice(-18)), '其他会话');
});

test('摘要存储有版本、按会话路径隔离，并能处理损坏的派生文件', () => {
  const files = new Map();
  const { RollingSummaryStore } = load('infrastructure/storage/RollingSummaryStore.ets', {
    atomicWrite: (file, data) => files.set(file, data),
    ensureDirectory: directory => assert.equal(directory, '/files/Library/ConversationSummaries'),
    readText: file => files.get(file) ?? ''
  });
  const store = new RollingSummaryStore('/files/Library');
  assert.equal(store.read('first'), undefined);
  const summary = { version: 1, sessionId: 'first', throughIndex: 1, throughMessageId: 'msg', text: '本机摘要' };
  store.save(summary);
  assert.deepEqual(store.read('first'), summary);
  assert.equal(store.read('other'), undefined);
  assert.throws(() => store.read('../first'), /标识无效/);
  assert.throws(() => store.save({ ...summary, version: 2 }), /格式无效/);
  files.set('/files/Library/ConversationSummaries/first.v1.json', '{');
  assert.equal(store.read('first'), undefined);
});
