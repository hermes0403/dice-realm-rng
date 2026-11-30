import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { createLeaderboardSystem } from '../systems/leaderboards.js';

const read = path => readFileSync(new URL(path, import.meta.url), 'utf8');

function mockDocument() {
  const elements = Object.fromEntries(['localRank', 'rareRank', 'moneyRank', 'myRankStrip'].map(id => [id, {
    innerHTML: '',
    querySelectorAll() { return []; }
  }]));
  globalThis.document = { getElementById: id => elements[id] || null };
  return elements;
}

test('leaderboards use one bounded server snapshot instead of downloading 1000 profiles', async () => {
  const elements = mockDocument();
  let calls = 0;
  const snapshot = {
    roll: [{ username: 'A', total_rolls: 900, unique_dice: 12 }],
    rare: [{ username: 'B', total_rolls: 100, rarest_den: 999999 }],
    income: [{ username: 'C', total_rolls: 200, pet_income_per_second: 1234 }],
    my_rank: { roll_rank: 2, rare_rank: 3, income_rank: 4 }
  };
  const system = createLeaderboardSystem({
    supabaseClient: { async rpc(name) {
      assert.equal(name, 'get_player_leaderboard_snapshot');
      calls++;
      return { data: snapshot, error: null };
    } },
    getCurrentUser: () => ({ id: 'me' }),
    escapeHTML: value => String(value),
    format: value => String(value),
    compactNum: value => String(value)
  });

  await system.refreshLeaderboards();
  await system.refreshLeaderboards();

  assert.equal(calls, 1, '30 秒快取期間只應查詢一次');
  assert.match(elements.localRank.innerHTML, /900 次/);
  assert.match(elements.rareRank.innerHTML, /1\/999999/);
  assert.match(elements.moneyRank.innerHTML, /1234\$\/s/);
  assert.match(elements.myRankStrip.innerHTML, /第 4 名/);
});

test('manual refresh bypasses the short cache', async () => {
  mockDocument();
  let calls = 0;
  const system = createLeaderboardSystem({
    supabaseClient: { async rpc() { calls++; return { data: { roll: [], rare: [], income: [], my_rank: null }, error: null }; } },
    getCurrentUser: () => null,
    escapeHTML: value => String(value),
    format: value => String(value),
    compactNum: value => String(value)
  });
  await system.refreshLeaderboards();
  await system.refreshLeaderboards(true);
  assert.equal(calls, 2);
});

test('database migration uses stable ordering and indexes for each leaderboard', () => {
  const sql = read('../supabase/migrations/20261130093636_leaderboard_snapshot_and_indexes.sql');
  assert.match(sql, /player_profiles_roll_leaderboard_idx/);
  assert.match(sql, /player_profiles_rare_leaderboard_idx/);
  assert.match(sql, /player_profiles_income_leaderboard_idx/);
  assert.match(sql, /limit 10/);
  assert.match(sql, /security invoker/i);
  assert.match(sql, /auth\.uid\(\)/);
  const source = read('../systems/leaderboards.js');
  assert.match(source, /rpc\('get_player_leaderboard_snapshot'\)/);
  assert.doesNotMatch(source, /limit\(1000\)/);
});
