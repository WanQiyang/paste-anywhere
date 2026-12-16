const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const path = require('node:path');
const ts = require(path.join(process.argv[2], 'tools/ohpm/node_modules/typescript/lib/typescript.js'));
const root = path.resolve(__dirname, '../..');
const files = new Map();
const modified = new Map();
let mode = 'ok', requests = 0, destroyed = 0;
const fileIo = {
  OpenMode: { CREATE: 1, READ_WRITE: 2, TRUNC: 4 },
  async stat(path) { if (!files.has(path)) throw Error('missing'); return { size: files.get(path).length, mtime: modified.get(path) ?? Date.now() / 1000 }; },
  async listFile(directory) { return [...files.keys()].filter(file => file.startsWith(directory + '/')).map(file => path.basename(file)); },
  async unlink(path) { files.delete(path); },
  async mkdir() {},
  async open(path) { files.set(path, []); return { fd: path }; },
  async write(fd, bytes) {
    if (mode === 'write-failure' && files.get(fd).length > 0) throw Error('disk full');
    const chunk = [...new Uint8Array(bytes)].slice(0, 2); files.get(fd).push(...chunk); return chunk.length;
  },
  async close() {}
};
const http = {
  RequestMethod: { GET: 'GET' },
  createHttp() {
    requests++;
    const events = {};
    return {
      on(name, callback) { events[name] = callback; },
      destroy() { destroyed++; },
      async requestInStream() {
        if (mode === 'hang' || mode === 'cancel') return new Promise(() => {});
        if (mode === 'http') return 404;
        if (mode === 'empty') { events.dataEnd(); return 200; }
        events.dataReceive(Uint8Array.from([1, 2]).buffer);
        if (mode !== 'short') events.dataReceive(Uint8Array.from(mode === 'large' ? [3, 4, 5] : [3, 4]).buffer);
        events.dataEnd();
        return 200;
      }
    };
  }
};
const exportsObject = {};
vm.runInNewContext(ts.transpileModule(fs.readFileSync(path.join(root, 'clients/harmony/entry/src/main/ets/platform/Attachments.ets'), 'utf8'), {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
}).outputText, {
  exports: exportsObject, ArrayBuffer, Uint8Array, Map, Date, Promise, console,
  setTimeout(callback) { if (mode === 'hang') queueMicrotask(callback); return 1; }, clearTimeout() {},
  require(name) {
    if (name === '@kit.CoreFileKit') return { fileIo, fileUri: { getUriFromPath: path => path } };
    if (name === '@kit.NetworkKit') return { http };
    if (name === '@kit.ImageKit') return { image: { createImageSource: () => ({
      getImageInfo: async () => ({ size: { width: 1, height: 1 }, mimeType: 'image/png' }), release: async () => {}
    }) } };
    if (name.endsWith('ClientMetadata')) return { ClientMetadata: { version: () => 'test' } };
    throw Error(name);
  }
});
const { Attachments } = exportsObject;
const settings = { server: 'https://test', connection: { token: 'session-one' } };
const entry = id => ({ id, attachment: { size: 4, width: 1, height: 1, mime: 'image/png' } });
(async () => {
  const progress = [];
  const uri = await Attachments.download(settings, entry('1'), '/cache', (n, total) => progress.push([n, total]));
  assert.deepEqual(files.get(uri), [1, 2, 3, 4]);
  assert.deepEqual(progress, [[2, 4], [4, 4]]);
  assert.equal(await Attachments.download(settings, entry('1'), '/cache'), uri);
  assert.equal(requests, 1);
  files.delete(uri);
  await Attachments.download(settings, entry('1'), '/cache');
  assert.equal(requests, 2);
  await Attachments.download(settings, entry('1'), '/cache', () => {}, true);
  assert.equal(requests, 3);
  await Attachments.download({ ...settings, connection: { token: 'session-two' } }, entry('1'), '/cache');
  assert.equal(requests, 4);
  for (const [index, failure] of ['short', 'large', 'http', 'hang'].entries()) {
    mode = failure;
    await assert.rejects(() => Attachments.download(settings, entry(String(index + 10)), '/cache'));
  }
  assert.equal(destroyed, requests);
  mode = 'ok';
  await Attachments.download(settings, entry('10'), '/cache');
  assert.equal(requests, 9);
  const fileCount = files.size;
  mode = 'write-failure';
  await assert.rejects(() => Attachments.download(settings, entry('99'), '/cache'));
  assert.equal(files.size, fileCount, 'Failed cache writes must remove partial files');
  mode = 'ok';
  const old = await Attachments.download(settings, entry('20'), '/cache');
  modified.set(old, Date.now() / 1000 - 8 * 86400);
  Attachments.retain(old);
  Attachments.retain(old);
  await Attachments.prune('/cache');
  assert(files.has(old));
  Attachments.release(old);
  await Attachments.prune('/cache');
  assert(files.has(old));
  Attachments.release(old);
  await Attachments.prune('/cache');
  assert(!files.has(old));
  const file = { id: '81', kind: 'file', attachment: { name: '测试 %.gif', size: 4, mime: 'application/octet-stream' } };
  const original = await Attachments.download(settings, file, '/cache');
  assert(original.endsWith('/测试 %.gif'));
  assert.deepEqual(files.get(original), [1, 2, 3, 4]);
  mode = 'empty';
  file.id = '82'; file.attachment.size = 0;
  const empty = await Attachments.download(settings, file, '/cache');
  assert.notEqual(original, empty);
  assert.deepEqual(files.get(empty), []);
  file.attachment.name = '../escape';
  await assert.rejects(() => Attachments.download(settings, file, '/cache'));
  mode = 'cancel';
  const control = new exportsObject.DownloadControl();
  const waiting = Attachments.download(settings, entry('83'), '/cache', () => {}, false, control);
  control.cancel();
  await assert.rejects(waiting, /取消/);
  assert.equal(requests, destroyed);
  const data = Uint8Array.from({ length: 65539 }, (_, i) => i % 251);
  fileIo.open = async name => ({ name, fd: 1 });
  fileIo.stat = async () => ({ size: data.length, isFile: () => true });
  fileIo.read = async (fd, buffer, { offset, length }) => {
    const count = Math.min(length, 37001);
    new Uint8Array(buffer).set(data.subarray(offset, offset + count));
    return count;
  };
  for (const name of ['photo.PNG', 'test.JpEg', '动画.gif', 'test.heic', 'README', '项目.txt']) {
    const snapshot = await Attachments.snapshot(name);
    assert.equal(snapshot.name, ['photo.PNG', 'test.JpEg'].includes(name) ? '' : name);
    assert.deepEqual(new Uint8Array(snapshot.bytes), data);
  }
  console.log('PASS: stream integrity/progress, partial writes, cache reuse/session isolation, failure/timeout cleanup, active-file retention/pruning.');
})().catch(error => { console.error(error); process.exitCode = 1; });
