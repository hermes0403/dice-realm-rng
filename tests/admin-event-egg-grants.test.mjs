import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';

const read = path => readFile(new URL(path, import.meta.url), 'utf8');

test('管理員面板可發放節日蛋給指定玩家與全體玩家', async () => {
  const ui = await read('../admin/ui-bindings.js');
  const edge = await read('../supabase/functions/dice-rng-admin/index.ts');
  assert.match(ui, /adminApi\(\{action:'grant_player',targetUserId,type,amount,potionId,auraId,auraName,auraDen\}\)/);
  assert.match(ui, /adminApi\(\{action:'grant',type,amount,potionId\}\)/);
  assert.match(edge, /if\(body\.action==="grant_player"\)/);
  assert.match(edge, /if\(body\.action==="grant"\)/);
  assert.match(edge, /diceGrants\.event_egg=Math\.max\(0,Number\(diceGrants\.event_egg\)\|\|0\)\+amount/);
  assert.match(edge, /grant_event_egg_single/);
  assert.match(edge, /grant_event_egg_all/);
});

test('節日蛋發放後會驗證雲端紀錄，管理員本人也會即時同步', async () => {
  const ui = await read('../admin/ui-bindings.js');
  const edge = await read('../supabase/functions/dice-rng-admin/index.ts');
  assert.match(edge, /全體節日蛋發放驗證失敗/);
  assert.match(edge, /節日蛋待領取紀錄未成功寫入/);
  assert.match(ui, /type==='event_egg'&&getCurrentUser\(\)\?\.id/);
  assert.match(ui, /type==='event_egg'&&getCurrentUser\(\)\?\.id===targetUserId/);
});

test('玩家領取、孵化時會正確區分管理員發放與商店購買的節日蛋', async () => {
  const cloud = await read('../services/cloud-save.js');
  const pets = await read('../systems/pets.js');
  assert.match(cloud, /S\.eventEggs = Math\.max\(0, eggTotal - eggConsumed\)/);
  assert.match(cloud, /S\.purchasedEventEggs/);
  assert.match(pets, /rpc\('hatch_event_egg'\)/);
  assert.ok(pets.includes("rpc('purchase_event_egg')"));
  assert.doesNotMatch(pets, /S\.purchasedEventEggs\s*=/);
  assert.doesNotMatch(pets, /S\.eventEggs\s*=/);
  const migration = await read('../docs/migrations/20261209100000_t0243_gameplay_transaction_reliability.sql');
  assert.match(migration, /v_purchased\s*>0/);
  assert.match(migration, /v_granted\s*>\s*0/);
  assert.match(migration, /adminGrantApplied/);
});

test('管理員指定寵物與全體寵物選單包含六種聖誕限定寵物，後端允許且驗證其 ID', async () => {
  const pets = await read('../systems/pets.js');
  const edge = await read('../supabase/functions/dice-rng-admin/index.ts');
  assert.ok(pets.includes('[...PETS, ...EVENT_PETS]'));
  for (const id of ['christmas_snowball_rabbit','christmas_penguin','christmas_snowman','christmas_sleigh_reindeer','christmas_candy_cane_elf','christmas_reindeer_king']) {
    assert.ok(edge.includes(id), 'missing server allowlist: ' + id);
  }
  assert.ok(edge.includes('christmas_[a-z_]+'));
});


test('節日蛋購買按鈕不依賴可能過期的本機禮物幣與蛋數，交易限制由伺服器驗證', async () => {
  const cloud = await read('../services/cloud-save.js');
  const pets = await read('../systems/pets.js');
  const renderStart = pets.indexOf('function renderPetsPage()');
  const renderEnd = pets.indexOf('function renderPetCodex()', renderStart);
  const renderBlock = pets.slice(renderStart, renderEnd);
  const grantsStart = cloud.indexOf('async function applyPendingGrants');
  const grantsEnd = cloud.indexOf('async function syncCloudSave()', grantsStart);
  const grantsBlock = cloud.slice(grantsStart, grantsEnd);
  assert.ok(renderStart >= 0 && renderEnd > renderStart);
  assert.ok(grantsStart >= 0 && grantsEnd > grantsStart);
  assert.ok(renderBlock.includes('buyButton.disabled = !getCurrentUser()'));
  assert.ok(grantsBlock.includes('buyButton.disabled = !getCurrentUser()'));
  assert.ok(!renderBlock.includes('buyButton.disabled = !getCurrentUser() ||'));
  assert.ok(!grantsBlock.includes('buyButton.disabled = !getCurrentUser() ||'));
  assert.match(pets, /rpc\('purchase_event_egg'\)/);
});


test('擲骰獲得禮物幣後不會再用本機餘額錯誤鎖住節日蛋購買按鈕', async () => {
  const dice = await read('../systems/dice.js');
  assert.match(dice, /buyButton\.disabled = !getCurrentUser\(\)/);
  assert.doesNotMatch(dice, /buyButton\.disabled = !getCurrentUser\(\)\s*\|\|[^;]*giftCoins/);
});
