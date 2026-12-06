import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';

const sql = await readFile(
  new URL('../docs/migrations/20261206200000_t0006_server_authoritative_roll.sql', import.meta.url),
  'utf8'
);
const authoritySql = await readFile(
  new URL('../docs/migrations/20261206180000_t0006_save_authority_boundary.sql', import.meta.url),
  'utf8'
);

test('T-0006 creates private server-only roll authority metadata', () => {
  assert.match(authoritySql, /create table if not exists private\.player_roll_authority/i);
  assert.match(authoritySql, /legacy_bootstrap boolean not null default false/i);
  assert.match(authoritySql, /alter table private\.player_roll_authority enable row level security/i);
  assert.match(authoritySql, /revoke all on table private\.player_roll_authority from public,\\s*anon,\\s*authenticated/i);
});

test('existing cloud saves cannot overwrite roll outcomes or probability-affecting state', () => {
  const safe = sql.split('v_safe_patch:=p_save_patch-array[')[1]?.split(']::text[];')[0] || '';
  for (const field of ['bag','rolls','first','rollCounts','coins','gloves','potions','pets','best','petSkillLuckBonus','moneyPotionRemainder']) {
    assert.ok(safe.includes("'" + field + "'"), 'client can still patch ' + field);
  }
  assert.match(sql, /v_next_save:=coalesce\(v_current_save,'\{\}'::jsonb\)\|\|v_safe_patch/i);
  assert.doesNotMatch(sql, /v_next_save:=coalesce\(v_current_save,'\{\}'::jsonb\)\|\|p_save_patch/i);
});

test('new accounts receive a clean server-issued baseline, never a client-imported dice inventory', () => {
  assert.match(sql, /insert into private\.player_roll_authority\(user_id,legacy_bootstrap\)\s+values\(v_user_id,true\)/i);
  assert.match(sql, /v_next_save:=jsonb_build_object\([\s\S]*?'bag','\{\}'::jsonb[\s\S]*?'rolls',0[\s\S]*?'coins',0/);
  assert.match(sql, /v_safe_patch-array\['equipped','equippedPetUids'\]/);
  assert.doesNotMatch(sql, /v_next_save:=p_save_patch/);
});

test('client glove and pet selections are restricted to owned items', () => {
  assert.match(sql, /v_current_save->'gloves'->>\(v_safe_patch->>'equipped'\)/i);
  assert.match(sql, /jsonb_array_length\(v_safe_patch->'equippedPetUids'\)>3/i);
  assert.match(sql, /jsonb_array_elements\(coalesce\(v_current_save->'pets','\[\]'::jsonb\)\)/i);
});

test('profile roll and rarity metrics are derived from the saved server snapshot', () => {
  assert.match(sql, /jsonb_object_keys\(coalesce\(v_saved_data->'first','\{\}'::jsonb\)\)/i);
  assert.match(sql, /v_saved_data->'best'->>'den'/i);
  assert.doesNotMatch(sql, /greatest\(0,coalesce\(nullif\(p_profile->>'unique_dice'/i);
  assert.doesNotMatch(sql, /greatest\(0,coalesce\(nullif\(p_profile->>'rarest_den'/i);
});

test('save RPC keeps authentication, fixed search path, and optimistic locking', () => {
  assert.match(sql, /security definer/i);
  assert.match(sql, /set search_path to 'public','pg_temp'/i);
  assert.match(sql, /auth\.uid\(\)/i);
  assert.match(sql, /from public\.game_saves where user_id=v_user_id for update/i);
  assert.match(sql, /v_current_updated_at is distinct from p_expected_updated_at/i);
});
