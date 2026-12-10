const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');

const sdk = process.env.DEVECO_SDK_HOME ??
  (process.env.DEVECO_HOME ? path.join(process.env.DEVECO_HOME, 'sdk') : '');
const ts = sdk ? require(path.join(sdk,
  'default/openharmony/ets/build-tools/ets-loader/node_modules/typescript')) : require('typescript');
const graphSource = fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/memory/RelationshipGraph.ets'), 'utf8');
const { outputText, diagnostics } = ts.transpileModule(graphSource, {
  fileName: 'RelationshipGraph.ts',
  reportDiagnostics: true,
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
});
assert.deepEqual(diagnostics, []);
const graph = {};
new Function('exports', outputText)(graph);

function row(id, text, createdAt, kind = 'journal', sourceId = id) {
  return { id, sourceId, text, createdAt, kind };
}

test('从明确的姓名与关系原句建边，保留来源', () => {
  const rows = [row('friend', '今天加班。我朋友叫阿宁。', 3),
    row('work', '阿宁在松石工作室工作。', 4, 'chat'),
    row('mutual', '阿宁和小雨是同事。', 5, 'explicit', 'source-17')];
  assert.deepEqual(graph.buildRelationshipGraph(rows).map((edge) => [edge.relation, edge.to, edge.evidence.sourceId]), [
    ['colleague', '小雨', 'source-17'], ['works-at', '松石工作室', 'work'], ['friend', '阿宁', 'friend']
  ]);
  assert.deepEqual(graph.recallRelationships('我朋友在哪里工作？', rows).map((entry) => [entry.id, entry.text]), [
    ['friend', '我朋友叫阿宁'], ['work', '阿宁在松石工作室工作']
  ]);
  assert.deepEqual(graph.recallRelationships('咖啡豆要怎么保存？', rows), []);
});

test('双向人际关系可做一跳和有限的两跳检索，同源合并', () => {
  const rows = [row('diary', '阿宁和小雨是同事。阿宁目前住在杭州。', 4)];
  const hits = graph.recallRelationships('小雨的同事住哪里？', rows, 2);
  assert.deepEqual(hits.map((entry) => [entry.id, entry.text]), [['diary', '阿宁和小雨是同事；阿宁目前住在杭州']]);
  assert.deepEqual(graph.recallRelationships('小雨的同事？', rows).map((entry) => entry.text), ['阿宁和小雨是同事']);
});

test('明确更正、搬家和关系撤销覆盖旧有关联', () => {
  const rows = [row('old-city', '阿宁住在杭州。', 1), row('new-city', '阿宁搬到深圳。', 2),
    row('old-self', '我妈妈名叫王芬。', 3), row('new-self', '我妈妈叫陈芳。', 4),
    row('old-mutual', '阿宁和小雨是朋友。', 5), row('new-mutual', '小雨和阿宁不再是朋友。', 6)];
  assert.deepEqual(graph.recallRelationships('阿宁现在住哪里？', rows).map((entry) => entry.id), ['new-city']);
  assert.deepEqual(graph.recallRelationships('我妈妈叫什么？', rows).map((entry) => entry.id), ['new-self']);
  assert.ok(!graph.buildRelationshipGraph(rows).some((edge) => edge.relation === 'friend'));
  const updated = [...rows, row('left-city', '阿宁不再住在深圳。', 8)];
  assert.deepEqual(graph.recallRelationships('阿宁现在住哪里？', updated).map((entry) => entry.id), []);
  assert.deepEqual(graph.recallRelationships('我妈妈叫什么？', [...rows, row('correction', '更正一下，我妈妈不叫陈芳，叫赵燕。', 9)])
    .map((entry) => entry.id), ['correction']);
});

test('不会将问句、假设、传闻、未指名和非单位地点当作边', () => {
  const rows = [row('hypothesis', '假设我姐姐叫阿宁。', 1), row('plan', '阿宁计划住在深圳。', 2),
    row('question', '阿宁住在杭州？', 3), row('reported', '听说阿宁和小雨是同事。', 4),
    row('pronoun', '她住在杭州。', 4), row('work-state', '阿宁在晚上认真工作。', 5),
    row('target', '我朋友叫某人。', 6)];
  assert.deepEqual(graph.buildRelationshipGraph(rows), []);
});

test('支持明确英文关系和整词锚点，召回量有上限', () => {
  const rows = [row('sister', 'Ava is my sister. Ava lives in Taipei.', 1),
    row('work', 'Ava works at Blue Oak.', 2), row('other', 'Maya and Bob are coworkers.', 3)];
  assert.deepEqual(graph.recallRelationships('Where does my sister live?', rows).map((entry) => [entry.id, entry.text]),
    [['sister', 'Ava is my sister；Ava lives in Taipei']]);
  assert.deepEqual(graph.recallRelationships('Tell me about Laval.', rows), []);
  assert.deepEqual(graph.recallRelationships('Where does Ava work?', rows, 1).map((entry) => entry.id), ['work']);
  assert.deepEqual(graph.recallRelationships('Ava', rows, Infinity), []);
});
