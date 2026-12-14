import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';

const migration = await readFile(
  new URL('../docs/migrations/20261214100000_t0248_defer_pet_equipment_sync_during_trade.sql', import.meta.url),
  'utf8'
);

test('trade-safe cloud sync defers only pet equipment while an active trade exists', () => {
  assert.ok(migration.includes('public.sync_player_game_save_delta(timestamptz,jsonb,jsonb)'));
  assert.ok(migration.includes("s.status='active'"));
  assert.ok(migration.includes('s.expires_at > clock_timestamp()'));
  assert.ok(migration.includes('s.participant_a=v_user_id or s.participant_b=v_user_id'));
  assert.ok(migration.includes("v_safe_patch := v_safe_patch - 'equippedPetUids'"));
  assert.ok(migration.includes('from public.game_saves where user_id=v_user_id for update'));
});

test('migration leaves authentication, grants, and trade protection untouched', () => {
  assert.ok(!/DROP\\s+TRIGGER|DISABLE\\s+TRIGGER|DROP\\s+POLICY/i.test(migration));
  assert.ok(!/GRANT\\s+|REVOKE\\s+|ALTER\\s+ROLE|auth\\.uid\\s*\\(/i.test(migration));
  assert.ok(migration.includes('-- grants, SECURITY DEFINER, search_path, optimistic concurrency and profile writes'));
  assert.ok(migration.includes('-- remain unchanged.'));
  assert.ok(migration.includes("raise exception 'T-0248 expected sync_player_game_save_delta lock block was not found; no changes applied'"));
});
