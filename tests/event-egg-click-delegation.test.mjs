import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';

test('event egg clicks are delegated from the stable document, not the replaceable inventory grid', async () => {
  const source = await readFile(new URL('../systems/pets.js', import.meta.url), 'utf8');
  assert.match(source, /documentRef\.addEventListener\('click', event =>\s*\{\s*const eggSlot = event\.target\?\.closest\?\.\('#petInventoryGrid \\[data-event-egg-open\\]'\);[\s\S]{0,220}openEventEgg\(\);/);
  assert.doesNotMatch(source, /getElementById\('petInventoryGrid'\)\?\.addEventListener\('click',[\s\S]{0,160}data-event-egg-open/);
});
