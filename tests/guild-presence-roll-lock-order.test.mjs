import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';

const migration = await readFile(
  new URL('../docs/migrations/20261208140000_t0242_presence_roll_lock_order.sql', import.meta.url),
  'utf8'
);

test('guild presence locks member progress before shared guild XP rows', () => {
  const presence = migration.split('CREATE OR REPLACE FUNCTION private.record_guild_presence')[1]
    .split('CREATE OR REPLACE FUNCTION private.award_guild_daily_login_bonus')[0];
  const progressLock = presence.indexOf('FOR UPDATE;');
  const guildXpLock = presence.indexOf('private.add_guild_xp_with_ledger');
  assert.ok(progressLock >= 0, 'member progress row must be locked');
  assert.ok(guildXpLock > progressLock, 'guild XP lock must follow member progress lock');
  assert.doesNotMatch(presence, /FROM public\.guilds[\s\S]*?FOR UPDATE/);
});

test('daily login bonus checks threshold before locking guild and rechecks after lock', () => {
  const bonus = migration.split('CREATE OR REPLACE FUNCTION private.award_guild_daily_login_bonus')[1];
  const firstCount = bonus.indexOf('SELECT count(*)::integer');
  const guildLock = bonus.indexOf('FROM public.guilds WHERE id = p_guild_id FOR UPDATE');
  const secondCount = bonus.indexOf('SELECT count(*)::integer', firstCount + 1);
  const bonusInsert = bonus.indexOf('INSERT INTO public.guild_daily_login_bonuses');
  assert.ok(firstCount >= 0);
  assert.ok(guildLock > firstCount);
  assert.ok(secondCount > guildLock);
  assert.ok(bonusInsert > secondCount);
});
