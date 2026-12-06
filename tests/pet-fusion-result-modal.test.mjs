import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const source = readFileSync(new URL('../systems/pets.js', import.meta.url), 'utf8');
const noticeSource = readFileSync(new URL('../ui/pet-notices.js', import.meta.url), 'utf8');

const confirmStart = source.indexOf('function showPetFusionConfirmation({');
const confirmEnd = source.indexOf('\n  function showPetFusionResult(', confirmStart);
assert.notEqual(confirmStart, -1, 'fusion confirmation modal function should exist');
assert.ok(confirmEnd > confirmStart, 'fusion confirmation modal function should have a clear boundary');
const confirmModal = source.slice(confirmStart, confirmEnd);

test('fusion confirmation modal has its own dark visual system and mobile layout', () => {
  assert.match(confirmModal, /modal\.innerHTML = `[\s\S]*?<style>/);
  assert.match(confirmModal, /#petFusionConfirmModal \.pfc-card/);
  assert.match(confirmModal, /linear-gradient\(155deg/);
  assert.match(confirmModal, /@media\(max-width:420px\)/);
  assert.match(confirmModal, /prefers-reduced-motion:reduce/);
});

test('fusion confirmation modal clearly presents both dice, cost and odds', () => {
  for (const fragment of [
    'diceA?.icon',
    'diceA?.name',
    'diceA?.den',
    'diceB?.icon',
    'diceB?.name',
    'diceB?.den',
    '未鎖定持有',
    'denSum',
    '同種骰子 2 顆',
    '兩種骰子各 1 顆',
    '合成運氣加成',
    '合成運氣加成：',
    '天氣變異'
  ]) assert.ok(confirmModal.includes(fragment), `missing confirmation detail: ${fragment}`);
  assert.doesNotMatch(confirmModal, /合成品質機率|外觀變異會另外獨立判定/);
  assert.ok(confirmModal.includes('合成運氣加成：${Number(fusionLuckInfo || 0)'));
  assert.match(confirmModal, /role="dialog" aria-modal="true"/);
  assert.match(confirmModal, /aria-labelledby="petFusionConfirmTitle"/);
});

test('fusion confirmation modal escapes values and supports cancel, confirm and close paths', () => {
  assert.match(confirmModal, /replace\(\/\[&<>"'\]\/g/);
  assert.match(confirmModal, /id="petFusionConfirmCancelBtn"/);
  assert.match(confirmModal, /id="petFusionConfirmAcceptBtn"/);
  assert.match(confirmModal, /event\.key === 'Escape'/);
  assert.match(confirmModal, /event\.target === modal\) finish\(false\)/);
  assert.match(confirmModal, /previousFocus\?\.isConnected\) previousFocus\.focus\(\)/);
  assert.match(confirmModal, /documentRef\.removeEventListener\('keydown', onKey\)/);
});

test('fusion flow waits for explicit confirmation before starting the existing server transaction', () => {
  const start = source.indexOf('async function craftPetFromDice()');
  const end = source.indexOf('\n  let petSystemUISetup', start);
  const craft = source.slice(start, end);
  assert.match(craft, /await showPetFusionConfirmation\(/);
  assert.match(craft, /await performPetFusion\(/);
  assert.ok(craft.indexOf('await showPetFusionConfirmation(') < craft.indexOf('await performPetFusion('));
});

const start = source.indexOf('function showPetFusionResult({');
const end = source.indexOf('\n  async function craftPetFromDice()', start);
assert.notEqual(start, -1, 'fusion result modal function should exist');
assert.ok(end > start, 'fusion result modal function should have a clear boundary');
const modal = source.slice(start, end);

test('fusion result modal includes its own visual styles without relying on the page stylesheet', () => {
  assert.match(modal, /modal\.innerHTML = `[\s\S]*?<style>/);
  assert.match(modal, /#petFusionResultModal \.pfr-card/);
  assert.match(modal, /linear-gradient\(155deg/);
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


test('auto-sold fusion skips the result modal and only shows the rarity pet notice', () => {
  const start = source.indexOf('async function craftPetFromDice()');
  const end = source.indexOf('\n  let petSystemUISetup', start);
  const craft = source.slice(start, end);
  assert.match(craft, /if \(autoSold\) \{[\s\S]*?showPetAutoSellNotice\?\.\(petRarity\(rarity\)\.name, definition\?\.name \|\| '寵物'\);[\s\S]*?\} else \{\s*showPetFusionResult\(/);
  assert.match(craft, /const autoSold = result\.auto_sold === true \|\| pet\.autoSold === true/);
  assert.match(noticeSource, /element\.textContent = `已自動出售 \$\{rarityName\} \$\{petName\}`/);
  assert.doesNotMatch(modal, /自動出售|autoSold|pfr-autosold-note/);
});
