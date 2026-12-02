import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';

const diceSource = await readFile(new URL('../data/dice.js', import.meta.url), 'utf8');
const rollSource = await readFile(new URL('../systems/dice.js', import.meta.url), 'utf8');
const codexSource = await readFile(new URL('../ui/codex.js', import.meta.url), 'utf8');
const renderSource = await readFile(new URL('../ui/main-render.js', import.meta.url), 'utf8');
const scriptSource = await readFile(new URL('../script.js', import.meta.url), 'utf8');

test('six Christmas dice are part of the shared dice catalog', () => {
  const ids = ['xmas1', 'xmas2', 'xmas3', 'xmas4', 'xmas5', 'xmas6'];
  for (const id of ids) {
    assert.match(diceSource, new RegExp("id:'" + id + "'[^}]*season:'christmas'"), id + ' is catalogued as Christmas');
  }
  assert.equal((diceSource.match(/season:'christmas'/g) || []).length, 6);
});

test('Christmas dice enter ordinary weighted rolls and remain in their own codex category', () => {
  assert.match(rollSource, /const pool = D\.filter\(dice =>/);
  assert.match(codexSource, /const christmasDice = D\.filter\(dice => dice\.season === 'christmas'\)/);
  assert.match(codexSource, /: !d\.weather && !halloweenIds\.includes\(d\.id\) && !christmasIds\.includes\(d\.id\)/);
});

test('home discovered-dice total follows the expanded catalog size', () => {
  assert.match(renderSource, /totalUnique\(\) \+ ' \/ ' \+ D\.length/);
  assert.match(scriptSource, /for \(const die of NEW_DICE\) if \(!D\.some\(existing => existing\.id === die\.id\)\) D\.push\(die\)/);
});
