import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { createCloudSaveService } from '../services/cloud-save.js';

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


function createStorage() {
  const values = new Map();
  return {
    getItem(key) { return values.has(key) ? values.get(key) : null; },
    setItem(key, value) { values.set(key, String(value)); },
    removeItem(key) { values.delete(key); }
  };
}

function createFreshState() {
  return {
    name: '測試玩家', joined: '2026-12-01T00:00:00.000Z', rolls: 0,
    bag: {}, first: {}, rollCounts: {}, lockedDice: [], bagCapacity: 35,
    gloves: {}, equipped: '', items: {}, equippedItem: '', best: null,
    coins: 0, currencyVersion: 2, pets: [], equippedPetUids: [],
    petDiscovered: {}, petSkillLuckCharges: 0, petSkillDaily: {},
    petSkillLogin: {}, petSkillSpeed: {}, adminGrantApplied: {},
    autoSellThreshold: 0, autoDeleteDice: [], autoSold: 0,
    autoDepositWeatherEnabled: false, autoDepositThreshold: 700,
    autoDepositDice: [], questDate: '', quest: {}, dailyQuestCompletions: 0,
    weatherConvertAt: 0, achievements: {}, achievementRulesVersion: 2,
    potions: {
      inventory: {}, active: { type: '', expiresAt: 0 },
      activeSpeed: { type: '', expiresAt: 0 }, angelCharges: 0,
      autoAdd: false, materials: {}, autoAddPotions: []
    },
    petAutoSellRarities: {}, halloweenUnlocked: { d33: false, d34: false }
  };
}

function createCloudService({ cloudData, rpcResult = { data: { ok: true, updated_at: '2026-12-01T00:01:00.000Z', total_rolls: 0 }, error: null } }) {
  const storage = createStorage();
  const timers = [];
  let state = createFreshState();
  const user = { id: 't0177-synthetic-user', user_metadata: { username: 'tester' } };
  const documentRef = {
    visibilityState: 'visible',
    getElementById() { return { textContent: '' }; },
    addEventListener() {}
  };
  const supabaseClient = {
    async rpc() { return rpcResult; },
    from(table) {
      if (table === 'game_saves') {
        return {
          select() { return this; },
          eq() { return this; },
          async maybeSingle() {
            return { data: cloudData ? { save_data: cloudData, updated_at: '2026-12-01T00:00:00.000Z' } : null, error: null };
          }
        };
      }
      if (table === 'player_grants') {
        return { select() { return this; }, eq() { return this; }, async maybeSingle() { return { data: null, error: null }; } };
      }
      throw new Error('Unexpected table ' + table);
    }
  };
  const service = createCloudSaveService({
    KEY: 'diceRealmT0177', D: [], POTIONS: [], supabaseClient,
    getState: () => state, setState: value => { state = value; },
    getCurrentUser: () => user, fresh: createFreshState,
    normalizeGloves: value => value, migrateCurrency: value => value,
    ensurePetData() {}, restoreAutoSellPrefs() {}, totalUnique: () => 0,
    getPetIncomePerSecond: () => 0, achievementStats: () => ({}),
    render() {}, refreshLeaderboards: async () => {}, toast() {},
    openAuth() {}, showAuthMessage() {},
    timerManager: {
      setTimeout(callback) { const timer = { callback }; timers.push(timer); return timer; },
      clearTimeout(timer) { const index = timers.indexOf(timer); if (index >= 0) timers.splice(index, 1); }
    },
    localStorageRef: storage, documentRef, windowRef: { addEventListener() {} }
  });
  return { service, storage, timers, getState: () => state, user };
}

test('re-login restores dice, coins and rollHistory from the same cloud snapshot', async () => {
  const cloudData = {
    ...createFreshState(),
    rolls: 23,
    bag: { d65: 2, d66: 1 },
    coins: 9876,
    rollHistory: [{ id: 'd65', den: 7777777, at: '2026-12-01T00:00:00.000Z' }]
  };
  const harness = createCloudService({ cloudData });

  await harness.service.loadCloudSave({
    syncAfterLoad: false, renderAfterLoad: false,
    skipPendingGrants: true, skipLeaderboards: true
  });

  assert.equal(harness.service.isLoadedFor(harness.user.id), true);
  assert.equal(harness.getState().rolls, 23);
  assert.equal(harness.getState().coins, 9876);
  assert.deepEqual(harness.getState().bag, { d65: 2, d66: 1 });
  assert.deepEqual(harness.getState().rollHistory, cloudData.rollHistory);
});

test('cloud RPC failure keeps the newest account-scoped local snapshot', async () => {
  const cloudData = {
    ...createFreshState(),
    rolls: 10, bag: { d65: 1 }, coins: 100,
    rollHistory: [{ id: 'd65', den: 7777777 }]
  };
  const harness = createCloudService({
    cloudData,
    rpcResult: { data: null, error: new Error('network offline') }
  });

  await harness.service.loadCloudSave({
    syncAfterLoad: false, renderAfterLoad: false,
    skipPendingGrants: true, skipLeaderboards: true
  });
  harness.getState().rolls = 11;
  harness.getState().bag = { d65: 1, d66: 1 };
  harness.getState().coins = 125;
  harness.getState().rollHistory = [...cloudData.rollHistory, { id: 'd66', den: 8888888 }];

  assert.equal(harness.service.save(), undefined);
  const scopedKey = harness.service.userSaveKey(harness.user.id);
  const beforeFailedSync = JSON.parse(harness.storage.getItem(scopedKey));
  assert.equal(beforeFailedSync.rolls, 11);
  assert.equal(beforeFailedSync.coins, 125);
  assert.deepEqual(beforeFailedSync.bag, { d65: 1, d66: 1 });
  assert.equal(beforeFailedSync.rollHistory.length, 2);

  assert.equal(await harness.service.syncCloudSave(), false);
  const afterFailedSync = JSON.parse(harness.storage.getItem(scopedKey));
  assert.equal(afterFailedSync.rolls, 11);
  assert.equal(afterFailedSync.coins, 125);
  assert.deepEqual(afterFailedSync.bag, { d65: 1, d66: 1 });
  assert.equal(afterFailedSync.rollHistory.length, 2);
});
