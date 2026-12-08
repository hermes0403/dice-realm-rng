import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';

const migration = await readFile(new URL('../docs/migrations/20261206170000_t0009_heaven_potion_inventory_use.sql', import.meta.url), 'utf8');
const rollMigration = await readFile(new URL('../docs/migrations/20261206200000_t0006_server_authoritative_roll.sql', import.meta.url), 'utf8');
const ui = await readFile(new URL('../ui/potions.js', import.meta.url), 'utf8');

test('天堂藥水庫存由私有資料表保存並只做一次性舊資料回填', () => {
  assert.match(migration, /create table if not exists private\.player_heaven_potion_inventory/);
  assert.match(migration, /insert into private\.player_heaven_potion_inventory/);
  assert.match(migration, /on conflict\(user_id,potion_id\) do nothing/);
  assert.match(migration, /revoke all on table private\.player_heaven_potion_inventory from public,\s*anon,\s*authenticated/);
});

test('天堂藥水使用 RPC 由 auth.uid() 決定使用者並原子扣庫存與啟用效果', () => {
  assert.match(migration, /create or replace function public\.use_heaven_potion\(p_potion_id text\)/);
  assert.match(migration, /v_uid uuid := auth\.uid\(\)/);
  assert.match(migration, /for update/);
  assert.match(migration, /update private\.player_heaven_potion_inventory[\s\S]*?quantity=quantity-1/);
  assert.match(migration, /private\.activate_player_heaven_potion_effect\(\s*v_uid,p_potion_id,1/);
  assert.match(migration, /revoke all on function public\.use_heaven_potion\(text\) from public, anon, authenticated/);
  assert.match(migration, /revoke all on function public\.get_heaven_potion_state\(\) from public, anon, authenticated/);
  assert.match(migration, /grant execute on function public\.use_heaven_potion\(text\) to authenticated/);
  assert.doesNotMatch(migration, /public\.use_heaven_potion\(p_user_id/);
});

test('雲端天堂藥水使用只呼叫伺服器 RPC，不接受前端自報抽數', () => {
  assert.match(ui, /const rpcName = isHeavenPotion \? 'use_heaven_potion' : 'use_player_potion'/);
  assert.match(ui, /data\.save_data/);
  assert.match(rollMigration, /create or replace function public\.use_heaven_potion\(p_potion_id text\)/);
  assert.match(ui, /supabaseClient\.rpc\('craft_player_potion'/);
});

test('舊存檔回填只接受整數字串，避免錯誤 SQL 與異常庫存', () => {
  assert.match(migration, /item\.value ~ '\^\[0-9\]\{1,6\}\$'/);
  assert.match(migration, /least\(item\.value::integer,100000\)/);
  assert.doesNotMatch(migration, /item\.value ~ '\^\[0-9\]\+\)/);
  assert.match(migration, /private\.grant_player_heaven_potions/);
});

test('雲端藥水頁會從私有伺服器狀態同步庫存與剩餘抽數', () => {
  assert.match(ui, /supabaseClient\.rpc\('get_player_potion_state'/);
  assert.match(ui, /data\.save_data/);
  assert.match(ui, /refreshHeavenPotionState/);
});

test('雲端藥水合成與使用前先同步本機材料及庫存，避免伺服器讀到舊存檔', () => {
  assert.match(ui, /const flushed = await flushCloudSave\(\)/);
  assert.equal((ui.match(/const flushed = await flushCloudSave\(\)/g) || []).length, 2);
  assert.match(ui, /雲端存檔尚未同步完成，尚未消耗材料/);
  assert.match(ui, /雲端存檔尚未同步完成，尚未消耗藥水/);
});
