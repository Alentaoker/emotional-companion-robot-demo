const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');

const ts = process.env.DEVECO_HOME ? require(path.join(process.env.DEVECO_HOME,
  'sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript')) : require('typescript');
const filePath = path.join(__dirname, '../entry/src/main/ets/services/MemorySearch.ets');
const { outputText, diagnostics } = ts.transpileModule(fs.readFileSync(filePath, 'utf8'), {
  fileName: 'MemorySearch.ts',
  reportDiagnostics: true,
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
});
assert.deepEqual(diagnostics, []);
const service = {};
new Function('exports', outputText)(service);
const { searchMemory } = service;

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
