import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';

const read = path => readFile(new URL(path, import.meta.url), 'utf8');
const [migration, rollUI, cloudSave, potionUI, guildUI] = await Promise.all([
  read('../docs/migrations/20261206200000_t0006_server_authoritative_roll.sql'),
  read('../systems/dice.js'),
  read('../services/cloud-save.js'),
  read('../ui/potions.js'),
  read('../ui/guild-competition.js')
]);

test('雲端擲骰 RPC 僅接受請求識別碼與已鎖定裝置，不接受客戶端骰子或機率', () => {
  assert.match(migration, /create or replace function public\.roll_dice\(p_request_id uuid,p_device_id text\)/);
  assert.match(migration, /auth\.uid\(\)/);
  assert.match(migration, /account_device_locks[\s\S]*?heartbeat_at>clock_timestamp\(\)-interval '45 seconds'/);
  assert.doesNotMatch(migration, /create or replace function public\.roll_dice\([^)]*p_dice_id/);
  assert.doesNotMatch(migration, /create or replace function public\.roll_dice\([^)]*p_denominator/);
});

test('伺服器使用 CSPRNG、拒絕取樣避免 modulo bias，並以 request UUID 防重複', () => {
  assert.match(migration, /extensions\.gen_random_bytes\(7\)/);
  assert.match(migration, /v_limit := floor\(72057594037927936::numeric \/ p_upper\) \* p_upper/);
  assert.match(migration, /primary key\(user_id,request_id\)/);
  assert.match(migration, /select result,device_id into v_existing,v_existing_device[\s\S]*?from private\.player_roll_requests/);
  assert.match(migration, /roll_request_parameter_mismatch/);
  assert.match(migration, /insert into private\.player_roll_requests\(user_id,request_id,device_id,result,created_at\)/);
});

test('擲骰結果、背包、首次發現、統計、藥水與寵物技能扣除在同一交易內完成', () => {
  for (const fragment of [
    'update public.game_saves set save_data=v_next,updated_at=v_updated',
    'update private.player_roll_authority set trusted_roll_count=trusted_roll_count+1',
    'update private.player_heaven_potion_effects set remaining_rolls=v_charge-1',
    'v_next:=jsonb_set(v_next,\'{first}\',v_first,true)',
    'v_next:=jsonb_set(v_next,\'{rollCounts}\',v_counts,true)',
    'v_next:=jsonb_set(v_next,\'{petSkillLuckCharges}\',to_jsonb(v_charge),true)',
    'private.guild_competition_record_dice_roll(v_uid,p_request_id,v_dice_id,v_heaven_mode)'
  ]) assert.ok(migration.includes(fragment), 'missing: ' + fragment);
});

test('擲骰機率由伺服器資料計算手套、全服運氣、寵物、天氣與天堂藥水', () => {
  assert.match(migration, /from public\.realm_global_boost/);
  assert.match(migration, /from public\.realm_weather_state/);
  assert.match(migration, /from public\.player_weather_overrides/);
  assert.match(migration, /private\.pet_weight_skill_multiplier/);
  assert.match(migration, /private\.player_timed_potion_effects/);
  assert.match(migration, /private\.player_heaven_potion_effects/);
  assert.match(migration, /private\.pet_fusion_dice_catalog/);
  assert.match(migration, /glitch_bonus boolean not null default false/);
});

test('雲端藥水合成、使用與狀態同步都由伺服器驗證', () => {
  assert.match(migration, /create or replace function public\.craft_player_potion/);
  assert.match(migration, /create or replace function public\.use_player_potion/);
  assert.match(migration, /create or replace function public\.get_player_potion_state/);
  assert.match(potionUI, /supabaseClient\.rpc\('craft_player_potion'/);
  assert.match(potionUI, /'use_heaven_potion' : 'use_player_potion'/);
  assert.match(potionUI, /'use_heaven_potion'/);
  assert.match(potionUI, /supabaseClient\.rpc\('get_player_potion_state'/);
});

test('雲端擲骰分支不在前端抽選，並以伺服器回傳存檔更新雲端版本基準', () => {
  assert.match(rollUI, /supabaseClient\.rpc\('roll_dice'/);
  assert.match(rollUI, /pendingCloudRollRequest = Promise\.resolve\(supabaseClient\.rpc\('roll_dice'/);
  assert.match(rollUI, /cloudRollRequest = withTimeout\(pendingCloudRollRequest/);
  assert.match(rollUI, /if \(cloudRoll\) \{ await processCloudRoll\(currentRollSequence, cloudRollRequest\); return; \}/);
  assert.match(rollUI, /const deviceId = getDeviceLockId\(\)/);\n  assert.match(rollUI, /p_device_id: deviceId/);
  assert.match(cloudSave, /function adoptServerRoll\(saveData, updatedAt\)/);
  assert.match(cloudSave, /lastSyncedPayload = clonePayload\(snapshot\)/);
});

test('雲端存檔不能由客戶端覆寫擲骰、貨幣、寵物、藥水與技能狀態', () => {
  const delta = migration.split('create or replace function public.sync_player_game_save_delta')[1] || '';
  const safe = delta.split('v_safe_patch:=p_save_patch-array[')[1]?.split(']::text[];')[0] || '';
  for (const key of ['rolls','bag','first','rollCounts','rollHistory','coins','gloves','pets','petSkillLuckBonus','potions','moneyPotionRemainder']) {
    assert.ok(safe.includes("'" + key + "'"), 'client patch can still change ' + key);
  }
  assert.match(migration, /revoke all on function public\.sync_player_game_save\(timestamptz,jsonb,jsonb\) from public,anon,authenticated/);
});

test('公會競賽頁不再掛載融合機', () => {
  assert.doesNotMatch(guildUI, /guildCompetitionFusionMount|mountFusionMachine|restoreFusionMachine/);
});

test('藥水交易後的存檔快照使用最新資料庫狀態', () => {
  assert.match(migration, /create or replace function private\.refresh_player_potion_save\([\s\S]*?language plpgsql\s+volatile/i);
  assert.match(migration, /create or replace function public\.get_player_potion_state\(\)[\s\S]*?language plpgsql\s+volatile/i);
  assert.match(migration, /update private\.player_potion_inventory set quantity=quantity-1[\s\S]*?refresh_player_potion_save/);
  assert.match(migration, /update private\.player_heaven_potion_inventory set quantity=quantity-1[\s\S]*?refresh_player_potion_save/);
});


test('擲骰 RPC 超時後重試會沿用同一個請求 Promise 與 UUID，避免並發請求堆積', () => {
  assert.match(rollUI, /let pendingCloudRollRequest = null/);
  assert.match(rollUI, /if \(!pendingCloudRollRequest\)/);
  assert.match(rollUI, /withTimeout\(pendingCloudRollRequest, 30000, '伺服器擲骰'\)/);
  assert.match(rollUI, /pendingCloudRollOwner !== requestOwner/);
});

test('擲骰防重複紀錄只保存結果 metadata，並定期壓縮舊快照與清理過期 UUID', async () => {
  const ledger = await read('../docs/migrations/20261215062500_t0250_compact_roll_request_ledger.sql');
  assert.match(ledger, /values\(v_uid,p_request_id,p_device_id,v_result - 'save_data',v_now\)/);
  assert.match(ledger, /result \? 'save_data'/);
  assert.match(ledger, /cron\.schedule\([\s\S]*?'player-roll-request-compact'/);
  assert.match(ledger, /cron\.schedule\([\s\S]*?'player-roll-request-expire'/);
  assert.match(ledger, /interval '7 days'/);
  assert.match(ledger, /return v_existing \|\| jsonb_build_object\('duplicate',true,'save_data',v_save,'updated_at',v_updated\)/);
});
