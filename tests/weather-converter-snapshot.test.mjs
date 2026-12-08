import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';

const read = path => readFile(new URL(path, import.meta.url), 'utf8');
const [migration, weather, script, worker] = await Promise.all([
  read('../docs/migrations/20261208141000_t0241_weather_converter_snapshot.sql'),
  read('../systems/weather.js'),
  read('../script.js'),
  read('../sw.js')
]);

test('weather converter returns the exact committed save snapshot and version', () => {
  assert.match(migration, /UPDATE public\.game_saves[\s\S]*RETURNING save_data,updated_at INTO v_save,v_save_updated_at/i);
  assert.match(migration, /'save_data', v_save/i);
  assert.match(migration, /'save_updated_at', v_save_updated_at/i);
  assert.match(migration, /FOR UPDATE/i);
});

test('weather converter checks pending cloud writes and adopts the server snapshot', () => {
  const start = weather.indexOf('async function convertWeather');
  const end = weather.indexOf("document.addEventListener('click',e=>{if(e.target.closest('#weatherConvertBtn'))", start);
  const handler = weather.slice(start, end);
  assert.match(handler, /const flushed=await flushCloudSave\(\)/);
  assert.match(handler, /if\(flushed!==true\)/);
  assert.match(handler, /adoptServerRoll\(data\.save_data,data\.save_updated_at\)/);
  assert.doesNotMatch(handler, /getState\(\)\.weatherConvertAt\s*=/);
  assert.doesNotMatch(handler, /\bsave\(\)/);
});

test('weather system receives the authoritative snapshot adopter and is cache-busted', () => {
  assert.match(script, /systems\/weather\.js\?v=20261208-t0242-weather-snapshot/);
  assert.match(script, /adoptServerRoll:\s*\(saveData, updatedAt\)\s*=>\s*cloudSaveService\?\.adoptServerRoll/);
  assert.match(worker, /systems\/weather\.js\?v=20261208-t0242-weather-snapshot/);
  assert.match(worker, /CACHE_NAME = 'dice-realm-shell-v3\.56'/);
});
