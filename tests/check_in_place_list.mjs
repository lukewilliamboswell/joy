import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import { createFakeDocument, byRole, byTestId, textOf } from './fakedom.mjs';

const opt = process.env.JOY_OPT ?? 'speed';
const runtime = await import(`../build/${opt}/in_place_list.runtime.js`);
const wasm = fs.readFileSync(new URL(`../build/${opt}/in_place_list.wasm`, import.meta.url));

const page = createFakeDocument({ url: '/' });
const app = await runtime.mount({ wasm, root: page.root, dom: page.dom, flags: '' });

const stats = () => ({
  allocs: Number(app.instance.exports.alloc_stat(0)),
  bytes: Number(app.instance.exports.alloc_stat(3)),
  live: Number(app.instance.exports.alloc_stat(4)),
  forces: Number(app.instance.exports.lazy_forces()),
  entries: Number(app.instance.exports.lazy_entries()),
  deallocMiss: Number(app.instance.exports.dealloc_miss()),
});

function click(name) {
  byRole(page.root, 'button', name).listeners.click({});
}

function measureClicks(buttonName, count = 20) {
  const btn = byRole(page.root, 'button', buttonName);
  btn.listeners.click({}); // warm
  const before = stats();
  for (let i = 0; i < count; i++) btn.listeners.click({});
  const after = stats();
  return {
    bytesPerClick: Math.round((after.bytes - before.bytes) / count),
    forcesDelta: after.forces - before.forces,
    entries: after.entries,
    liveDelta: after.live - before.live,
    deallocMiss: after.deallocMiss,
    summary: textOf(byTestId(page.root, 'summary')),
  };
}

test.after(() => {
  app.unmount();
  page.dispose();
});

test('plain view mutates 10,000-element list in place without copying', () => {
  const m = measureClicks('Mutate items');
  assert.equal(m.summary, 'head=21 len=10000');
  assert.equal(m.liveDelta, 0);
  assert.equal(m.deallocMiss, 0);
  if (opt !== 'size') {
    assert.ok(m.bytesPerClick < 4000, `expected in-place update, got ${m.bytesPerClick} B/click`);
  }
});

test('pointer-retaining Html.lazy skips unrelated ticks and retains list ref', () => {
  click('Mode Lazy');
  const mut = measureClicks('Mutate items');
  const tick = measureClicks('Tick');
  assert.equal(mut.summary, 'head=42 len=10000');
  assert.equal(tick.forcesDelta, 0);
  assert.equal(tick.deallocMiss, 0);
  if (opt !== 'size') {
    assert.ok(mut.bytesPerClick > 80_000, `expected O(N) copy under Html.lazy, got ${mut.bytesPerClick}`);
  }
});

test('Versioned + thunk-dropping Html.memo mutates in place and skips unrelated ticks', () => {
  click('Mode Versioned');
  const mut = measureClicks('Mutate versioned');
  const tick = measureClicks('Tick');
  assert.equal(mut.summary, 'head=21 len=10000');
  assert.equal(mut.forcesDelta, 20);
  assert.equal(mut.entries, 1);
  assert.equal(mut.liveDelta, 0);
  assert.equal(mut.deallocMiss, 0);
  assert.equal(tick.forcesDelta, 0);
  assert.equal(tick.entries, 1);
  assert.equal(tick.liveDelta, 0);
  if (opt !== 'size') {
    assert.ok(mut.bytesPerClick < 4000, `expected O(1) in-place Versioned update, got ${mut.bytesPerClick} B/click`);
  }
});

test('Html.map over Lazy.versioned preserves O(1) skipping and in-place mutation', () => {
  click('Mode Mapped');
  const mut = measureClicks('Mutate versioned');
  const tick = measureClicks('Tick');
  assert.equal(mut.summary, 'mapped head=42 len=10000');
  assert.equal(tick.forcesDelta, 0);
  assert.equal(tick.deallocMiss, 0);
  if (opt !== 'size') {
    assert.ok(mut.bytesPerClick < 4000, `expected O(1) in-place under Html.map, got ${mut.bytesPerClick} B/click`);
  }
});

test('distinct Versioned instances both at rev 0 do not collide in memo cache', () => {
  click('Mode TabA');
  assert.equal(textOf(byTestId(page.root, 'summary')), 'head=111 len=1');
  click('Mode TabB');
  assert.equal(textOf(byTestId(page.root, 'summary')), 'head=222 len=1');
  click('Mode TabA');
  assert.equal(textOf(byTestId(page.root, 'summary')), 'head=111 len=1');
});

test('leaving memo mode sweeps retained memo entries cleanly', () => {
  click('Mode Plain');
  assert.equal(stats().entries, 0);
  assert.equal(stats().deallocMiss, 0);
});
