import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';

test('event egg clicks are delegated from the stable document', async () => {
  const source = await readFile(new URL('../systems/pets.js', import.meta.url), 'utf8');
  const delegatedClick = source.indexOf("documentRef.addEventListener('click', event => {");
  const eggSelector = source.indexOf("const eggSlot = event.target?.closest?.('#petInventoryGrid [data-event-egg-open]');");
  const eggAction = source.indexOf('openEventEgg();', eggSelector);
  const gridClick = source.indexOf("documentRef.getElementById('petInventoryGrid')?.addEventListener('click', event => {");

  assert.notEqual(delegatedClick, -1);
  assert.ok(eggSelector > delegatedClick);
  assert.ok(eggAction > eggSelector);
  assert.ok(gridClick > eggSelector);
  assert.equal(source.indexOf('data-event-egg-open', gridClick), -1);
});
