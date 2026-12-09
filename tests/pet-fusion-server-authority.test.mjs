import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';

const read = path => readFile(new URL(path, import.meta.url), 'utf8');
const fusionRetryMigration = await read('../docs/migrations/20261208062000_t0231_pet_fusion_retry_latest_snapshot.sql');
const [pets, script, announcements, migration, catalogMigration, catalogRestoreMigration, saveAllowlistMigration, dice, eternal, petData, indexHtml, serviceWorker] = await Promise.all([
  read('../systems/pets.js'),
  read('../script.js'),
  read('../systems/global-announcements.js'),
  read('../docs/migrations/20261129160000_guild_weight_competition.sql'),
  read('../docs/migrations/20261202060000_t0194_fusion_dice_catalog_d73_d81.sql'),
  read('../docs/migrations/20261203060000_t0194_restore_christmas_fusion_dice_catalog.sql'),
  read('../docs/migrations/20261203080000_t0195_allow_event_egg_save_fields.sql'),
  read('../data/dice.js'),
  read('../data/eternal-update.js'),
  read('../data/pets.js'),
  read('../index.html'),
  read('../sw.js')
]);

test('無效融合選擇仍可點擊並顯示具體驗證原因', () => {
  const start = pets.indexOf('function updatePetDicePreview');
  const end = pets.indexOf('function onPetDiceSelectionChange', start);
  const preview = pets.slice(start, end);
  assert.match(preview, /button\.disabled = petFusionBusy/);
  assert.match(preview, /aria-disabled/);
  const craftStart = pets.indexOf('async function craftPetFromDice');
  const craftEnd = pets.indexOf('let petSystemUISetup', craftStart);
  const craft = pets.slice(craftStart, craftEnd);
  assert.match(craft, /骰子種類、未鎖定持有數量或 1,000 倍比例限制不符合/);
  assert.match(craft, /寵物背包已滿（20\/20），請先出售寵物/);
});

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
  assert.match(fusion, /pendingPetFusionHydration/);
  assert.match(fusion, /pending\?\.requestId === requestId/);
  assert.match(fusion, /for \(let attempt = 0; attempt < 2; attempt\+\+\)/);
  assert.match(fusion, /setTimeout\(resolve, 650\)/);
  assert.ok(fusion.indexOf('pending?.requestId === requestId') < fusion.indexOf('await cloudSaveService?.flushCloudSave?.()'));
  assert.ok(fusion.indexOf('await cloudSaveService.loadCloudSave(') < fusion.indexOf('return data;'));
  assert.match(fusion, /request ID remains idempotent if the RPC response itself was lost/);
  assert.match(fusion, /不會重複消耗骰子/);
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

test('server fusion catalog stays in sync with every frontend dice entry', () => {
  const frontendEntries = [...(dice + '\n' + eternal).matchAll(/\{\s*id:\s*'([^']+)',\s*name:\s*'([^']+)',\s*den:\s*(\d+)([^}]*)\}/g)];
  const frontend = frontendEntries.map(([, id, name, denominator, rest]) => ({
    id, name, denominator: Number(denominator),
    weatherKey: rest.match(/weather:\s*'([^']+)'/)?.[1] ?? null
  }));
  const catalogSql = migration + '\n' + catalogMigration;
  const catalog = new Map([...catalogSql.matchAll(/\('([^']+)',\s*'([^']+)',\s*(\d+),\s*(null|'[^']+')\)/g)]
    .map(([, id, name, denominator, weather]) => [id, {
      name, denominator: Number(denominator),
      weatherKey: weather === 'null' ? null : weather.slice(1, -1)
    }]));
  assert.equal(frontend.length, 87, 'expected 87 frontend dice entries');
  for (const entry of frontend) {
    assert.deepEqual(catalog.get(entry.id), {
      name: entry.name, denominator: entry.denominator, weatherKey: entry.weatherKey
    }, entry.id + ' must have an exact server fusion catalog row');
  }
  assert.equal(catalog.size, 87, 'server catalog migrations must not contain missing or duplicate dice IDs');
});

test('HTML and service-worker shell cache the current pet fusion entry points', () => {
  const scriptEntry = 'script.js?v=20261209-t0247-sale-fusion-progress';
  const petEntry = 'systems/pets.js?v=20261209-t0247-fusion-progress';
  assert.ok(indexHtml.includes(scriptEntry));
  assert.ok(serviceWorker.includes('./' + scriptEntry));
  assert.ok(script.includes(petEntry));
  assert.ok(serviceWorker.includes('./' + petEntry));
  assert.ok(serviceWorker.includes('./data/pets.js?v=20261206-t0218-fusion-30-zones'));
  assert.ok(serviceWorker.includes('./services/cloud-save.js?v=20261209-t0233-coin-delta-merge'));
  assert.doesNotMatch(indexHtml + serviceWorker, /20261201-t0174-fusion-preflight-sync/);
});
test('fusion consumes only unlocked dice and handles same-ID pairs atomically', () => {
  const start = migration.indexOf('create or replace function private.perform_pet_fusion');
  const end = migration.indexOf('create or replace function public.perform_pet_fusion', start);
  const fusion = migration.slice(start, end);
  assert.ok(start >= 0 && end > start);
  assert.match(fusion, /v_dice_ids text\[\] := array\[p_dice_id_a,p_dice_id_b\]/);
  assert.match(fusion, /foreach v_dice_id in array v_dice_ids loop/);
  assert.match(fusion, /v_count-cardinality\(v_locked_indexes\)<1/);
  assert.match(fusion, /v_remove_index:=v_count-1/);
  assert.match(fusion, /while v_remove_index>=0 and coalesce\(v_remove_index=any\(v_locked_indexes\),false\) loop/);
  assert.match(fusion, /split_part\(x.lock_key,':',1\)=v_dice_id/);
  assert.ok(fusion.indexOf('if v_count-cardinality(v_locked_indexes)<1 then') < fusion.indexOf('insert into public.pet_fusion_logs('), 'both selected dice must validate before any fusion log or asset write');
  assert.match(fusion, /where user_id=v_uid and request_id=p_request_id/);
  assert.match(fusion, /return v_existing_result \|\| jsonb_build_object\('already_processed',true\)/);
  assert.match(fusion, /select save_data into v_save[\s\S]*?where user_id=v_uid[\s\S]*?for update/);
});

test('live follow-up migration restores all six Christmas dice to the server fusion catalog', () => {
  for (const [id, name, den] of [
    ['xmas1', '雪花骰子', 1237],
    ['xmas2', '聖誕鈴鐺骰子', 8763],
    ['xmas3', '糖果手杖骰子', 34817],
    ['xmas4', '聖誕樹骰子', 147293],
    ['xmas5', '馴鹿骰子', 983621],
    ['xmas6', '聖誕奇蹟骰子', 10384729]
  ]) {
    assert.match(catalogRestoreMigration, new RegExp("\\('" + id + "',\\s*'" + name + "',\\s*" + den + ",\\s*null\\)"));
  }
});


test('cloud save allowlist accepts event-egg fields serialized by the client', () => {
  assert.match(saveAllowlistMigration, /giftCoins/);
  assert.match(saveAllowlistMigration, /purchasedEventEggs/);
  assert.match(saveAllowlistMigration, /sync_player_game_save_delta/);
});


test('融合機只顯示最新十筆個人合成紀錄，並依稀有度套用獨立底色', () => {
  const historyStart = indexHtml.indexOf('id="petFusionHistoryList"');
  const petBackpackStart = indexHtml.indexOf('id="petInventoryGrid"');
  assert.ok(historyStart > indexHtml.indexOf('id="petDiceCraftBtn"'));
  assert.ok(historyStart < petBackpackStart);
  assert.match(script, /from\('pet_fusion_logs'\)[\s\S]*?\.eq\('user_id', user\.id\)[\s\S]*?\.order\('created_at', \{ ascending: false \}\)[\s\S]*?\.limit\(10\)/);
  assert.match(pets, /rows\.slice\(0, 10\)/);
  for (const rarity of ['common', 'rare', 'legendary', 'mythic', 'secret']) {
    assert.match(pets, new RegExp("rarity-" + rarity));
  }
});


test('fusion retries return and hydrate the latest cloud snapshot without replaying the fusion', () => {
  assert.match(fusionRetryMigration, /select save_data, updated_at into v_save, v_updated_at/i);
  assert.match(fusionRetryMigration, /'save_data',v_save,'updated_at',v_updated_at/i);
  assert.ok(fusionRetryMigration.includes("v_new_retry text :="));
  assert.ok(fusionRetryMigration.includes("'save_data',v_save,'updated_at',v_updated_at"));
  assert.match(script, /let useLatestCloudSnapshot = false/);
  assert.match(script, /if \(!useLatestCloudSnapshot && data\.save_data && cloudSaveService\?\.loadCloudSave\)/);
});


test('融合前暫停自動擲骰並等待目前抽骰完成，避免爭用同一筆雲端存檔', () => {
  const craftStart = pets.indexOf('async function craftPetFromDice()');
  const craftEnd = pets.indexOf('let petSystemUISetup', craftStart);
  const craft = pets.slice(craftStart, craftEnd);
  const stopIndex = craft.indexOf('stopDiceAutoRoll();');
  const waitIndex = craft.indexOf('while (isDiceRollInProgress()');
  const fusionIndex = craft.indexOf('performPetFusion({');
  assert.ok(stopIndex >= 0 && waitIndex > stopIndex && fusionIndex > waitIndex);
  assert.match(craft, /等待擲骰結束/);
  assert.match(craft, /Date\.now\(\) \+ 12000/);
  assert.match(script, /stopDiceAutoRoll: \(\) => stopDiceAutoRoll\(\)/);
  assert.match(script, /isDiceRollInProgress: \(\) => isDiceRollInProgress\(\)/);
  assert.match(script, /stopDiceAutoRoll = stopAuto/);
  assert.match(script, /isDiceRollInProgress = isRolling/);
});

test('融合流程會顯示同步、交易及背包更新階段，預同步失敗不會保留舊骰子選擇', () => {
  const craftStart = pets.indexOf('async function craftPetFromDice()');
  const craftEnd = pets.indexOf('let petSystemUISetup', craftStart);
  const craft = pets.slice(craftStart, craftEnd);
  const fusionStart = script.indexOf('performPetFusion: async');
  const fusionEnd = script.indexOf('loadPetFusionHistory:', fusionStart);
  const fusion = script.slice(fusionStart, fusionEnd);
  assert.match(craft, /onProgress: message =>/);
  assert.match(fusion, /onProgress\('同步存檔…'\)/);
  assert.match(fusion, /onProgress\('執行合成…'\)/);
  assert.match(fusion, /onProgress\('更新背包…'\)/);
  assert.match(fusion, /error\.code = 'CLOUD_SAVE_NOT_SYNCED'/);
  assert.match(craft, /if \(error\?\.code\) pendingPetFusionRequest = null/);
});
