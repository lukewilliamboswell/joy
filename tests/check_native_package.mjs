// An app can use the same imports from a native runner and from its Wasm
// entry point. Roc requires the HTML types to come from the same package.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';

test('native package exposes the same modules and HTML types as the platform', () => {
  const surface = file => {
    const source = readFileSync(file, 'utf8');
    const modules = source.match(/(?:exposes|package)\s*\[([^\]]+)\]/)[1];
    const html = source.match(/\bhtml:\s*"([^"]+)"/)[1];
    return { modules: modules.split(',').map(name => name.trim()).sort(), html };
  };
  assert.deepEqual(surface('platform/package.roc'), surface('platform/main.roc'));
});
