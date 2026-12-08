import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';

const mainRenderSource = await readFile(new URL('../ui/main-render.js', import.meta.url), 'utf8');
const inventorySource = await readFile(new URL('../ui/inventory.js', import.meta.url), 'utf8');

test('auto-roll does not rebuild the inventory while a player is editing a field', () => {
  assert.match(mainRenderSource, /function isInventoryEditing\(\)/);
  assert.match(mainRenderSource, /page\.contains\(active\)/);
  assert.match(mainRenderSource, /active\.tagName !== 'INPUT' && active\.tagName !== 'TEXTAREA'/);
  assert.match(mainRenderSource, /inventoryRefreshPending = true/);
  assert.match(mainRenderSource, /if \(activePage === 'page-inventory'\) refreshInventoryAfterRoll\(\)/);
  assert.match(inventorySource, /grid\.innerHTML = html/);
});

test('deferred inventory refresh runs after the editable field loses focus', () => {
  assert.match(mainRenderSource, /page\.addEventListener\('focusout'/);
  assert.match(mainRenderSource, /requestAnimationFrame\(\(\) => \{/);
  assert.match(mainRenderSource, /if \(isInventoryEditing\(\)\) return;[\s\S]*?inventoryRefreshPending = false;[\s\S]*?renderInventory\(\);/);
});
