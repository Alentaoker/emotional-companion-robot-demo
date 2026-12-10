const assert = require('node:assert/strict');
const { randomUUID } = require('node:crypto');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const test = require('node:test');

const sdk = process.env.DEVECO_SDK_HOME ??
  (process.env.DEVECO_HOME ? path.join(process.env.DEVECO_HOME, 'sdk') : '');
const ts = sdk ? require(path.join(sdk,
  'default/openharmony/ets/build-tools/ets-loader/node_modules/typescript')) : require('typescript');
const source = path.join(__dirname, '../entry/src/main/ets/infrastructure/storage/ConversationStore.ets');
const { outputText, diagnostics } = ts.transpileModule(fs.readFileSync(source, 'utf8'), {
  fileName: 'ConversationStore.ts', reportDiagnostics: true,
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
});
assert.deepEqual(diagnostics, []);
const storeModule = {};
new Function('exports', 'require', outputText)(storeModule, id => {
  if (id === '@kit.ArkTS') return { util: { generateRandomUUID: randomUUID } };
  assert.equal(id, './LocalFiles');
  return {
    ensureDirectory: dir => fs.mkdirSync(dir, { recursive: true }),
    readText: file => fs.existsSync(file) ? fs.readFileSync(file, 'utf8') : '',
    atomicWrite: (file, text) => fs.writeFileSync(file, text)
  };
});

function fixture(t) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'suiban-pets-'));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  return {
    file: path.join(root, 'conversation.v1.json'),
    open() {
      const store = new storeModule.ConversationStore(root);
      store.init();
      return store;
    }
  };
}

test('旧版伙伴和越界头像使用默认形象，换头像保留聊天和伙伴设定', async t => {
  const db = fixture(t);
  const original = {
    schemaVersion: 1,
    partners: [
      { id: 'he', name: '小禾', prompt: '温柔' },
      { id: 'lan', name: '阿岚', prompt: '直率' },
      { id: 'invalid', name: '小雨', prompt: '幽默', petId: 7 }
    ],
    sessions: [{ id: 's', partnerId: 'he', title: '今天', updatedAt: 1 }],
    messages: [{ id: 'm', sessionId: 's', role: 'user', content: '你好', createdAt: 1 }]
  };
  fs.writeFileSync(db.file, JSON.stringify(original));
  const store = db.open();
  assert.deepEqual(store.getPartners().map(p => p.petId), [0, 1, 1]);
  assert.deepEqual(JSON.parse(fs.readFileSync(db.file, 'utf8')), original);
  await store.savePartner('he', '小禾', '温柔', 5);
  const restored = db.open();
  assert.deepEqual(restored.getPartners()[0], { ...original.partners[0], petId: 5 });
  assert.deepEqual(restored.getSessions('he'), original.sessions);
  assert.deepEqual(restored.getMessages('s'), original.messages);
});

test('六种形象独立持久化，旧编辑入口保留头像，无效值不写入', async t => {
  const db = fixture(t);
  const store = db.open();
  assert.equal(store.getPartners()[0].petId, 0);
  for (let i = 0; i < 6; i++) {
    const partner = await store.savePartner('', '伙伴' + i, '活泼', i);
    await store.savePartner(partner.id, partner.name, '沉稳');
  }
  for (const value of [-1, 6, 1.5, NaN, '2']) {
    await assert.rejects(store.savePartner('he', '小禾', '温柔', value), /头像/);
  }
  assert.deepEqual(db.open().getPartners().map(p => p.petId), [0, 0, 1, 2, 3, 4, 5]);
});
