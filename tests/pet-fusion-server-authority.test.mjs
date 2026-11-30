import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';

const read = path => readFile(new URL(path, import.meta.url), 'utf8');
const [pets, script, announcements, migration, dice, eternal, petData, autoSellFixMigration] = await Promise.all([
  read('../systems/pets.js'),
  read('../script.js'),
  read('../systems/global-announcements.js'),
  read('../docs/migrations/20261129160000_guild_weight_competition.sql'),
  read('../data/dice.js'),
  read('../data/eternal-update.js'),
  read('../data/pets.js'),
  read('../docs/migrations/20261130203200_fix_pet_fusion_auto_sell_null_default.sql')
]);

test('寵物合成由伺服器產生結果，客戶端不再自行抽稀有度、重量或消耗骰子', () => {
  const start = pets.indexOf('async function craftPetFromDice()');
  const end = pets.indexOf('let petSystemUISetup', start);
  const craft = pets.slice(start, end);
  assert.ok(start >= 0 && end > start);
  assert.match(craft, /performPetFusion\(/);
  assert.doesNotMatch(craft, /weightedPetRarity\(tier\)/);
  assert.doesNotMatch(craft, /addPet\(rarity, tier\)/);
  assert.doesNotMatch(craft, /consumeUnlockedDice\(/);
  assert.match(craft, /pendingPetFusionRequest\.requestId/);
  assert.match(craft, /retryingPendingFusion/);
  assert.doesNotMatch(craft, /await recordPetFusion/);
  assert.match(craft, /Pet fusion announcement unavailable/);
});

test('前端只傳骰子 ID 與冪等請求 ID，並重新載入伺服器存檔', () => {
  assert.match(script, /rpc\('perform_pet_fusion'/);
  assert.match(script, /p_dice_id_a: diceIdA/);
  assert.match(script, /p_dice_id_b: diceIdB/);
  assert.match(script, /p_request_id: requestId/);
  assert.match(script, /authoritativeSaveData: data\.save_data/);
  assert.match(script, /skipPendingGrants: true, skipLeaderboards: true/);
  assert.match(script, /loadCloudSave\(\{ syncAfterLoad: false, renderAfterLoad: false \}\)/);
});

test('伺服器融合交易鎖定存檔、驗證骰子與鎖定狀態，並以請求 ID 防止重複消耗', () => {
  assert.match(migration, /create table if not exists private\.pet_fusion_transactions/);
  assert.match(migration, /primary key\(user_id,request_id\)/);
  assert.match(migration, /from public\.game_saves\s+where user_id=v_uid\s+for update/);
  assert.match(migration, /private\.pet_fusion_dice_catalog/);
  assert.match(migration, /not_enough_unlocked_dice/);
  assert.match(migration, /fusion_dice_ratio_exceeded/);
  assert.match(migration, /create or replace function public\.perform_pet_fusion\(\s*p_dice_id_a text,p_dice_id_b text,p_request_id uuid/);
  assert.match(migration, /grant execute on function public\.perform_pet_fusion\(text,text,uuid\) to authenticated/);
});

test('伺服器使用正式骰子／寵物資料、現行融合倍率、變異與重量分布', () => {
  assert.equal([...dice.matchAll(/\{id:'d\d+'/g)].length, 67);
  assert.equal([...eternal.matchAll(/\{ id: 'd\d+'/g)].length, 14);
  assert.match(migration, /when 10 then '\{"common":0,"rare":0,"legendary":70/);
  assert.match(migration, /fusion_luck_percent/);
  assert.match(migration, /pet_fusion_pet_catalog/);
  assert.match(migration, /'rainbow'/);
  assert.match(migration, /'diamond'/);
  assert.match(migration, /'golden'/);
  assert.match(migration, /v_weight_roll<99\.999999 then v_pet_kg:=149597870700/);
  assert.match(petData, /export function getPetFusionPool/);
});

test('競賽成績在自動出售前由同一個伺服器交易寫入，使用寵物 UID 冪等', () => {
  const fusionStart = migration.indexOf('create or replace function private.perform_pet_fusion');
  const fusionEnd = migration.indexOf('create or replace function public.perform_pet_fusion', fusionStart);
  const fusion = migration.slice(fusionStart, fusionEnd);
  assert.match(fusion, /insert into public\.pet_fusion_logs/);
  assert.match(fusion, /private\.guild_competition_record_score\(/);
  assert.ok(fusion.indexOf('private.guild_competition_record_score(') < fusion.indexOf('update public.game_saves'));
  assert.match(migration, /unique\(event_id,user_id,pet_uid\)/);
  assert.match(migration, /revoke insert on table public\.pet_fusion_logs from anon,authenticated/);
  assert.doesNotMatch(announcements, /from\('pet_fusion_logs'\)\.insert/);
});

test('計分 RPC 只能由可信伺服器角色直接呼叫，客戶端無法提交重量或稀有度', () => {
  assert.match(migration, /auth\.role\(\) <> 'service_role'/);
  assert.match(migration, /grant execute on function public\.guild_competition_record_score\(uuid,text,text,text,text,numeric\) to service_role/);
  assert.match(migration, /revoke all on function public\.guild_competition_record_score\(uuid,text,text,text,text,numeric\) from public,anon,authenticated/);
  assert.match(migration, /p_dice_id_a text,p_dice_id_b text,p_request_id uuid/);
});


test('每次合成先套用伺服器最新背包，再允許下一次合成', () => {
  const start = script.indexOf('performPetFusion: async');
  const end = script.indexOf('showPetAutoSellNotice', start);
  const fusion = script.slice(start, end);
  assert.match(fusion, /await cloudSaveService\.loadCloudSave\(/);
  assert.match(fusion, /authoritativeSaveData: data\.save_data/);
  assert.match(fusion, /skipPendingGrants: true, skipLeaderboards: true/);
  assert.doesNotMatch(fusion, /setTimeout\(/);
  assert.ok(fusion.indexOf('await cloudSaveService.loadCloudSave(') < fusion.indexOf('return data;'));
  assert.match(fusion, /Retrying replays the committed transaction result|不會重複消耗骰子/);
  assert.match(fusion, /renderPetsPage\(\)/);
});

test('合成按鈕使用 document 委派，支援視圖重新 render 後的新按鈕', () => {
 assert.ok(pets.includes("documentRef.addEventListener('click', event =>"));
 assert.ok(pets.includes("event.target?.closest?.('#petDiceCraftBtn')"));
 assert.doesNotMatch(pets,/getElementById\('petDiceCraftBtn'\)\?\.addEventListener/);
});
test('合成結束後恢復按鈕可用狀態，避免失敗後永久 disabled', () => {
 const start = pets.indexOf('async function craftPetFromDice()');
 const end = pets.indexOf('let petSystemUISetup', start);
 const craft = pets.slice(start, end);
 assert.ok(craft.includes('craftButton.disabled = false;'));
 assert.match(craft,/finally \{[\s\S]*?craftButton\.textContent = originalLabel/);
});


test('缺少自動出售設定時，伺服器合成必須將 auto_sold 預設為 false', () => {
  assert.equal((autoSellFixMigration.match(/create or replace function/gi) || []).length, 1);
  assert.ok(autoSellFixMigration.toLowerCase().includes('create or replace function private.perform_pet_fusion('));
  assert.ok(autoSellFixMigration.toLowerCase().includes('security definer'));
  assert.ok(autoSellFixMigration.toLowerCase().includes("set search_path to ''"));
  assert.ok(autoSellFixMigration.includes("v_auto_sell := coalesce((v_save->'petAutoSellRarities'->>v_rarity)='true', false) and v_rarity not in ('secret','eternal');"));
  assert.doesNotMatch(autoSellFixMigration, /^\s*(drop|truncate|delete)\s/im);
});
