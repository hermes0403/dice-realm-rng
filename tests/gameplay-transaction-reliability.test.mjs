import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';

const read = path => readFile(new URL(path, import.meta.url), 'utf8');

test('roll and sale timestamps are refreshed after acquiring the cloud-save lock', async () => {
  const migration = await read('../docs/migrations/20261209100000_t0243_gameplay_transaction_reliability.sql');
  assert.match(migration, /select save_data, updated_at into v_save, v_updated from public\.game_saves where user_id=v_uid for update/i);
  assert.match(migration, /v_now := clock_timestamp\(\);\s*v_local_date := \(v_now at time zone 'Asia\/Taipei'\)::date;\s*v_updated := v_now/i);
  assert.match(migration, /Refresh the timestamp after waiting for the authoritative save-row lock/i);
  assert.match(migration, /sell_owned_dice\(uuid,text,jsonb\)/);
});

test('duplicate roll requests return the latest locked save snapshot and version', async () => {
  const migration = await read('../docs/migrations/20261209100000_t0243_gameplay_transaction_reliability.sql');
  assert.match(migration, /duplicate',true,'save_data',v_save,'updated_at',v_updated/i);
  assert.match(migration, /select save_data, updated_at into v_save, v_updated/i);
});

test('fusion request fallback always creates a valid UUID for the server RPC', async () => {
  const pets = await read('../systems/pets.js');
  assert.match(pets, /function createPetFusionRequestId\(\)/);
  assert.match(pets, /xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx/);
  assert.match(pets, /requestId: globalThis\.crypto\?\.randomUUID\?\.\(\)\s*\|\| createPetFusionRequestId\(\)/);
  assert.doesNotMatch(pets, /fusion-' \+ Date\.now\(\)/);
});

test('event egg purchase and hatch are server-authoritative and preserve grant source', async () => {
  const pets = await read('../systems/pets.js');
  const migration = await read('../docs/migrations/20261209100000_t0243_gameplay_transaction_reliability.sql');
  assert.match(pets, /rpc\('purchase_event_egg'\)/);
  assert.match(pets, /rpc\('hatch_event_egg'\)/);
  assert.match(migration, /v_purchased\s*>0/);
  assert.match(migration, /v_granted\\s*>\\s*0/);
  assert.match(migration, /adminGrantApplied/);
  assert.doesNotMatch(pets, /S\.purchasedEventEggs\s*=/);
  assert.doesNotMatch(pets, /S\.eventEggs\s*=/);
});
