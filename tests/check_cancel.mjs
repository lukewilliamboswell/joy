// Node harness for generic cancellable effects (Effect.with_key / Effect.cancel):
// - Superseding an in-flight keyed HTTP request aborts the first AbortSignal,
//   delivers only the second response, and keeps dealloc_miss() == 0.
// - Effect.cancel("k") aborts an in-flight keyed request and never invokes
//   update even if the mocked fetch resolves late.
// - Cancelling a keyed Time.after timer prevents delivery and clears the timeout.
// - Long (>23 byte) keys exercise heap-allocated Str cleanup without leaks.
// - Unmounting with an active keyed call aborts it cleanly without crashing.
// Run from the repo root: node --test tests/check_cancel.mjs
import { readFileSync } from 'node:fs';
import { El, fakeDom, find, htmlBare } from './fakedom.mjs';
import { appRuntime, expect, wasmPath } from './harness.mjs';

const { mount } = await appRuntime('cancel');
const bytes = readFileSync(wasmPath('cancel'));
const tick = () => new Promise((r) => setTimeout(r, 0));

const makeResponse = (body) => ({
  status: 200,
  headers: new Headers({ 'content-type': 'text/plain' }),
  arrayBuffer: async () => new TextEncoder().encode(body).buffer,
});

// --- 1. Superseding an in-flight keyed HTTP request ---
const calls = [];
globalThis.fetch = (url, opts) => {
  let resolve;
  let reject;
  const promise = new Promise((res, rej) => { resolve = res; reject = rej; });
  calls.push({ url, signal: opts.signal, resolve, reject });
  return promise;
};

const root = new El('#root');
const app = await mount({ wasm: bytes, root, flags: '', dom: fakeDom });

expect('initial result', htmlBare(root).includes('Result: idle'), true);

find(root, 'Fetch 1').listeners.click();
expect('first request started', calls.length, 1);
expect('first signal not aborted yet', calls[0].signal.aborted, false);

// Supersede with second request using the same key "req".
find(root, 'Fetch 2').listeners.click();
expect('second request started', calls.length, 2);
expect('first signal aborted when superseded', calls[0].signal.aborted, true);
expect('second signal still active', calls[1].signal.aborted, false);

// Late resolution of superseded request must be ignored.
calls[0].resolve(makeResponse('stale'));
await tick(); await tick();
expect('stale response ignored', htmlBare(root).includes('Result: idle'), true);
expect('update count still 0', htmlBare(root).includes('Updates: 0'), true);

// Second request succeeds and is delivered.
calls[1].resolve(makeResponse('fresh'));
await tick(); await tick();
expect('second response delivered', htmlBare(root).includes('Result: second:fresh'), true);
expect('update count is 1', htmlBare(root).includes('Updates: 1'), true);
expect('no deallocs missed after supersede', app.instance.exports.dealloc_miss(), 0);

// --- 2. Explicit Effect.cancel("req") aborts and ignores late resolution ---
find(root, 'Fetch 1').listeners.click();
const req3 = calls[2];
expect('third request active', req3.signal.aborted, false);

find(root, 'Cancel Fetch').listeners.click();
expect('third signal aborted by Effect.cancel', req3.signal.aborted, true);

// Even if fetch ignores abort and resolves late, update must not run.
req3.resolve(makeResponse('ghost'));
await tick(); await tick();
expect('cancelled fetch did not overwrite result', htmlBare(root).includes('Result: second:fresh'), true);
expect('cancelled fetch did not increment updates', htmlBare(root).includes('Updates: 1'), true);

// Cancel when nothing is active is a no-op.
find(root, 'Cancel Fetch').listeners.click();
expect('no deallocs missed after cancel', app.instance.exports.dealloc_miss(), 0);

// --- 3. Long (>23 byte) key exercises heap-allocated Str path ---
find(root, 'Start Long').listeners.click();
const longReq = calls[3];
expect('long key request url', longReq.url, '/long');
expect('long key request active', longReq.signal.aborted, false);
find(root, 'Cancel Long').listeners.click();
expect('long key request aborted', longReq.signal.aborted, true);
longReq.resolve(makeResponse('late-long'));
await tick(); await tick();
expect('long key cancelled response ignored', htmlBare(root).includes('Updates: 1'), true);
expect('no deallocs missed after long key', app.instance.exports.dealloc_miss(), 0);

// --- 4. Cancelling a keyed Time.after timer clears timeout and prevents delivery ---
const timers = [];
const clearedTimers = [];
const realSetTimeout = globalThis.setTimeout;
const realClearTimeout = globalThis.clearTimeout;
let nextTimerId = 1000;
globalThis.setTimeout = (fn, ms, ...args) => {
  if (ms === 500) {
    const id = nextTimerId++;
    timers.push({ id, fn, ms, cleared: false });
    return id;
  }
  return realSetTimeout(fn, ms, ...args);
};
globalThis.clearTimeout = (id) => {
  const found = timers.find((t) => t.id === id);
  if (found) {
    found.cleared = true;
    clearedTimers.push(id);
    return;
  }
  realClearTimeout(id);
};

try {
  find(root, 'Start Timer').listeners.click();
  expect('one 500ms timer scheduled', timers.length, 1);
  expect('timer not yet cleared', timers[0].cleared, false);

  find(root, 'Cancel Timer').listeners.click();
  expect('timer was cleared by Effect.cancel', timers[0].cleared, true);
  expect('cleared timer id matches', clearedTimers[0], timers[0].id);

  // Even if callback were somehow invoked late, update must not fire.
  timers[0].fn();
  await tick(); await tick();
  expect('cancelled timer did not fire update', htmlBare(root).includes('Timers: 0'), true);
  expect('update count unchanged after cancelled timer', htmlBare(root).includes('Updates: 1'), true);
  expect('no deallocs missed after timer cancel', app.instance.exports.dealloc_miss(), 0);

  // --- 5. Unmount aborts active keyed requests cleanly ---
  find(root, 'Fetch 1').listeners.click();
  const reqUnmount = calls[4];
  expect('request before unmount active', reqUnmount.signal.aborted, false);
  app.unmount();
  expect('request aborted on unmount', reqUnmount.signal.aborted, true);
  reqUnmount.resolve(makeResponse('after-unmount'));
  await tick(); await tick();
  expect('no deallocs missed after unmount', app.instance.exports.dealloc_miss(), 0);
} finally {
  globalThis.setTimeout = realSetTimeout;
  globalThis.clearTimeout = realClearTimeout;
}
