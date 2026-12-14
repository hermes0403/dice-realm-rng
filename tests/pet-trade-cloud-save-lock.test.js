import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';

const migration = await readFile(
  new URL('../docs/migrations/20261214100000_t0248_defer_pet_equipment_sync_during_trade.sql', import.meta.url),
  'utf8'
);
const cloudSave = await readFile(
  new URL('../services/cloud-save.js', import.meta.url),
  'utf8'
);

test('active trade defers only equipment and returns the authoritative server value', () => {
  assert.ok(migration.includes("s.status='active'"));
  assert.ok(migration.includes('s.expires_at > clock_timestamp()'));
  assert.ok(migration.includes('s.participant_a=v_user_id or s.participant_b=v_user_id'));
  assert.ok(migration.includes("v_safe_patch := v_safe_patch - 'equippedPetUids'"));
  assert.ok(migration.includes("v_trade_active := true"));
  assert.ok(migration.includes("''pet_equipment_deferred'',v_trade_active"));
  assert.ok(migration.includes("''equipped_pet_uids'',coalesce(v_saved_data->''''equippedPetUids''''"));
  assert.ok(migration.includes('from public.game_saves where user_id=v_user_id for update'));
});

test('client reconciles deferred equipment instead of marking a rejected change as synced', () => {
  assert.ok(cloudSave.includes('syncResult.pet_equipment_deferred === true'));
  assert.ok(cloudSave.includes('Array.isArray(syncResult.equipped_pet_uids)'));
  assert.ok(cloudSave.includes('valuesEqual(S.equippedPetUids, requestedEquipment)'));
  assert.ok(cloudSave.includes('payload.equippedPetUids = authoritativeEquipment'));
});

test('migration preserves auth, grants, and existing trade protection', () => {
  const upper = migration.toUpperCase();
  assert.ok(!upper.includes('DROP TRIGGER'));
  assert.ok(!upper.includes('DISABLE TRIGGER'));
  assert.ok(!upper.includes('DROP POLICY'));
  assert.ok(!upper.includes('GRANT '));
  assert.ok(!upper.includes('REVOKE '));
  assert.ok(!upper.includes('ALTER ROLE'));
  assert.ok(!migration.includes('auth.uid('));
  assert.ok(migration.includes('-- grants, SECURITY DEFINER, search_path, optimistic concurrency and profile writes'));
  assert.ok(migration.toUpperCase().includes("RAISE EXCEPTION 'T-0248 EXPECTED SYNC_PLAYER_GAME_SAVE_DELTA BLOCKS WERE NOT FOUND; NO CHANGES APPLIED'"));
});
