import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';

test('rare-dice roll submissions share the active competition row lock', async () => {
  const migration = await readFile(new URL('../docs/migrations/20261209055600_t0233_reduce_roll_competition_lock_contention.sql', import.meta.url), 'utf8');
  assert.match(migration, /LIMIT 1\s+FOR SHARE/i);
  assert.doesNotMatch(migration, /LIMIT 1\s+FOR UPDATE/i);
  assert.match(migration, /ON CONFLICT\(event_id, user_id, roll_request_id\) DO NOTHING/i);
});
