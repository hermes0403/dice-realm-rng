import test from 'node:test';
import assert from 'node:assert/strict';
import { filterAutoSellDice } from '../ui/inventory.js';
import { AUTO_SELL_DICE_IDS, isAutoSellDiceEligible, autoSellOptionColor } from '../systems/auto-sell-dice.js';
import { sortOwnedPets } from '../systems/pets.js';
import { lockedDiceIndexes, unlockedDiceCount, consumeUnlockedDice } from '../systems/dice-locks.js';

test('auto-sell options contain only the allowlisted dice and discard all other saved IDs', () => {
  const dice = [
    { id: 'd2', den: 4 },
    { id: 'd33', den: 2560 },
    { id: 'd10', den: 1024 },
    { id: 'd37', den: 500, weather: 'rain' },
    { id: 'd34', den: 20500 }
  ];
  const result = filterAutoSellDice(dice, ['d2', 'd33', 'd34', 'd37']);
  assert.deepEqual(result.dice.map(item => item.id), ['d2', 'd10']);
  assert.deepEqual(result.selectedIds, ['d2']);
});

test('auto-sell options are ordered common-to-rare and exclude weather and higher-tier dice', () => {
  const dice = [
    { id: 'd16', den: 65536 },
    { id: 'weather-rare', den: 5000, weather: 'rain' },
    { id: 'd1', den: 2, name: '初始骰子' },
    { id: 'weather-common', den: 5, weather: 'rain' },
    { id: 'd17', den: 131072 }
  ];
  assert.deepEqual(filterAutoSellDice(dice).dice.map(item => item.id), ['d1', 'd16']);
});

test('auto-sell allowlist adds only the four supported Christmas dice', () => {
  assert.equal(AUTO_SELL_DICE_IDS.length, 22);
  for (const id of ['xmas1', 'xmas2', 'xmas3', 'xmas4']) {
    assert.equal(AUTO_SELL_DICE_IDS.includes(id), true);
  }
  for (const id of ['xmas5', 'xmas6', 'd33', 'd34', 'd35', 'd36', 'd37']) {
    assert.equal(AUTO_SELL_DICE_IDS.includes(id), false);
  }

  const dice = [
    { id: 'd2', den: 4 },
    { id: 'd33', den: 2560 },
    { id: 'd10', den: 1024 },
    { id: 'd37', den: 500, weather: 'rain' },
    { id: 'd34', den: 20500 },
    { id: 'xmas1', name: '雪花骰子', den: 1237 },
    { id: 'xmas2', name: '聖誕鈴鐺骰子', den: 8763 },
    { id: 'xmas3', name: '糖果手杖骰子', den: 34817 },
    { id: 'xmas4', name: '聖誕樹骰子', den: 147293 },
    { id: 'xmas5', den: 983621 },
    { id: 'xmas6', den: 10384729 }
  ];
  const selected = ['d2', 'd33', 'd34', 'd37', 'xmas1', 'xmas2', 'xmas3', 'xmas4', 'xmas5', 'xmas6'];
  const result = filterAutoSellDice(dice, selected);
  assert.deepEqual(result.dice.map(item => item.id), ['d2', 'd10', 'xmas1', 'xmas2', 'xmas3', 'xmas4']);
  assert.deepEqual(result.selectedIds, ['d2', 'xmas1', 'xmas2', 'xmas3', 'xmas4']);
  assert.deepEqual(
    result.dice.filter(item => item.id.startsWith('xmas')).map(({ id, name, den }) => [id, name, den]),
    [
      ['xmas1', '雪花骰子', 1237],
      ['xmas2', '聖誕鈴鐺骰子', 8763],
      ['xmas3', '糖果手杖骰子', 34817],
      ['xmas4', '聖誕樹骰子', 147293]
    ]
  );
});

test('auto-sell sale guard requires a selected allowlisted dice and rejects restricted dice', () => {
  for (const id of ['xmas1', 'xmas2', 'xmas3', 'xmas4']) {
    assert.equal(isAutoSellDiceEligible({ id }, [id]), true);
    assert.equal(isAutoSellDiceEligible({ id }, []), false);
  }
  for (const id of ['xmas5', 'xmas6', 'd33', 'd34', 'd35', 'd36', 'd37']) {
    assert.equal(isAutoSellDiceEligible({ id }, [id]), false);
  }
});

test('Christmas auto-sell options use light red without changing other option colors', () => {
  for (const id of ['xmas1', 'xmas2', 'xmas3', 'xmas4']) {
    assert.equal(autoSellOptionColor({ id }), '#ff9eaa');
  }
  assert.equal(autoSellOptionColor({ id: 'xmas5' }), '#4df27c');
  assert.equal(autoSellOptionColor({ id: 'xmas6' }), '#4df27c');
  assert.equal(autoSellOptionColor({ id: 'weather-test', weather: 'rain' }), '#3298ff');
  assert.equal(autoSellOptionColor({ id: 'ordinary' }), '#4df27c');
});

test('pet backpack supports income and rarity sorting in both directions without mutating ownership', () => {
  const definitions = {
    c: { id: 'c', name: '普通獸', rarity: 'common' },
    l: { id: 'l', name: '傳奇獸', rarity: 'legendary' },
    s: { id: 's', name: '秘密獸', rarity: 'secret' }
  };
  const pets = [
    { uid: 'legendary', id: 'l', kg: 2 },
    { uid: 'common', id: 'c', kg: 1 },
    { uid: 'secret', id: 's', kg: 3 }
  ];
  const income = pet => ({ common: 5, legendary: 100, secret: 500 }[pet.uid]);
  const options = { petById: id => definitions[id], petIncomePerSecond: income, rarityOrder: ['common', 'rare', 'legendary', 'mythic', 'secret'] };
  assert.deepEqual(sortOwnedPets(pets, { ...options, mode: 'income-asc' }).map(p => p.uid), ['common', 'legendary', 'secret']);
  assert.deepEqual(sortOwnedPets(pets, { ...options, mode: 'income-desc' }).map(p => p.uid), ['secret', 'legendary', 'common']);
  assert.deepEqual(sortOwnedPets(pets, { ...options, mode: 'rarity-asc' }).map(p => p.uid), ['common', 'legendary', 'secret']);
  assert.deepEqual(sortOwnedPets(pets, { ...options, mode: 'rarity-desc' }).map(p => p.uid), ['secret', 'legendary', 'common']);
  assert.deepEqual(pets.map(p => p.uid), ['legendary', 'common', 'secret']);
});


test('locked dice are excluded from available sale and fusion counts', () => {
  const state = { bag: { d1: 3 }, lockedDice: ['d1:1'] };
  assert.deepEqual([...lockedDiceIndexes(state, 'd1')], [1]);
  assert.equal(unlockedDiceCount(state, 'd1'), 2);
  assert.equal(consumeUnlockedDice(state, 'd1', 2), true);
  assert.equal(state.bag.d1, 1);
  assert.deepEqual(state.lockedDice, ['d1:0']);
  assert.equal(unlockedDiceCount(state, 'd1'), 0);
  assert.equal(consumeUnlockedDice(state, 'd1', 1), false);
  assert.equal(state.bag.d1, 1);
});

test('consuming an unlocked dice keeps later locked dice attached to their instance', () => {
  const state = { bag: { d2: 4 }, lockedDice: ['d2:3'] };
  assert.equal(consumeUnlockedDice(state, 'd2', 1), true);
  assert.equal(state.bag.d2, 3);
  assert.deepEqual(state.lockedDice, ['d2:2']);
  assert.equal(unlockedDiceCount(state, 'd2'), 2);
});
