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

test('modified modules are versioned consistently in app imports and service-worker shell', () => {
  const app = read('../script.js');
  const shell = read('../sw.js');
  for (const path of [
    'systems/leaderboards.js?v=20261130-t0182-leaderboard-snapshot',
    'systems/global-boost.js?v=20261130-t0182-realtime-polling-throttle',
    'systems/weather.js?v=20261130-t0182-realtime-polling-throttle'
  ]) {
    assert.ok(app.includes(path), 'app import missing ' + path);
    assert.ok(shell.includes('./' + path), 'service worker cache missing ' + path);
  }
  assert.match(shell, /CACHE_NAME = 'dice-realm-shell-v2\.80'/);
});
