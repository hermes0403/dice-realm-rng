import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';

const read = path => readFile(new URL(path, import.meta.url), 'utf8');
const [migration, shop, script, worker, html] = await Promise.all([
  read('../docs/migrations/20261208130000_t0240_daily_shop_server_purchase.sql'),
  read('../systems/daily-shop.js'),
  read('../script.js'),
  read('../sw.js'),
  read('../index.html')
]);

test('daily shop stock and purchased counts are stored in a private server table', () => {
  assert.match(migration, /CREATE TABLE IF NOT EXISTS private\.player_daily_shop_state/i);
  assert.match(migration, /ENABLE ROW LEVEL SECURITY/i);
  assert.match(migration, /REVOKE ALL ON TABLE private\.player_daily_shop_state FROM PUBLIC, anon, authenticated/i);
  assert.match(migration, /FUNCTION public\.get_player_daily_shop\(\)/i);
  assert.match(migration, /AT TIME ZONE 'Asia\/Taipei'/i);
  assert.match(migration, /WHERE private\.player_daily_shop_state\.shop_date <> EXCLUDED\.shop_date/i);
});

test('daily shop purchases validate server stock, price, balance, and bag capacity atomically', () => {
  const purchase = migration.slice(migration.indexOf('CREATE OR REPLACE FUNCTION public.purchase_daily_shop_item'));
  for (const id of ['luck1','speed1','money1','luck2','speed2','money2','luck3','d10','d12','d13','angel1','d14']) {
    assert.ok(purchase.includes("'" + id + "'"), 'missing server product ' + id);
  }
  assert.match(purchase, /v_bought >= v_total_stock/i);
  assert.match(purchase, /v_coins < v_price/i);
  assert.match(purchase, /v_used >= v_capacity/i);
  assert.match(purchase, /UPDATE public\.game_saves[\s\S]*RETURNING save_data, updated_at INTO v_save, v_updated_at/i);
  assert.match(purchase, /UPDATE public\.player_profiles[\s\S]*coins = v_coins/i);
  assert.match(purchase, /'save_data', v_save, 'updated_at', v_updated_at/i);
  assert.ok(purchase.indexOf('FOR UPDATE') < purchase.indexOf('v_now := clock_timestamp()'));
});

test('pet sale and weather converter craft timestamps are taken after their save-row lock', () => {
  const sale = migration.slice(
    migration.indexOf('CREATE OR REPLACE FUNCTION public.sell_owned_pets'),
    migration.indexOf('CREATE OR REPLACE FUNCTION public.craft_weather_converter')
  );
  const craft = migration.slice(
    migration.indexOf('CREATE OR REPLACE FUNCTION public.craft_weather_converter'),
    migration.indexOf('REVOKE ALL ON FUNCTION public.craft_weather_converter')
  );
  assert.match(sale, /SELECT gs\.save_data, gs\.updated_at INTO v_save, v_updated_at[\s\S]*FOR UPDATE[\s\S]*v_now := clock_timestamp\(\)/i);
  assert.match(craft, /SELECT save_data INTO v_save[\s\S]*FOR UPDATE[\s\S]*v_now := clock_timestamp\(\)/i);
});

test('daily shop client reads stock and performs purchases through server transactions', () => {
  assert.match(shop, /rpc\('get_player_daily_shop'\)/);
  assert.match(shop, /rpc\('purchase_daily_shop_item'/);
  assert.match(shop, /if \(flushed !== true\)/);
  assert.match(shop, /await adoptServerRoll\(data\.save_data, data\.updated_at\)/);
  assert.doesNotMatch(shop, /state\.coins = balance - product\.price/);
  assert.doesNotMatch(shop, /state\.bag\[product\.itemId\] =/);
  assert.doesNotMatch(shop, /state\.potions\.inventory\[product\.itemId\] =/);
});

test('daily shop dependencies and cache versions are wired through the app shell', () => {
  assert.match(script, /systems\/daily-shop\.js\?v=20261209-t0233-stock-recovery/);
  assert.match(script, /createDailyShopSystem\([\s\S]*?supabaseClient,flushCloudSave,adoptServerRoll/);
  assert.match(html, /script\.js\?v=20261209-t0246-admin-player-multipliers/);
  assert.match(worker, /script\.js\?v=20261209-t0246-admin-player-multipliers/);
  assert.match(worker, /systems\/daily-shop\.js\?v=20261209-t0233-stock-recovery/);
  assert.match(worker, /CACHE_NAME = 'dice-realm-shell-v3\.61'/);
});

test('daily shop prevents duplicate in-flight clicks and refreshes stale sold-out stock', () => {
  assert.match(shop, /const purchaseInFlight = new Set\(\)/);
  assert.match(shop, /purchaseInFlight\.has\(product\.id\)/);
  assert.match(shop, /shopLoadedUserId = null;[\s\S]*await ensureDailyStock\(\)/);
  assert.match(shop, /finally \{[\s\S]*purchaseInFlight\.delete\(productId\)/);
});
