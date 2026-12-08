import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
const read = path => readFile(new URL('../' + path, import.meta.url), 'utf8');
const [pets, migration] = await Promise.all([
  read('systems/pets.js'),
  read('docs/migrations/20261209073100_t0233_event_egg_server_transactions.sql')
]);
test('event egg purchase and hatch use server RPCs and persistent retry IDs', () => {
  assert.match(pets, /rpc\('purchase_event_egg', \{ p_request_id: requestId \}\)/);
  assert.match(pets, /rpc\('hatch_event_egg', \{ p_request_id: requestId \}\)/);
  assert.match(pets, /getPendingEventEggRequestId\('purchase'/);
  assert.match(pets, /getPendingEventEggRequestId\('hatch'/);
  assert.match(pets, /await adoptServerRoll\(data\.save_data, data\.updated_at\)/);
  assert.doesNotMatch(pets, /S\.purchasedEventEggs\s*=/);
  assert.doesNotMatch(pets, /S\.eventEggs\s*=\s*grantedEggs\s*-/);
});
test('event egg RPCs serialize and deduplicate by account and request ID', () => {
  assert.match(migration, /primary key \(user_id, request_id\)/);
  assert.match(migration, /event_egg_request_action_mismatch/);
  assert.match(migration, /'duplicate',true,'save_data',v_save,'updated_at',v_save_updated_at/);
  assert.match(migration, /if v_purchased > 0 then[\s\S]*?elsif v_granted > 0 then/);
  assert.match(migration, /adminGrantApplied/);
  assert.match(migration, /private\.roll_random_below\(1000000\)/);
});
