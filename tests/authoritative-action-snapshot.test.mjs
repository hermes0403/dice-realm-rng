import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';

const read = path => readFile(new URL(path, import.meta.url), 'utf8');
const [migration, gloves, pets, petSelling, script, worker, equipment, html] = await Promise.all([
  read('../docs/migrations/20261208120000_t0238_authoritative_item_pet_snapshot_responses.sql'),
  read('../ui/gloves.js'),
  read('../systems/pets.js'),
  read('../ui/pet-selling.js'),
  read('../script.js'),
  read('../sw.js'),
  read('../ui/equipment.js'),
  read('../index.html')
]);

test('server-owned purchase and sale RPCs return the committed full save and version', () => {
  const purchase = migration.slice(
    migration.indexOf('CREATE OR REPLACE FUNCTION public.purchase_glove'),
    migration.indexOf('CREATE OR REPLACE FUNCTION public.sell_owned_pets')
  );
  const sale = migration.slice(
    migration.indexOf('CREATE OR REPLACE FUNCTION public.sell_owned_pets'),
    migration.indexOf('CREATE OR REPLACE FUNCTION public.craft_weather_converter')
  );
  assert.match(purchase, /'save_data', v_save, 'updated_at', v_updated_at/i);
  assert.match(purchase, /RETURNING save_data, updated_at INTO v_save, v_updated_at/i);
  assert.match(sale, /'save_data', v_save, 'updated_at', v_updated_at/i);
  assert.match(sale, /RETURNING save_data, updated_at INTO v_save, v_updated_at/i);
});

test('weather converter craft and equipment are server-authoritative', () => {
  assert.match(migration, /FUNCTION public\.craft_weather_converter\(\)/i);
  for (const id of ['d39', 'd42', 'd47', 'd51', 'd55']) assert.ok(migration.includes("'" + id + "'"));
  assert.match(migration, /FUNCTION public\.equip_player_item\(p_item_id text\)/i);
  assert.match(migration, /coalesce\(\(v_save->'items'->>p_item_id\)::integer,0\) < 1/i);
  assert.match(gloves, /rpc\('craft_weather_converter'\)/);
  assert.match(gloves, /rpc\('equip_player_item'/);
  assert.match(gloves, /adoptServerRoll\(data\.save_data, data\.updated_at\)/);
});

test('pet lock changes update only an owned pet through an authenticated server transaction', () => {
  assert.match(migration, /FUNCTION public\.set_owned_pet_locked\(p_pet_uid text, p_locked boolean\)/i);
  assert.match(migration, /v_matches <> 1/i);
  assert.match(migration, /jsonb_set\(pet,'\{locked\}','true'::jsonb,true\)/i);
  assert.match(pets, /rpc\('set_owned_pet_locked'/);
  assert.match(pets, /adoptServerRoll\(data\.save_data, data\.updated_at\)/);
});

test('pet sale requires a successful cloud preflight and adopts the authoritative result', () => {
  assert.match(petSelling, /const synced = await flushCloudSave\(\);[\s\S]*?if \(synced !== true\)/);
  assert.match(petSelling, /adoptServerRoll\(result\.save_data, result\.updated_at\)/);
  assert.doesNotMatch(petSelling, /A pet obtained moments ago may still exist only in the local snapshot/);
  assert.match(script, /adoptServerRoll\(sale\.save_data, sale\.updated_at\)/);
});

test('app and service-worker cache versions stay aligned for updated action handlers', () => {
  for (const [path, version] of [
    ['ui/equipment.js', '20261208-t0238-authoritative-glove-actions'],
    ['ui/pet-selling.js', '20261208-t0241-pet-sale-conflict-recovery'],
    ['systems/pets.js', '20261208-t0241-ember-dragon-cache-refresh']
  ]) {
    const escaped = path.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
    assert.match(script, new RegExp("from ['\"]\\./" + escaped + "\\?v=" + version + "['\"]"));
    assert.ok(worker.includes('./' + path + '?v=' + version));
  }
  assert.match(equipment, /gloves\.js\?v=20261208-t0238-authoritative-glove-actions/);
  assert.match(html, /script\.js\?v=20261208-t0241-pet-sale-conflict-recovery/);
  assert.match(worker, /CACHE_NAME = 'dice-realm-shell-v3\.55'/);
});
