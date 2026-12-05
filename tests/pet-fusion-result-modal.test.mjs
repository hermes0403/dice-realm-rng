import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const source = readFileSync(new URL('../systems/pets.js', import.meta.url), 'utf8');
const start = source.indexOf('function showPetFusionResult({');
const end = source.indexOf('\n  async function craftPetFromDice()', start);
assert.notEqual(start, -1, 'fusion result modal function should exist');
assert.ok(end > start, 'fusion result modal function should have a clear boundary');
const modal = source.slice(start, end);

test('fusion result modal includes its own visual styles without relying on the page stylesheet', () => {
  assert.match(modal, /modal\.innerHTML = `[\s\S]*?<style>/);
  assert.match(modal, /#petFusionResultModal \.pfr-card/);
  assert.match(modal, /background:linear-gradient\(155deg/);
  assert.match(modal, /@media\(max-width:420px\)/);
  assert.match(modal, /prefers-reduced-motion:reduce/);
});

test('fusion result modal presents the pet, rarity, ingredients, range and storage outcome', () => {
  for (const fragment of [
    'definition?.icon',
    'definition?.name',
    'rarityName',
    'diceA?.name',
    'diceB?.name',
    'denSum',
    '已自動出售',
    '已存入寵物背包'
  ]) assert.ok(modal.includes(fragment), `missing result detail: ${fragment}`);
  assert.match(modal, /role="dialog" aria-modal="true"/);
  assert.match(modal, /aria-labelledby="petFusionResultTitle"/);
});

test('fusion result modal escapes inserted values and supports all close paths', () => {
  assert.match(modal, /replace\(\/\[&<>"'\]\/g/);
  assert.match(modal, /id="petFusionResultCloseBtn"/);
  assert.match(modal, /modal\.querySelector\('\.pfr-close'\)\?\.addEventListener\('click', close\)/);
  assert.match(modal, /event\.key === 'Escape'/);
  assert.match(modal, /event\.target === modal\) close\(\)/);
  assert.match(modal, /previousFocus\?\.isConnected\) previousFocus\.focus\(\)/);
  assert.match(modal, /documentRef\.removeEventListener\('keydown', onKey\)/);
});
