import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';

const migration = await readFile(
  new URL('../docs/migrations/20261213100000_t0248_daily_login_bonus_heartbeat_lock.sql', import.meta.url),
  'utf8'
);

test('daily login bonus exits before aggregate scans and guild lock after it was awarded', () => {
  const fn = migration.split('CREATE OR REPLACE FUNCTION private.award_guild_daily_login_bonus')[1];
  const firstAwardCheck = fn.indexOf('IF EXISTS');
  const firstAggregate = fn.indexOf('SELECT count(*)::integer');
  const guildLock = fn.indexOf('FROM public.guilds WHERE id = p_guild_id FOR UPDATE');
  const secondAwardCheck = fn.indexOf('IF EXISTS', firstAwardCheck + 1);
  const secondAggregate = fn.indexOf('SELECT count(*)::integer', firstAggregate + 1);
  assert.ok(firstAwardCheck >= 0);
  assert.ok(firstAwardCheck < firstAggregate, 'already-awarded days must return before aggregate scans');
  assert.ok(guildLock > firstAggregate, 'guild row lock must follow threshold check');
  assert.ok(secondAwardCheck > guildLock, 'concurrent award must be rechecked after lock');
  assert.ok(secondAwardCheck < secondAggregate, 'losing concurrent heartbeat must return before rescanning');
});

test('daily login bonus remains idempotent under concurrent attempts', () => {
  assert.match(migration, /ON CONFLICT\s*\(guild_id, task_date\) DO NOTHING/i);
  assert.match(migration, /private\.add_guild_xp_with_ledger\(/);
});
