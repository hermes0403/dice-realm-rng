import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
const migration = await readFile(new URL('../docs/migrations/20261209073000_t0233_game_save_lock_timestamp_race.sql', import.meta.url), 'utf8');
test('roll_dice timestamps are generated after the locked latest save is read', () => {
  assert.match(migration, /select save_data,updated_at into v_save,v_save_updated_at[\s\S]*?for update/);
  assert.match(migration, /v_now := greatest\(clock_timestamp\(\), coalesce\(v_save_updated_at/);
  assert.match(migration, /v_local_date := \(v_now at time zone 'Asia\/Taipei'\)::date/);
  assert.match(migration, /'save_data',v_save,'updated_at',v_save_updated_at/);
});
test('duplicate roll requests return the latest snapshot', () => {
  assert.match(migration, /return v_existing \|\| jsonb_build_object\('duplicate',true,'save_data',v_save,'updated_at',v_save_updated_at\)/);
});
test('dice sale timestamp is generated after the save row lock', () => {
  assert.match(migration, /select gs\.save_data, gs\.updated_at[\s\S]*?for update[\s\S]*?v_now := greatest\(clock_timestamp\(\), coalesce\(v_updated_at/);
});
