import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import '../www/hot.js';
import { byId, createFakeDocument } from './fakedom.mjs';
import { appRuntime, countingDom, hotWasmPath, wasmPath } from './harness.mjs';

const { mount } = await appRuntime('focus');
const wasm = readFileSync(wasmPath('focus'));

// An embedding app guards every listener to recover from a failed paint.
// Only the adapter knows the function the node actually received.
function guarded() {
  const page = createFakeDocument();
  const live = new Set();
  const released = [];
  const { dom } = countingDom({
    ...page.dom,
    on(node, name, deliver) {
      const wrapper = event => deliver(event);
      page.dom.on(node, name, wrapper);
      live.add(wrapper);
      return () => {
        released.push(wrapper);
        live.delete(wrapper);
        node.removeEventListener(name, wrapper);
      };
    },
  });
  return { page, dom, live, released, root: page.root };
}

test('discarded controls, unmount and remount dispose exact listeners once', async () => {
  const { root, dom, live, released, page } = guarded();
  for (let round = 0; round < 2; round++) {
    const app = await mount({ root, dom, wasm, flags: '' });
    assert.equal(root.listenerCount('click'), 1);
    byId(root, 'edit').listeners.click();
    const field = byId(root, 'name');
    assert.equal(field.listenerCount('compositionend'), 1);
    byId(root, 'done').listeners.click();
    assert.equal(field.listenerCount('compositionend'), 0);
    app.unmount();
    app.unmount();
    assert.equal(root.listenerCount('click'), 0);
    assert.equal(root.listenerCount('input'), 0);
    assert.equal(live.size, 0);
    assert.equal(released.length, new Set(released).size);
  }
  page.dispose();
});

test('a failed first paint releases the bindings made before the error', async () => {
  const { root, dom, live, released, page } = guarded();
  dom.checkNodes = () => { throw new Error('paint interrupted'); };
  await assert.rejects(mount({ root, dom, wasm, flags: '' }), /paint interrupted/);
  assert.ok(released.length > 0);
  assert.equal(root.listenerCount('click'), 0);
  assert.equal(live.size, 0);
  page.dispose();
});

test('hot reload transfers bindings from the scratch root and reused controls', async () => {
  const hot = await import(`../build/${process.env.JOY_OPT}/runtime.js`);
  const build = n => readFileSync(hotWasmPath(`hot_view_v${n}`));
  const { root, dom, live, released, page } = guarded();
  const app = await hot.mount({ root, dom, wasm: build(1), flags: '' });
  const field = byId(root, 'name');
  const check = dom.checkNodes;
  dom.checkNodes = () => { throw new Error('scratch view failed'); };
  const active = new Set(live);
  await assert.rejects(app.reload(build(2)), /scratch view failed/);
  assert.deepEqual(live, active, 'a rejected reload releases only the scratch listeners');
  dom.checkNodes = check;
  for (const version of [2, 1, 2]) {
    await app.reload(build(version));
    assert.equal(byId(root, 'name'), field);
    assert.equal(field.listenerCount('compositionend'), 1);
    assert.equal(root.listenerCount('input'), 1);
    assert.equal(root.listenerCount('click'), 1);
  }
  app.unmount();
  assert.equal(live.size, 0);
  assert.equal(released.length, new Set(released).size);
  page.dispose();
});
