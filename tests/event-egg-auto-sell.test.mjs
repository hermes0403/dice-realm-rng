import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';

// Regression coverage for event-egg auto-sale and server-authoritative payouts.
const read = path => readFile(new URL(path, import.meta.url), 'utf8');
const [pets, script, saleMigration, petData, sw, html, eggMigration, t0247Migration] = await Promise.all([
  read('../systems/pets.js'),
  read('../script.js'),
  read('../supabase/migrations/20261204120000_event_egg_auto_sell_rarity_mapping.sql'),
  read('../data/pets.js'),
  read('../sw.js'),
  read('../index.html'),
  read('../docs/migrations/20261209100000_t0243_gameplay_transaction_reliability.sql'),\n  read('../supabase/migrations/20261209180000_t0247_timed_bulk_multipliers_and_event_eggs.sql')
]);

test('節日蛋孵化會依已勾選稀有度呼叫伺服器自動出售', () => {
  const start = pets.indexOf('async function openEventEgg()');
  const end = pets.indexOf("documentRef.getElementById('petSortMode')", start);
  const hatch = pets.slice(start, end);
  assert.ok(start >= 0 && end > start);
  assert.match(hatch, /getState\(\)\.petAutoSellRarities\?\.\[definition\.rarity\]/);
  assert.match(hatch, /performPetAutoSell\(hatchedPet\.uid\)/);
  assert.match(hatch, /render\(\);[\s\S]*?renderPetsPage\(\)/);
  assert.match(hatch, /Number\(autoSale\.sold_count\) !== 1/);
  assert.match(hatch, /自動出售未完成，寵物已保留在背包/);
  assert.match(hatch, /eventEggBusy/);
  assert.match(eggMigration, /jsonb_array_length\(v_pets\)>=20/);
  assert.doesNotMatch(hatch, /ownedPets\.length\s*\+\s*eggs\s*>\s*20/);
});

test('節日蛋自動出售先同步雲端，再使用伺服器出售交易並回填存檔', () => {
  const start = script.indexOf('performPetAutoSell: async petUid =>');
  const end = script.indexOf('performPetFusion: async', start);
  const callback = script.slice(start, end);
  assert.ok(start >= 0 && end > start);
  assert.ok(callback.indexOf('flushCloudSave') < callback.indexOf("rpc('sell_owned_pets'"));
  assert.match(callback, /sale\.save_data/);
  assert.match(callback, /sale\.updated_at/);
  assert.match(callback, /adoptServerRoll\(sale\.save_data, sale\.updated_at\)/);
});

test('節日蛋限定寵物在伺服器出售交易中使用正確稀有度與售價級距', () => {
  const mappings = [
    ['christmas_snowball_rabbit', 'common', 100],
    ['christmas_penguin', 'common', 100],
    ['christmas_candy_cane_elf', 'mythic', 50000],
    ['christmas_sleigh_reindeer', 'legendary', 10000],
    ['christmas_snowman', 'rare', 1000],
    ['christmas_reindeer_king', 'secret', 100000]
  ];
  for (const [id, rarity, payout] of mappings) {
    assert.match(saleMigration, new RegExp("when v_pet ->> 'id' = '" + id + "' then '" + rarity + "'"));
    assert.match(petData, new RegExp("id:'" + id + "'[^}]*rarity:'" + rarity + "'"));
    assert.match(saleMigration, new RegExp("when '" + rarity + "' then " + payout));
  }
});

test('Service Worker cache is bumped and keeps the current pet entry point synchronized', () => {
  const scriptEntry = 'script.js?v=20261209-t0246-admin-player-multipliers';
  const petEntry = 'systems/pets.js?v=20261209-t0246-player-fusion-multiplier';
  assert.ok(sw.includes("CACHE_NAME = 'dice-realm-shell-v3.60'"));
  assert.ok(sw.includes('./' + scriptEntry));
  assert.ok(html.includes(scriptEntry));
  assert.ok(sw.includes('./' + petEntry));
});

test('節日蛋購買與孵化必須等待雲端權威快照採納完成', () => {
  const buyStart = pets.indexOf("rpc('purchase_event_egg')");
  const hatchStart = pets.indexOf("rpc('hatch_event_egg')");
  const buyBlock = pets.slice(buyStart, pets.indexOf("render();", buyStart));
  const hatchBlock = pets.slice(hatchStart, pets.indexOf("getState().eventEggs", hatchStart));
  assert.ok(buyStart >= 0 && hatchStart > buyStart);
  assert.match(buyBlock, /await adoptServerRoll\(data\.save_data, data\.updated_at\)/);
  assert.match(hatchBlock, /await adoptServerRoll\(data\.save_data, data\.updated_at\)/);
  assert.match(t0247Migration, /FUNCTION public\.purchase_event_egg\(\)/i);
  assert.match(t0247Migration, /FUNCTION public\.hatch_event_egg\(\)/i);
  assert.match(t0247Migration, /FOR UPDATE/i);
});
