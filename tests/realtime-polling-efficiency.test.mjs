import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const read = path => readFileSync(new URL(path, import.meta.url), 'utf8');

test('global boost fallback polling is reduced while Realtime remains the immediate update path', () => {
  const source = read('../systems/global-boost.js');
  assert.match(source, /postgres_changes/);
  assert.match(source, /status === 'SUBSCRIBED'.*refreshGlobalBoost/s);
  assert.match(source, /setInterval\(refreshGlobalBoost, 60000, 'global-boost-refresh'\)/);
  assert.doesNotMatch(source, /setInterval\(refreshGlobalBoost, 10000/);
});

test('shared and personal weather Realtime and recovery reads only run after cloud session readiness', () => {
  const source = read('../systems/weather.js');
  assert.match(source, /setupServerWeatherSubscription/);
  assert.match(source, /setupPlayerWeatherSubscription/);
  assert.match(source, /postgres_changes/);
  assert.match(source, /function ensureCloudLifecycleListener/);
  assert.match(source, /function startCloudWeatherServices/);
  assert.match(source, /if\(!isCloudSessionReady\(\)\)return;/);
  assert.match(source, /void refreshServerWeather\(false\);void refreshPlayerWeatherOverride\(false\)/);
  assert.match(source, /60000,'weather-refresh'/);
  assert.doesNotMatch(source, /timerManager\.setInterval\(\(\)=>\{refreshServerWeather\(false\);refreshPlayerWeatherOverride\(false\)\},60000/);
});

test('modified modules are versioned consistently in app imports and service-worker shell', () => {
  const app = read('../script.js');
  const shell = read('../sw.js');
  for (const path of [
    'systems/leaderboards.js?v=20261130-t0182-leaderboard-snapshot',
    'systems/global-boost.js?v=20261130-t0182-realtime-polling-throttle',
    'systems/weather.js?v=20261130-t0182-realtime-polling-throttle',
    'systems/coin-boost.js?v=20261130-t0182-coin-boost-cache'
  ]) {
    assert.ok(app.includes(path), 'app import missing ' + path);
    assert.ok(shell.includes('./' + path), 'service worker cache missing ' + path);
  }
  assert.match(shell, /CACHE_NAME = 'dice-realm-shell-v\d+\.\d+'/);
});

test('coin boost status cache prevents repeated edge-function reads', () => {
  const client = read('../systems/coin-boost.js');
  assert.match(client, /activeCoinBoosts\.lastFetch < 30000/);
  const edge = read('../supabase/functions/dice-rng-admin/index.ts');
  assert.match(edge, /admin\.rpc\("get_coin_boost_status"/);
  assert.doesNotMatch(edge, /admin\.from\("admin_actions"\)\.select\("details,created_at"\).*limit\(500\)/s);
  const migration = read('../supabase/migrations/20261130094135_coin_boost_status_indexed_lookup.sql');
  assert.match(migration, /admin_actions_coin_boost_global_lookup_idx/);
  assert.match(migration, /admin_actions_coin_boost_personal_lookup_idx/);
  assert.match(migration, /grant execute on function public\.get_coin_boost_status\(uuid\) to service_role/i);
});
