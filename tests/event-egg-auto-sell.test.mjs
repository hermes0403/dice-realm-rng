import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';

// Regression coverage for event-egg auto-sale and server-authoritative payouts.
const read = path => readFile(new URL(path, import.meta.url), 'utf8');
const [pets, script, saleMigration, petData, sw, html, eggMigration] = await Promise.all([
  read('../systems/pets.js'),
  read('../script.js'),
  read('../supabase/migrations/20261204120000_event_egg_auto_sell_rarity_mapping.sql'),
  read('../data/pets.js'),
  read('../sw.js'),
  read('../index.html'),
  read('../docs/migrations/20261208140000_t0241_event_egg_server_actions.sql')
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
  assert.match(hatch, /rpc\('hatch_event_egg'\)/);
  assert.match(hatch, /adoptServerRoll\(data\.save_data, data\.updated_at\)/);
  assert.doesNotMatch(hatch, /Math\.random\(\)/);
  assert.doesNotMatch(hatch, /ownedPets\.push\(hatchedPet\)/);
});

test('節日蛋購買先同步雲端，再以伺服器交易扣除禮物幣並增加蛋數', () => {
  const start = pets.indexOf("documentRef.getElementById('buyEventEggBtn')?.addEventListener");
  const end = pets.indexOf("async function openEventEgg()", start);
  const purchase = pets.slice(start, end);
  assert.ok(start >= 0 && end > start);
  assert.match(purchase, /rpc\('purchase_event_egg'\)/);
  assert.match(purchase, /flushCloudSave\(\)/);
  assert.match(purchase, /adoptServerRoll\(data\.save_data, data\.updated_at\)/);
  assert.doesNotMatch(purchase, /S\.giftCoins\s*=/);
  assert.doesNotMatch(purchase, /S\.purchasedEventEggs\s*=/);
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
  const scriptEntry = 'script.js?v=20261208-t0241-server-event-egg-actions';
  const petEntry = 'systems/pets.js?v=20261208-t0241-server-event-eggs';
  assert.ok(sw.includes("CACHE_NAME = 'dice-realm-shell-v3.55'"));
  assert.ok(sw.includes('./' + scriptEntry));
  assert.ok(html.includes(scriptEntry));
  assert.ok(sw.includes('./' + petEntry));
});


test('伺服器端節日蛋 RPC 驗證禮物幣、背包容量並安全抽取限定寵物', () => {
  assert.match(eggMigration, /FUNCTION public\.purchase_event_egg\(\)/);
  assert.match(eggMigration, /v_gift_coins < 10/);
  assert.match(eggMigration, /v_pets \+ v_eggs >= 20/);
  assert.match(eggMigration, /FUNCTION public\.hatch_event_egg\(\)/);
  assert.match(eggMigration, /FOR UPDATE/);
  for (const id of ['christmas_snowball_rabbit','christmas_penguin','christmas_snowman','christmas_sleigh_reindeer','christmas_candy_cane_elf','christmas_reindeer_king']) {
    assert.ok(eggMigration.includes("'" + id + "'"), 'missing event pet ' + id);
  }
  assert.match(eggMigration, /UPDATE public\.game_saves[\s\S]*RETURNING save_data,updated_at INTO v_save,v_updated_at/i);
  assert.doesNotMatch(eggMigration, /guild_rarest_diamond_a|guild_rarest_gold_a|guild_rarest_a/);
});
