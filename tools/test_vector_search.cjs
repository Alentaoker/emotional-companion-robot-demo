const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');

const sdk = process.env.DEVECO_SDK_HOME ??
  (process.env.DEVECO_HOME ? path.join(process.env.DEVECO_HOME, 'sdk') : '');
const ts = sdk ? require(path.join(sdk,
  'default/openharmony/ets/build-tools/ets-loader/node_modules/typescript')) : require('typescript');
const memoryDirectory = path.join(__dirname, '../entry/src/main/ets/memory');
const loaded = new Map();

function loadModule(name) {
  if (loaded.has(name)) {
    return loaded.get(name);
  }
  const source = fs.readFileSync(path.join(memoryDirectory, name + '.ets'), 'utf8');
  const { outputText, diagnostics } = ts.transpileModule(source, {
    fileName: name + '.ts',
    reportDiagnostics: true,
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
  });
  assert.deepEqual(diagnostics, []);
  const exports = {};
  new Function('exports', 'require', outputText)(exports, (id) => {
    assert.match(id, /^\.\/[A-Za-z]+$/);
    return loadModule(id.slice(2));
  });
  loaded.set(name, exports);
  return exports;
}

const { searchMemory } = loadModule('MemorySearch');
const { MemoryVectorIndex } = loadModule('VectorSearch');

function document(id, text, sourceId = id, kind = 'chat') {
  return { id, sourceId, text, kind, createdAt: 1 };
}

test('本地向量找出词形变化，保留原文和来源', () => {
  const plural = document('journal', 'I bought two notebooks.', 'journal-11', 'journal');
  const other = document('other', 'Sunlight sparkles on the water.');
  assert.deepEqual(searchMemory('notebook', [plural, other], 5), []);
  const signals = { vectorIndex: new MemoryVectorIndex() };
  assert.deepEqual(searchMemory('notebook', [plural, other], 5, signals), [plural]);
  assert.deepEqual(searchMemory('北欧极光', [plural, other], 5, signals), []);
});

test('原文修改后不复用旧向量；旧记录移除后不可继续召回', () => {
  const signals = { vectorIndex: new MemoryVectorIndex() };
  const old = document('journal', 'I bought two notebooks.');
  assert.equal(searchMemory('notebook', [old], 1, signals)[0].id, 'journal');
  const updated = document('journal', 'The tea is warm.');
  assert.deepEqual(searchMemory('notebook', [updated], 5, signals), []);
  assert.deepEqual(searchMemory('notebook', [document('other', 'I enjoy coffee.')], 5, signals), []);
});

test('语义向量可在没有词项重合时召回，且只能返回当前候选范围', () => {
  const original = document('event', '连续几个晚上一闭眼就想着项目进度，根本睡不着。');
  const unrelated = document('unrelated', '我去市场买桂花。');
  const signals = { semantic: { query: [1, 0], documents: new Map([
    ['event', [0.8, 0.2]], ['unrelated', [0, 1]], ['other-partner', [1, 0]]
  ]) } };
  const query = '担忧和失眠';
  assert.deepEqual(searchMemory(query, [original, unrelated], 3), []);
  assert.deepEqual(searchMemory(query, [original, unrelated], 3, signals), [original]);
});

test('不兼容、无效和反向向量回退到 BM25，图谱无需单独塞入结果', () => {
  const note = document('note', '长江边看到江豚。');
  const rows = [note, document('other', '看电影。'), document('broken', '买了一只玻璃球。')];
  const signals = { relatedIds: new Set(['other']), semantic: { query: [1, 0], documents: new Map([
    ['note', [1]], ['other', [NaN, 1]], ['broken', [-1, 0]]
  ]) } };
  assert.deepEqual(searchMemory('江豚', rows, 3, signals), [note]);
  assert.deepEqual(searchMemory('北欧极光', rows, 3, signals), []);
});

test('混合排序沿用按原文锚点摘录、同源去重和结果上限', () => {
  const long = '上午我把车票放在桌上。'.repeat(100) + '石蒜花开在路边。' + '后来忘了吃早饭。'.repeat(100);
  const rows = [document('original', long), document('saved', long, 'original', 'explicit'),
    document('another', '石蒜花已种在院子里。')];
  const signals = { vectorIndex: new MemoryVectorIndex(), semantic: { query: [1, 0], documents: new Map([
    ['original', [1, 0]], ['saved', [1, 0]], ['another', [1, 0]]
  ]) } };
  const result = searchMemory('石蒜花', rows, 2, signals);
  assert.equal(result.length, 2);
  assert.equal(new Set(result.map((entry) => entry.sourceId)).size, 2);
  assert.ok(result.some((entry) => entry.sourceId === 'original' && entry.text.includes('石蒜花开在路边。')));
  assert.ok(result.every((entry) => entry.text.length <= 480));
});
