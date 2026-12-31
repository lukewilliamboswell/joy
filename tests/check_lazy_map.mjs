// A mapped child must skip unrelated updates and still dispatch the latest message.
import { readFileSync } from 'node:fs';
import { El, byId, fakeDom, textOf } from './fakedom.mjs';
import { appRuntime, expect, wasmPath } from './harness.mjs';

const { mount } = await appRuntime('lazy_map');
const wasm = readFileSync(wasmPath('lazy_map'));
const root = new El('#root');
const app = await mount({ root, wasm, dom: fakeDom, flags: '' });
const { lazy_forces, lazy_entries, dealloc_miss } = app.instance.exports;
const button = byId(root, 'action');
const edit = byId(root, 'edit');
const before = lazy_forces();
for (let i = 0; i < 100; i++) edit.listeners.click();
expect('the parent updates on every edit', textOf(edit), '100');
expect('unchanged child inputs skip rendering', lazy_forces() - before, 0);
expect('the existing button stays connected', byId(root, 'action') === button, true);
const changed = lazy_forces();
for (let i = 1; i <= 3; i++) {
  button.listeners.click();
  expect(`child handler delivers the current value on click ${i}`, textOf(button), String(i));
}
expect('each changed input forces the mapped region once', lazy_forces() - changed, 3);
const switched = lazy_forces();
byId(root, 'switch').listeners.click();
expect('changing the mapper invalidates an unchanged input', lazy_forces() - switched, 1);
edit.listeners.click();
expect('the new mapper also skips unrelated edits', lazy_forces() - switched, 1);
button.listeners.click();
expect('the same button uses the new mapper', textOf(button), '5');
expect('only the current subtree is retained', lazy_entries(), 1);
expect('all freed allocations belong to the host', dealloc_miss(), 0);
app.unmount();
