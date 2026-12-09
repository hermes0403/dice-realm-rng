import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { createAdminPlayerMultiplierUI } from '../admin/player-multipliers.js';
import { createCoinBoostService } from '../systems/coin-boost.js';

const html = readFileSync(new URL('../index.html', import.meta.url), 'utf8');
const edge = readFileSync(new URL('../backend/edge-functions/dice-rng-admin/index.ts', import.meta.url), 'utf8');
const script = readFileSync(new URL('../script.js', import.meta.url), 'utf8');
const playerManagement = readFileSync(new URL('../admin/player-management.js', import.meta.url), 'utf8');
const sw = readFileSync(new URL('../sw.js', import.meta.url), 'utf8');
const migration = readFileSync(new URL('../supabase/migrations/20261209162300_t0246_admin_player_multipliers.sql', import.meta.url), 'utf8');
const timedMigration = readFileSync(new URL('../supabase/migrations/20261209180000_t0247_timed_bulk_multipliers_and_event_eggs.sql', import.meta.url), 'utf8');

class FakeElement {
  constructor(value = '') {
    this.value = value;
    this.options = [];
    this.listeners = {};
    this.disabled = false;
    this.hidden = false;
    this.open = false;
    this.textContent = '';
    this.innerHTML = '';
  }
  addEventListener(type, callback) { this.listeners[type] = callback; }
  dispatch(type, extra = {}) {
    const callback = this.listeners[type];
    return callback?.({ currentTarget: this, ...extra });
  }
}

function makeAdminMultiplierDom() {
  const ids = [
    'adminMultiplierTarget','adminMultiplierAllPlayers','adminMultiplierSearch','adminMultiplierStatus','adminMultiplierHistory',
    'adminMultiplierSave','adminMultiplierReset','adminPlayerMultiplierFold',
    'adminMultiplierLuckRange','adminMultiplierLuckValue','adminMultiplierLuckOutput','adminMultiplierDuration',
    'adminMultiplierSpeedRange','adminMultiplierSpeedValue','adminMultiplierSpeedOutput',
    'adminMultiplierFusionRange','adminMultiplierFusionValue','adminMultiplierFusionOutput',
    'adminMultiplierMoneyRange','adminMultiplierMoneyValue','adminMultiplierMoneyOutput'
  ];
  const elements = Object.fromEntries(ids.map(id => [id, new FakeElement()]));
  elements.adminMultiplierTarget.value = 'player-1';
  elements.adminMultiplierTarget.options = [
    { value: '', textContent: '請選擇玩家', hidden: false },
    { value: 'player-1', textContent: '玩家甲', hidden: false },
    { value: 'player-2', textContent: '玩家乙', hidden: false }
  ];
  return { elements, documentRef: { getElementById: id => elements[id] || null } };
}

test('admin multiplier panel has four independent zero-default sliders capped at 600', () => {
  assert.equal((html.match(/id="adminMultiplier(?:Luck|Speed|Fusion|Money)Range"/g) || []).length, 4);
  for (const id of ['Luck','Speed','Fusion','Money']) {
    const match = html.match(new RegExp('<input id="adminMultiplier' + id + 'Range"[^>]+>'));
    assert.ok(match, id + ' slider exists');
    assert.match(match[0], /min="0"/);
    assert.match(match[0], /max="600"/);
    assert.match(match[0], /value="0"/);
  }
  assert.match(html, /id="adminMultiplierDuration"/);\n  assert.match(html, /id="adminMultiplierAllPlayers"/);\n  assert.match(html, /value="720">30 天/);\n  assert.match(html, /id="adminMultiplierSearch"/);
  assert.match(html, /id="adminMultiplierTarget"/);
  assert.match(html, /id="adminMultiplierHistory"/);
  assert.match(playerManagement, /setOptions\('adminMultiplierTarget',\[\{user_id:'__all__',username:'全部玩家'/);
});

test('admin multiplier UI loads settings, syncs sliders and numbers, saves and resets only the selected player', async () => {
  const { elements, documentRef } = makeAdminMultiplierDom();
  let stored = { luck_percent: 150, speed_percent: 25, fusion_percent: 80, money_multiplier: 300 };
  const calls = [];
  let refreshes = 0, restarts = 0, renders = 0, toasts = 0;
  const ui = createAdminPlayerMultiplierUI({
    documentRef,
    isAdmin: () => true,
    getCurrentUser: () => ({ id: 'player-1' }),
    adminApi: async payload => {
      calls.push(payload);
      if (payload.action === 'player_multipliers_get') {
        return { success: true, username: '玩家甲', settings: { ...stored }, history: [{
          admin_email: 'admin@example.test', created_at: '2026-12-09T08:00:00.000Z',
          before_settings: { luck_percent: 0, speed_percent: 0, fusion_percent: 0, money_multiplier: 0 },
          after_settings: { ...stored }
        }] };
      }
      if (payload.action === 'player_multipliers_set') {
        stored = { ...payload.settings };
        return { success: true, settings: { ...stored } };
      }
      throw new Error('unexpected action');
    },
    refreshCoinBoosts: async force => { assert.equal(force, true); refreshes++; },
    restartAutoInterval: () => { restarts++; },
    render: () => { renders++; },
    toast: () => { toasts++; },
    confirmAction: () => true,
    escapeHTML: value => String(value)
  });

  assert.equal(await ui.load(), true);
  assert.equal(elements.adminMultiplierLuckRange.value, '150');
  assert.equal(elements.adminMultiplierSpeedValue.value, '25');
  assert.equal(elements.adminMultiplierFusionOutput.textContent, '80%');
  assert.equal(elements.adminMultiplierMoneyOutput.textContent, 'x300');
  assert.match(elements.adminMultiplierHistory.innerHTML, /管理員/);

  elements.adminMultiplierLuckRange.value = '600';
  elements.adminMultiplierLuckRange.dispatch('input');
  assert.equal(elements.adminMultiplierLuckValue.value, '600');
  assert.equal(elements.adminMultiplierLuckOutput.textContent, '600%');

  elements.adminMultiplierMoneyValue.value = '450';
  elements.adminMultiplierMoneyValue.dispatch('input');
  assert.equal(elements.adminMultiplierMoneyRange.value, '450');
  assert.equal(elements.adminMultiplierMoneyOutput.textContent, 'x450');

  await elements.adminMultiplierSave.dispatch('click');
  assert.deepEqual(stored, { luck_percent: 600, speed_percent: 25, fusion_percent: 80, money_multiplier: 450 });
  assert.equal(refreshes, 1);
  assert.equal(restarts, 1);
  assert.equal(renders, 1);

  await elements.adminMultiplierReset.dispatch('click');
  assert.deepEqual(stored, { luck_percent: 0, speed_percent: 0, fusion_percent: 0, money_multiplier: 0 });
  assert.equal(refreshes, 2);
  assert.equal(restarts, 2);
  assert.equal(renders, 2);
  assert.ok(toasts >= 2);
  assert.ok(calls.every(call => call.targetUserId === 'player-1'));
});

test('non-admin cannot read or write per-player multiplier settings', async () => {
  const { elements, documentRef } = makeAdminMultiplierDom();
  let apiCalls = 0;
  const ui = createAdminPlayerMultiplierUI({
    documentRef, isAdmin: () => false,
    adminApi: async () => { apiCalls++; return { success: true }; },
    toast() {}
  });
  assert.equal(await ui.load(), false);
  assert.equal(await ui.save(), false);
  assert.equal(apiCalls, 0);
  assert.match(elements.adminMultiplierStatus.textContent, /管理員權限/);
});

test('coin boost service returns personal multiplier values and applies money setting once with existing boosts', async () => {
  const originalFetch = globalThis.fetch;
  const originalNow = Date.now;
  Date.now = () => 1_800_000_000_000;
  globalThis.fetch = async () => ({
    ok: true,
    async json() {
      return {
        global: { multiplier: 2, expires_at: Date.now() + 60000 },
        personal: { multiplier: 3, expires_at: Date.now() + 60000 },
        player_multipliers: { luck_percent: 600, speed_percent: 250, fusion_percent: 400, money_multiplier: 600 }
      };
    }
  });
  try {
    let changed = 0;
    const service = createCoinBoostService({
      getCurrentUser: () => ({ id: 'player-1' }),
      getMoneyPotionMultiplier: () => 5,
      supabaseClient: { auth: { async getSession() { return { data: { session: { access_token: 'test-token' } } }; } } },
      SUPABASE_URL: 'https://example.invalid', SUPABASE_KEY: 'test-key',
      onPlayerMultipliersChanged: values => { changed++; assert.equal(values.speed_percent, 250); }
    });
    assert.deepEqual(service.getPlayerMultipliers(), { luck_percent: 0, speed_percent: 0, fusion_percent: 0, money_multiplier: 0 });
    assert.equal(await service.refreshCoinBoosts(true), true);
    assert.deepEqual(service.getPlayerMultipliers(), { luck_percent: 600, speed_percent: 250, fusion_percent: 400, money_multiplier: 600 });
    assert.equal(service.coinEarningMultiplier(), 3000);
    assert.equal(changed, 1);
  } finally {
    Date.now = originalNow;
    globalThis.fetch = originalFetch;
  }
});

test('server, edge API and cache keep per-player multipliers private and authoritative', () => {
  assert.match(edge, /if\(userData\.user\.email\?\.toLowerCase\(\)!==ADMIN_EMAIL\).*沒有管理員權限/);
  assert.match(edge, /player_multipliers_get/);
  assert.match(edge, /player_multipliers_set/);
  assert.match(edge, /admin_set_player_multipliers/);
  assert.match(script, /getPlayerMultipliers\(\)\.luck_percent/);
  assert.match(script, /getPlayerMultipliers\(\)\.speed_percent/);
  assert.match(script, /getPlayerMultipliers,\s*performPetAutoSell/);
  assert.match(migration, /alter table public\.admin_player_multipliers enable row level security/i);
  assert.match(migration, /revoke all on table public\.admin_player_multipliers from public,anon,authenticated/i);
  assert.match(migration, /revoke all on function public\.get_coin_boost_status\(uuid\) from public,anon,authenticated/i);
  assert.match(migration, /grant all on table public\.admin_player_multiplier_audit to service_role/i);
  assert.match(migration, /where m\.user_id=p_user_id/);
  assert.match(migration, /v_admin_luck/);
  assert.match(migration, /v_admin_fusion_bonus/);
  assert.match(migration, /v_admin_money_multiplier/);
  assert.match(migration, /CREATE OR REPLACE FUNCTION public\.sell_owned_dice/);
  assert.match(migration, /CREATE OR REPLACE FUNCTION public\.sell_owned_pets/);
  assert.match(migration, /money_multiplier between 0 and 600/i);
  assert.match(edge, /admin_set_player_multipliers_v2/);
  assert.match(edge, /admin_set_all_player_multipliers_v1/);
  assert.match(timedMigration, /ADD COLUMN IF NOT EXISTS expires_at/);
  assert.match(timedMigration, /previous_settings jsonb/);
  assert.match(timedMigration, /cron\.schedule/);
  assert.match(timedMigration, /FOR UPDATE SKIP LOCKED/);
  assert.match(timedMigration, /admin_set_all_player_multipliers_v1/);
  assert.match(timedMigration, /FROM auth\.users au/);
  assert.match(sw, /dice-realm-shell-v3\.61/);
  assert.match(sw, /admin\/player-multipliers\.js\?v=20261209-t0247-timed-all-player/);
});

test('all-player multiplier mode applies one timed batch action and refreshes the current session', async () => {
  const { elements, documentRef } = makeAdminMultiplierDom();
  elements.adminMultiplierTarget.value = '__all__';
  elements.adminMultiplierDuration.value = '24';
  let submitted = null, refreshes = 0;
  const ui = createAdminPlayerMultiplierUI({
    documentRef,
    isAdmin: () => true,
    getCurrentUser: () => ({ id: 'admin-user' }),
    adminApi: async payload => {
      if (payload.action === 'player_multipliers_set_all') {
        submitted = payload;
        return { success: true, affected_count: 90, settings: payload.settings, expires_at: '2026-12-10T10:00:00.000Z' };
      }
      throw new Error('unexpected action: ' + payload.action);
    },
    refreshCoinBoosts: async () => { refreshes++; },
    restartAutoInterval() {},
    render() {},
    toast() {},
    escapeHTML: value => String(value)
  });
  assert.equal(await ui.load(), true);
  elements.adminMultiplierLuckValue.value = '125';
  elements.adminMultiplierLuckValue.dispatch('input');
  elements.adminMultiplierMoneyValue.value = '3';
  elements.adminMultiplierMoneyValue.dispatch('input');
  assert.equal(await ui.save(), true);
  assert.equal(submitted.action, 'player_multipliers_set_all');
  assert.equal(submitted.durationHours, 24);
  assert.deepEqual(submitted.settings, { luck_percent: 125, speed_percent: 0, fusion_percent: 0, money_multiplier: 3 });
  assert.match(elements.adminMultiplierStatus.textContent, /90 位玩家/);
  assert.equal(refreshes, 1);
});


test('限時倍率到期後，線上玩家即時回復到設定前倍率', async () => {
  const originalFetch = globalThis.fetch;
  const originalNow = Date.now;
  const originalSetTimeout = globalThis.setTimeout;
  const originalClearTimeout = globalThis.clearTimeout;
  let now = 1_800_000_000_000;
  let expiryCallback = null;
  Date.now = () => now;
  globalThis.setTimeout = callback => { expiryCallback = callback; return 77; };
  globalThis.clearTimeout = () => {};
  globalThis.fetch = async () => ({
    ok: true,
    async json() {
      return {
        player_multipliers: {
          luck_percent: 500, speed_percent: 250, fusion_percent: 100, money_multiplier: 300,
          expires_at: new Date(now + 5000).toISOString(),
          previous_settings: { luck_percent: 10, speed_percent: 20, fusion_percent: 30, money_multiplier: 4 }
        }
      };
    }
  });
  try {
    const changed = [];
    const service = createCoinBoostService({
      getCurrentUser: () => ({ id: 'player-1' }),
      getMoneyPotionMultiplier: () => 1,
      supabaseClient: { auth: { async getSession() { return { data: { session: { access_token: 'test-token' } } }; } } },
      SUPABASE_URL: 'https://example.invalid', SUPABASE_KEY: 'test-key',
      onPlayerMultipliersChanged: values => changed.push(values)
    });
    assert.equal(await service.refreshCoinBoosts(true), true);
    assert.equal(service.getPlayerMultipliers().luck_percent, 500);
    assert.equal(service.coinEarningMultiplier(), 300);
    now += 6000;
    assert.equal(typeof expiryCallback, 'function');
    expiryCallback();
    assert.deepEqual(service.getPlayerMultipliers(), {
      luck_percent: 10, speed_percent: 20, fusion_percent: 30, money_multiplier: 4
    });
    assert.deepEqual(changed.at(-1), service.getPlayerMultipliers());
    assert.equal(service.coinEarningMultiplier(), 4);
  } finally {
    Date.now = originalNow;
    globalThis.fetch = originalFetch;
    globalThis.setTimeout = originalSetTimeout;
    globalThis.clearTimeout = originalClearTimeout;
  }
});

