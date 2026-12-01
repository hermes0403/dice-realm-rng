import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';

const read = path => readFile(new URL(path, import.meta.url), 'utf8');
const [pets, script, announcements, migration, catalogMigration, dice, eternal, petData] = await Promise.all([
  read('../systems/pets.js'),
  read('../script.js'),
  read('../systems/global-announcements.js'),
  read('../docs/migrations/20261129160000_guild_weight_competition.sql'),
  read('../docs/migrations/20261202060000_t0194_fusion_dice_catalog_d73_d81.sql'),
  read('../data/dice.js'),
  read('../data/eternal-update.js'),
  read('../data/pets.js')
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


test('合成前先完成雲端存檔同步，避免伺服器讀到落後的骰子背包', () => {
  const start = script.indexOf('performPetFusion: async');
  const end = script.indexOf('showPetAutoSellNotice', start);
  const fusion = script.slice(start, end);
  const flushIndex = fusion.indexOf('await cloudSaveService?.flushCloudSave?.()');
  const rpcIndex = fusion.indexOf("supabaseClient.rpc('perform_pet_fusion'");
  assert.ok(flushIndex >= 0 && rpcIndex > flushIndex, 'cloud save must flush before the fusion RPC');
  assert.match(fusion, /if \(cloudSaveFlushed !== true\)/);
  assert.match(fusion, /雲端存檔尚未同步完成/);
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

test('fusion catalog migration registers d73-d81 with exact frontend names and denominators', () => {
  const diceEntries = [
    ['d73', '翠玉骰子', 350000],
    ['d74', '炎晶骰子', 850000],
    ['d75', '遠古遺物骰子', 12500000],
    ['d76', '帝王骰子', 31000000],
    ['d77', '鏡界骰子', 42000000],
    ['d78', '無聲骰子', 88000000],
    ['d79', '禁忌檔案骰子', 150000000],
    ['d80', '萬象骰子', 250000000],
    ['d81', '禁域骰子', 400000000]
  ];
  for (const [id, name, denominator] of diceEntries) {
    assert.ok(catalogMigration.includes(`('${id}', '${name}', ${denominator}, null)`), `${id} catalog row must match frontend data`);
  }
  assert.match(catalogMigration, /on conflict \(dice_id\) do update/);
});
