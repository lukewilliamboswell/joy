// Node harness for hot-reload replay of cancellable keyed effects
// (Effect.with_key / Effect.cancel, opcodes CALL_KEYED = 5 and CANCEL = 6):
// - A CallKeyed HTTP request in flight is taken over on reload and delivered
//   cleanly to the rebuilt app without being sent again.
// - Replaying a superseded CallKeyed drops the replaced callback
//   (drop_call_cb) and hands over only the second request.
// - Replaying Effect.cancel("k") drops the held keyed HTTP or timer callback
//   (drop_call_cb), and cancelling again is a no-op.
// Run from the repo root: JOY_OPT=dev node --test tests/check_hot_cancel.mjs
import { readFileSync } from 'node:fs';
import { mock } from 'node:test';
const { mount } = await import(`../build/${process.env.JOY_OPT}/runtime.js`);
import '../www/hot.js';
import { El, fakeDom } from './fakedom.mjs';
import { expect, hotWasmPath } from './harness.mjs';

const cancelWasm = readFileSync(hotWasmPath('cancel'));

mock.timers.enable({ apis: ['setTimeout', 'setInterval', 'Date'] });
const flush = () => new Promise((resolve) => setImmediate(resolve));
const pass = async (ms) => {
  mock.timers.tick(ms);
  await flush();
};

const drops = new WeakMap();
const instantiate = WebAssembly.instantiate;
WebAssembly.instantiate = async (...args) => {
  const real = await instantiate(...args);
  const calls = [];
  const instance = {
    exports: { ...real.exports, drop_call_cb: (cb) => { calls.push(cb); real.exports.drop_call_cb(cb); } },
  };
  drops.set(instance, calls);
  return instance;
};

const byId = (node, id) => {
  if (node.attrs?.get('id') === id) return node;
  for (const c of node.children ?? []) {
    const hit = byId(c, id);
    if (hit) return hit;
  }
  return null;
};
const textOf = (node) => node.text ?? (node.children ?? []).map(textOf).join('');

const makeResponse = (body) => ({
  status: 200,
  headers: new Headers({ 'content-type': 'text/plain' }),
  arrayBuffer: async () => new TextEncoder().encode(body).buffer,
});

const requests = [];
globalThis.fetch = (url, opts) => {
  let resolve;
  let reject;
  const promise = new Promise((res, rej) => { resolve = res; reject = rej; });
  requests.push({ url, signal: opts.signal, resolve, reject });
  return promise;
};

async function start() {
  requests.length = 0;
  const root = new El('#root');
  const app = await mount({ wasm: cancelWasm, root, flags: '', dom: fakeDom });
  const el = (id) => byId(root, id);
  return {
    app,
    read: (id) => textOf(el(id)),
    click: (id) => el(id).listeners.click(),
    dropped: () => drops.get(app.instance).length,
    deallocMiss: () => app.instance.exports.dealloc_miss(),
  };
}

// --- 1. CallKeyed HTTP request in flight is taken over and delivered cleanly ---
{
  const t = await start();
  t.click('fetch-first');
  expect('keyed in flight: request started once', requests.length, 1);

  const r = await t.app.reload(cancelWasm);
  expect('keyed in flight: not sent again', requests.length, 1);
  expect('keyed in flight: reported as handed over', `${r.handedOver}|${r.ignored.length}|${r.unsent.length}`, '1|0|0');

  requests[0].resolve(makeResponse('fresh1'));
  await flush();
  await flush();
  expect('keyed in flight: answer reaches new app', `${t.read('result')}|${t.read('updates')}`, 'Result: first:fresh1|Updates: 1');
  expect('keyed in flight: no deallocs missed', t.deallocMiss(), 0);

  // Subsequent reload replays the recorded answer and hands nothing over.
  const again = await t.app.reload(cancelWasm);
  expect('keyed in flight: recorded answer replays', `${t.read('result')}|${again.handedOver}|${requests.length}`, 'Result: first:fresh1|0|1');
  expect('keyed in flight: no deallocs missed after replay', t.deallocMiss(), 0);
  t.app.unmount();
}

// --- 2. Replaying a superseded CallKeyed drops the first callback ---
{
  const t = await start();
  t.click('fetch-first');
  t.click('fetch-second');
  expect('superseded: two requests started, first aborted', `${requests.length}|${requests[0].signal.aborted}|${requests[1].signal.aborted}`, '2|true|false');

  const r = await t.app.reload(cancelWasm);
  expect('superseded replay: first callback dropped on new instance', t.dropped(), 1);
  expect('superseded replay: only second request handed over', `${r.handedOver}|${r.ignored.length}|${r.unsent.length}|${requests.length}`, '1|0|0|2');

  requests[1].resolve(makeResponse('fresh2'));
  await flush();
  await flush();
  expect('superseded replay: second answer reaches new app', `${t.read('result')}|${t.read('updates')}`, 'Result: second:fresh2|Updates: 1');
  expect('superseded replay: no extra drops', t.dropped(), 1);
  expect('superseded replay: no deallocs missed', t.deallocMiss(), 0);
  t.app.unmount();
}

// --- 3. Replaying Effect.cancel("k") drops held keyed HTTP callback ---
{
  const t = await start();
  t.click('fetch-first');
  t.click('cancel-fetch');
  t.click('cancel-fetch');
  expect('cancel replay: request aborted', requests[0].signal.aborted, true);

  const r = await t.app.reload(cancelWasm);
  expect('cancel replay: held callback dropped once (second cancel is no-op)', t.dropped(), 1);
  expect('cancel replay: nothing handed over or ignored', `${r.handedOver}|${r.ignored.length}|${r.unsent.length}`, '0|0|0');
  expect('cancel replay: no deallocs missed', t.deallocMiss(), 0);

  requests[0].resolve(makeResponse('ghost'));
  await flush();
  await flush();
  expect('cancel replay: late response ignored', `${t.read('result')}|${t.read('updates')}`, 'Result: idle|Updates: 0');
  t.app.unmount();
}

// --- 4. Replaying Effect.cancel("timer") drops held keyed timer callback ---
{
  const t = await start();
  t.click('start-timer');
  t.click('cancel-timer');

  const r = await t.app.reload(cancelWasm);
  expect('cancel timer replay: held callback dropped once', t.dropped(), 1);
  expect('cancel timer replay: nothing handed over or ignored', `${r.handedOver}|${r.ignored.length}|${r.unsent.length}`, '0|0|0');
  await pass(1000);
  expect('cancel timer replay: timer never fires', `${t.read('timer-fired')}|${t.read('updates')}`, 'Timers: 0|Updates: 0');
  expect('cancel timer replay: no deallocs missed', t.deallocMiss(), 0);
  t.app.unmount();
}

// --- 5. Long (>23 byte) keyed call superseded/cancelled during replay ---
{
  const t = await start();
  t.click('start-long');
  t.click('cancel-long');

  const r = await t.app.reload(cancelWasm);
  expect('long key cancel replay: held callback dropped once', t.dropped(), 1);
  expect('long key cancel replay: nothing handed over', `${r.handedOver}|${r.ignored.length}`, '0|0');
  expect('long key cancel replay: no deallocs missed', t.deallocMiss(), 0);
  t.app.unmount();
}

mock.timers.reset();
