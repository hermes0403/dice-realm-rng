import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';

const migration = await readFile(new URL('../docs/migrations/20261209020500_t0244_roll_dice_lock_timeout.sql', import.meta.url), 'utf8');

test('roll_dice protects device ownership without blocking heartbeat updates', () => {
  assert.match(migration, /CREATE UNIQUE INDEX IF NOT EXISTS account_device_locks_user_device_key[\s\S]*?ON public\.account_device_locks\(user_id, device_id\)/i);
  const lockCheck = migration.match(/perform 1 from public\.account_device_locks([\s\S]*?)if not found then raise exception 'device_lock_expired'/i);
  assert.ok(lockCheck, 'device-lock validation block exists');
  assert.match(lockCheck[1], /heartbeat_at>clock_timestamp\(\)-interval '45 seconds'/i);
  assert.match(lockCheck[1], /for key share;/i);
  assert.doesNotMatch(lockCheck[1], /for update;/i);
});

test('Heaven Potion probability calibration remains finer than the final fixed-point weight scale', () => {
  assert.match(migration, /for v_index in 1\.\.48 loop/);
  assert.doesNotMatch(migration, /for v_index in 1\.\.80 loop/);
  assert.ok(2 ** -48 < 1e-12, '48 bisection steps are finer than the final 1e-12 weight precision');
  assert.match(migration, /1000000000000/);
});
