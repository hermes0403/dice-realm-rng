import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';

const migration = await readFile(
  new URL('../docs/migrations/20261214100000_t0248_defer_pet_equipment_sync_during_trade.sql', import.meta.url),
  'utf8'
);

test('trade-safe cloud sync defers only pet equipment while an active trade exists', () => {
  assert.match(migration, /public\\.sync_player_game_save_delta\\(timestamptz,jsonb,jsonb\\)/);
  assert.match(migration, /s\\.status\\s*=\\s*'active'/);
  assert.match(migration, /s\\.expires_at\\s*>\\s*clock_timestamp\\(\\)/);
  assert.match(migration, /s\\.participant_a\\s*=\\s*v_user_id\\s+or\\s+s\\.participant_b\\s*=\\s*v_user_id/);
  assert.match(migration, /v_safe_patch\\s*:=\\s*v_safe_patch\\s*-\\s*'equippedPetUids'/);
  assert.match(migration, /from public\\.game_saves where user_id=v_user_id for update/);
});

test('migration leaves authentication, grants, and trade protection untouched', () => {
  assert.doesNotMatch(migration, /DROP\\s+TRIGGER|DISABLE\\s+TRIGGER|DROP\\s+POLICY/i);
  assert.doesNotMatch(migration, /GRANT\\s+|REVOKE\\s+|ALTER\\s+ROLE|auth\\.uid\\s*\\(/i);
  assert.match(migration, /grants, SECURITY DEFINER, search_path, optimistic concurrency and profile writes\\s+--\\s+remain unchanged/i);
  assert.match(migration, /raise exception 'T-0248 expected sync_player_game_save_delta lock block was not found; no changes applied'/);
});
