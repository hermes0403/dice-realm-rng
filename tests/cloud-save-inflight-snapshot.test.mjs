import test from 'node:test';
import assert from 'node:assert/strict';
import { createCloudSaveService } from '../services/cloud-save.js';

function storageMock() {
  const values = new Map();
  return {
    getItem(key) { return values.has(key) ? values.get(key) : null; },
    setItem(key, value) { values.set(key, String(value)); },
    removeItem(key) { values.delete(key); }
  };
}

function timersMock() {
  return { setTimeout(callback) { return { callback }; }, clearTimeout() {} };
}

function stateFixture() {
  return {
    name: 'testplayer', joined: '2026-11-01T00:00:00.000Z',
    rolls: 10, bag: { d1: 5 }, first: {}, rollCounts: { d1: 10 },
    lockedDice: [], bagCapacity: 35, gloves: { g0: 1 }, equipped: 'g0',
    items: {}, equippedItem: '', best: { id: 'd1', den: 2 }, coins: 100,
    currencyVersion: 2, pets: [], equippedPetUids: [], petDiscovered: {},
    petSkillLuckCharges: 0, petSkillDaily: {}, petSkillLogin: {}, petSkillSpeed: {},
    adminGrantApplied: {}, autoSellThreshold: 0, autoDeleteDice: [], autoSold: 0,
    autoDepositWeatherEnabled: false, autoDepositThreshold: 700, autoDepositDice: [],
    questDate: '', quest: {}, dailyQuestCompletions: 0, weatherConvertAt: 0,
    achievements: {}, achievementRulesVersion: 2, potions: {
      inventory: { luck1: 0, luck2: 0, luck3: 0, speed1: 0, speed2: 0, angel1: 0, angel2: 0 },
      active: { type: '', expiresAt: 0 }, activeSpeed: { type: '', expiresAt: 0 },
      angelCharges: 0, autoAdd: false, materials: {}, autoAddPotions: []
    },
    petAutoSellRarities: {}, halloweenUnlocked: { d33: false, d34: false }
  };
}

test('a newer local mutation during an in-flight cloud write is sent as a second delta', async () => {
  const user = { id: 'inflight-user', user_metadata: { username: 'testplayer' } };
  const baseVersion = '2026-12-01T06:00:00.000Z';
  const firstVersion = '2026-12-01T06:01:00.000Z';
  const secondVersion = '2026-12-01T06:02:00.000Z';
  const storage = storageMock();
  let state = stateFixture();
  let firstRpcStarted = false;
  let resolveFirstRpc;
  const firstRpc = new Promise(resolve => { resolveFirstRpc = resolve; });
  const rpcCalls = [];
  const documentRef = {
    visibilityState: 'visible',
    getElementById() { return { textContent: '' }; },
    addEventListener() {}
  };
  const service = createCloudSaveService({
    KEY: 'diceRealm', D: [], POTIONS: [],
    supabaseClient: {
      async rpc(name, args) {
        rpcCalls.push({ name, args });
        if (rpcCalls.length === 1) {
          firstRpcStarted = true;
          return firstRpc;
        }
        return {
          data: { ok: true, conflict: false, updated_at: secondVersion, total_rolls: 10 },
          error: null
        };
      },
      from(table) {
        if (table === 'game_saves') {
          return {
            select() { return this; },
            eq() { return this; },
            async maybeSingle() {
              return { data: { save_data: stateFixture(), updated_at: baseVersion }, error: null };
            }
          };
        }
        if (table === 'player_grants') {
          return {
            select() { return this; },
            eq() { return this; },
            async maybeSingle() { return { data: null, error: null }; }
          };
        }
        throw new Error('Unexpected table ' + table);
      }
    },
    getState: () => state,
    setState: value => { state = value; },
    getCurrentUser: () => user,
    fresh: stateFixture,
    normalizeGloves: value => value,
    migrateCurrency: value => value,
    ensurePetData() {}, restoreAutoSellPrefs() {},
    totalUnique: () => 1, getPetIncomePerSecond: () => 0,
    render() {}, refreshLeaderboards: async () => {}, toast() {},
    openAuth() {}, showAuthMessage() {},
    timerManager: timersMock(), localStorageRef: storage, documentRef,
    windowRef: { addEventListener() {} }
  });

  await service.loadCloudSave({ syncAfterLoad: false, skipLeaderboards: true });
  state.coins = 200;
  state.petIncomePending = 5;
  const firstSync = service.syncCloudSave();
  for (let i = 0; i < 10 && !firstRpcStarted; i += 1) await Promise.resolve();
  assert.equal(firstRpcStarted, true, 'first cloud write should be in flight');

  state.coins = 207;
  state.petIncomePending = 12;
  resolveFirstRpc({
    data: { ok: true, conflict: false, updated_at: firstVersion, total_rolls: 10 },
    error: null
  });
  assert.equal(await firstSync, true);
  assert.equal(state.petIncomePending, 7, 'income earned during the first RPC must remain pending');

  assert.equal(await service.flushCloudSave(), true, 'flush should persist the newer mutation too');
  assert.equal(rpcCalls.length, 2);
  assert.equal(rpcCalls[0].args.p_expected_updated_at, baseVersion);
  assert.equal(rpcCalls[0].args.p_save_patch.coins, 200);
  assert.equal(rpcCalls[1].args.p_expected_updated_at, firstVersion);
  assert.equal(rpcCalls[1].args.p_save_patch.coins, 207);
  assert.equal(state.coins, 207);
  assert.equal(state.petIncomePending, 0, 'income is cleared only after its snapshot is confirmed');
});


test('server roll adoption preserves unsynced local coin changes and schedules their sync', async () => {
  const user = { id: 'coin-delta-user', user_metadata: { username: 'testplayer' } };
  const baseVersion = '2026-12-01T06:00:00.000Z';
  const rollVersion = '2026-12-01T06:01:00.000Z';
  const storage = storageMock();
  let state = stateFixture();
  const serverBase = stateFixture();
  const documentRef = {
    visibilityState: 'visible',
    getElementById() { return { textContent: '' }; },
    addEventListener() {}
  };
  const service = createCloudSaveService({
    KEY: 'diceRealm', D: [], POTIONS: [],
    supabaseClient: {
      async rpc() {
        return { data: { ok: true, conflict: false, updated_at: rollVersion, total_rolls: 11 }, error: null };
      },
      from(table) {
        if (table === 'game_saves') {
          return {
            select() { return this; },
            eq() { return this; },
            async maybeSingle() {
              return { data: { save_data: serverBase, updated_at: baseVersion }, error: null };
            }
          };
        }
        if (table === 'player_grants') {
          return {
            select() { return this; },
            eq() { return this; },
            async maybeSingle() { return { data: null, error: null }; }
          };
        }
        throw new Error('Unexpected table ' + table);
      }
    },
    getState: () => state,
    setState: value => { state = value; },
    getCurrentUser: () => user,
    fresh: stateFixture,
    normalizeGloves: value => value,
    migrateCurrency: value => value,
    ensurePetData() {}, restoreAutoSellPrefs() {},
    totalUnique: () => 1, getPetIncomePerSecond: () => 0,
    render() {}, refreshLeaderboards: async () => {}, toast() {},
    openAuth() {}, showAuthMessage() {},
    timerManager: timersMock(), localStorageRef: storage, documentRef,
    windowRef: { addEventListener() {} }
  });

  await service.loadCloudSave({ syncAfterLoad: false, skipLeaderboards: true, skipPendingGrants: true });
  state.coins = 150;
  const rollSnapshot = { ...stateFixture(), coins: 120, rolls: 11, bag: { d1: 5, d2: 1 } };

  assert.equal(await service.adoptServerRoll(rollSnapshot, rollVersion), true);
  assert.equal(state.rolls, 11);
  assert.equal(state.bag.d2, 1);
  assert.equal(state.coins, 170, 'local +50 coin delta should be added to the server roll snapshot');

  const saleSnapshot = { ...rollSnapshot, coins: 130, rolls: 12 };
  assert.equal(await service.adoptServerSale(saleSnapshot, '2026-12-01T06:02:00.000Z'), true);
  assert.equal(state.rolls, 12);
  assert.equal(state.coins, 180, 'the same local coin delta should survive a server sale snapshot');
});
