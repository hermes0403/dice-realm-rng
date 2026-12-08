import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { getPetSellMutationTags, sortPetSellItems } from '../ui/pet-selling.js';

const definitions = {
  p1: { id: 'p1', name: '小獸', rarity: 'common' },
  p2: { id: 'p2', name: '巨獸', rarity: 'legendary' },
  p3: { id: 'p3', name: '神獸', rarity: 'secret' }
};
const petById = id => definitions[id] || null;
const saleSource = readFileSync(new URL('../ui/pet-selling.js', import.meta.url), 'utf8');
const saleMigration = readFileSync(new URL('../supabase/migrations/20261121132250_pet_sale_reject_partial_inventory_mismatch.sql', import.meta.url), 'utf8');

test('pet sale list sorts rarity in both directions and income in both directions', () => {
  const pets = [
    { uid: 'a', id: 'p2', kg: 2 },
    { uid: 'b', id: 'p1', kg: 1 },
    { uid: 'c', id: 'p3', kg: 3 }
  ];
  const income = item => ({ a: 100, b: 5, c: 500 }[item.uid]);
  assert.deepEqual(sortPetSellItems(pets, { mode: 'rarity-asc', petById, petIncomePerSecond: income }).map(p => p.uid), ['b', 'a', 'c']);
  assert.deepEqual(sortPetSellItems(pets, { mode: 'rarity-desc', petById, petIncomePerSecond: income }).map(p => p.uid), ['c', 'a', 'b']);
  assert.deepEqual(sortPetSellItems(pets, { mode: 'income-desc', petById, petIncomePerSecond: income }).map(p => p.uid), ['c', 'a', 'b']);
  assert.deepEqual(sortPetSellItems(pets, { mode: 'income-asc', petById, petIncomePerSecond: income }).map(p => p.uid), ['b', 'a', 'c']);
  assert.deepEqual(pets.map(p => p.uid), ['a', 'b', 'c'], 'sorting must not mutate the owned-pet array');
});

test('pet sale mutation labels include appearance and weather mutations without duplicates', () => {
  const tags = getPetSellMutationTags({
    variant: 'rainbow',
    variants: ['rainbow', 'diamond'],
    mutation: 'thunder',
    mutations: ['thunder', 'crystal']
  }, {
    thunder: { name: '打雷變異' },
    crystal: { name: '水晶變異' }
  });
  assert.deepEqual(tags.map(tag => tag.label), ['彩虹', '鑽石', '打雷', '水晶']);
  assert.deepEqual(tags.map(tag => tag.className), [
    'pet-mutation-rainbow',
    'pet-mutation-diamond',
    'pet-mutation-weather-thunder',
    'pet-mutation-weather-crystal'
  ]);
  assert.deepEqual(getPetSellMutationTags({ uid: 'plain' }, {}), []);
});


test('authenticated pet sale flushes cloud writes and does not clear local pets when the server sold zero', () => {
  assert.match(saleSource, /const synced = await flushCloudSave\(\)/);
  assert.match(saleSource, /if \(synced !== true\)/);
  assert.match(saleSource, /if \(soldCount === 0\) \{[\s\S]*?throw new Error/);
  assert.ok(saleSource.indexOf('if (soldCount === 0)') < saleSource.indexOf('adoptServerRoll(result.save_data, result.updated_at)'));
  assert.match(saleSource, /adoptServerRoll\(result\.save_data, result\.updated_at\)/);
  assert.match(saleSource, /String\(error\?\.code \|\| ''\) === 'P0002'/);
  assert.match(saleSource, /ids\.length !== selectedValues\.length/);
  assert.match(saleSource, /const MAX_PETS_PER_SALE = 20/);
  assert.match(saleSource, /ids\.length > MAX_PETS_PER_SALE/);
  assert.match(saleSource, /await refreshCloudSave\(\)/);
  assert.match(saleSource, /querySelectorAll\('#petSellChoices \.pet-sell-check'\)\.forEach\(input => \{ input\.checked = false; \}\)/);
});


test('database sale RPC rejects missing or ambiguous UIDs before writing sale tombstones', () => {
  assert.match(saleMigration, /出售清單包含重複寵物識別碼/);
  assert.match(saleMigration, /v_requested_count <> cardinality\(p_pet_uids\)/);
  assert.ok(saleMigration.indexOf('pet_sale_inventory_out_of_sync') < saleMigration.indexOf('insert into public.pet_sale_tombstones'));
});
