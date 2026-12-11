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

test('shared and personal weather use Realtime with a slower recovery poll', () => {
  const source = read('../systems/weather.js');
  assert.match(source, /setupServerWeatherSubscription/);
  assert.match(source, /setupPlayerWeatherSubscription/);
  assert.match(source, /postgres_changes/);
  assert.match(source, /refreshServerWeather\(false\);refreshPlayerWeatherOverride\(false\)\},60000,'weather-refresh'/);
  assert.doesNotMatch(source, /refreshPlayerWeatherOverride\(false\)\},20000,'weather-refresh'/);
});

test('database read failures use capped exponential backoff', () => {
  const weather = read('../systems/weather.js');
  const boost = read('../systems/global-boost.js');
  assert.match(weather, /WEATHER_RETRY_BASE_MS=60000,WEATHER_RETRY_MAX_MS=300000/);
  assert.match(weather, /Date.now\(\)<nextServerWeatherRetryAt/);
  assert.match(weather, /Date.now\(\)<nextPlayerWeatherRetryAt/);
  assert.match(weather, /Math.min\(serverWeatherRetryDelay\*2,WEATHER_RETRY_MAX_MS\)/);
  assert.match(weather, /Math.min\(playerWeatherRetryDelay\*2,WEATHER_RETRY_MAX_MS\)/);
  assert.match(boost, /RETRY_BASE_MS = 60000/);
  assert.match(boost, /RETRY_MAX_MS = 300000/);
  assert.match(boost, /Date.now\(\) < nextRetryAt/);
  assert.match(boost, /Math.min\(retryDelayMs \* 2, RETRY_MAX_MS\)/);
});

test('modified modules are versioned consistently in app imports and service-worker shell', () => {
  const app = read('../script.js');
  const shell = read('../sw.js');
  for (const path of [
    'systems/leaderboards.js?v=20261130-t0182-leaderboard-snapshot',
    'systems/global-boost.js?v=20261207-t0229-smooth-roll',
    'systems/weather.js?v=20261206-t0217-weather-deposit-retry',
    'systems/coin-boost.js?v=20261209-t0246-player-multipliers'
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
