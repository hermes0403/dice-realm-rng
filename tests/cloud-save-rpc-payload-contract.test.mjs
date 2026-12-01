import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';

const [cloudSave, migrationSql] = await Promise.all([
  readFile(new URL('../services/cloud-save.js', import.meta.url), 'utf8'),
  readFile(new URL('../docs/database-migrations/20261201_t0177_allow_roll_history_save_field.sql', import.meta.url), 'utf8')
]);

function savePayloadKeys() {
  const start = cloudSave.indexOf('function savePayload()');
  const end = cloudSave.indexOf('\n  function achievementStats()', start);
  assert.ok(start >= 0 && end > start, 'savePayload function exists');
  return [...cloudSave.slice(start, end).matchAll(/^\s{6}([A-Za-z][A-Za-z0-9_]*):/gm)]
    .map(match => match[1]);
}

function rpcSaveAllowlist() {
  const match = migrationSql.match(/where key not in \(([\s\S]*?)\)\s*\)/);
  assert.ok(match, 'RPC save-patch allowlist exists');
  return [...match[1].matchAll(/'([^']+)'/g)].map(match => match[1]);
}

test('every field emitted by savePayload is accepted by the cloud-save RPC', () => {
  const payloadKeys = savePayloadKeys();
  const allowedKeys = rpcSaveAllowlist();
  const unsupported = payloadKeys.filter(key => !allowedKeys.includes(key));

  assert.ok(payloadKeys.includes('rollHistory'), 'rollHistory remains part of the current client payload');
  assert.deepEqual(unsupported, [], 'client payload must not contain fields rejected by the RPC');
});

test('RPC migration preserves authenticated, fixed-search-path security', () => {
  assert.match(migrationSql, /SECURITY DEFINER/);
  assert.match(migrationSql, /SET search_path TO 'public', 'pg_temp'/);
  assert.match(migrationSql, /auth\.uid\(\)/);
  assert.match(migrationSql, /Authentication required/);
  assert.match(migrationSql, /pg_column_size\(p_save_patch\) > 2097152/);
});

test('RPC migration retains optimistic concurrency and shallow delta merge protections', () => {
  assert.match(migrationSql, /from public\.game_saves where user_id = v_user_id for update/i);
  assert.match(migrationSql, /v_current_updated_at is distinct from p_expected_updated_at/);
  assert.match(migrationSql, /coalesce\(v_current_save, '\{\}'::jsonb\) \|\| p_save_patch/);
  assert.match(migrationSql, /return jsonb_build_object\('ok', false, 'conflict', true/);
});
