import test from 'node:test';
import assert from 'node:assert/strict';
import { createCloudSaveService } from '../services/cloud-save.js';

function createStorage(initial = {}) {
  const values = new Map(Object.entries(initial));
  return {
    getItem(key) { return values.has(key) ? values.get(key) : null; },
    setItem(key, value) { values.set(key, String(value)); },
    removeItem(key) { values.delete(key); },
    has(key) { return values.has(key); }
  };
}

function createService({ localSave, cloudSave, baseSave = null, baseVersion = '2026-11-13T22:00:00.000Z', rpcImpl = null, cloudReadImpl = null }) {
  const KEY = 'diceRealmTest';
  const initialStorage = {
    [KEY + '_user_user-a']: JSON.stringify(localSave)
  };
  if (baseSave) {
    initialStorage[KEY + '_cloud_base_history_user-a'] = JSON.stringify([{ version: baseVersion, payload: baseSave }]);
  }
  const storage = createStorage(initialStorage);
  const writes = [];
  const documentRef = {
    getElementById() { return { textContent: '' }; }
  };
  const supabaseClient = {
    async rpc(name, args) {
      writes.push({ name, args });
      if (rpcImpl) return rpcImpl(name, args);
      return { data: { ok: true, conflict: false, updated_at: '2026-11-14T00:34:00.000Z', total_rolls: Number(args.p_save_patch.rolls) || 0 }, error: null };
    },
    from(table) {
      if (table === 'player_grants') {
        return {
          select() { return this; },
          eq() { return this; },
          async maybeSingle() { return { data: null, error: null }; }
        };
      }
      if (table === 'game_saves') {
        return {
          select() { return this; },
          eq() { return this; },
          async maybeSingle() {
            return cloudReadImpl
              ? cloudReadImpl()
              : { data: { save_data: cloudSave, updated_at: '2026-11-13T23:00:00.000Z' }, error: null };
          }
        };
      }
      if (table === 'player_profiles') {
        return { async upsert() { return { error: null }; } };
      }
      throw new Error('Unexpected table: ' + table);
    }
  };
  let state = { pets: [], equippedPetUids: [] };
  const timerManager = {
    clearTimeout() {},
    setTimeout() { return 1; }
  };
  const service = createCloudSaveService({
    KEY, D: [], POTIONS: [], supabaseClient,
    getState: () => state,
    setState: value => { state = value; },
    getCurrentUser: () => ({ id: 'user-a' }),
    fresh: () => ({ bag: {}, pets: [], equippedPetUids: [], potions: { inventory: {}, active: {}, activeSpeed: {} } }),
    normalizeGloves: value => value,
    migrateCurrency: value => value,
    ensurePetData() {},
    restoreAutoSellPrefs() {},
    totalUnique: () => 0,
    render() {},
    refreshLeaderboards: async () => {},
    toast() {},
    openAuth() {},
    showAuthMessage() {},
    timerManager,
    localStorageRef: storage,
    documentRef
  });
  return { service, storage, writes, getState: () => state };
}

test('cloud pet inventory does not merge a sold pet from a stale local snapshot', async () => {
  const stalePet = { uid: 'sold-pet-1', id: 'c1', rarity: 'common' };
  const currentPet = { uid: 'cloud-pet-2', id: 'r1', rarity: 'rare' };
  const { service, writes, getState } = createService({
    localSave: {
      bag: { d1: 1 },
      pets: [stalePet],
      equippedPetUids: [stalePet.uid],
      coins: 100
    },
    cloudSave: {
      bag: { d1: 1 },
      pets: [currentPet],
      equippedPetUids: [currentPet.uid],
      coins: 100
    }
  });

  await service.loadCloudSave();

  assert.deepEqual(getState().pets.map(pet => pet.uid), [currentPet.uid]);
  assert.deepEqual(getState().equippedPetUids, [currentPet.uid]);
  assert.equal(writes.length, 1);
  assert.equal(writes[0].name, 'sync_player_game_save_delta');
  assert.ok(!writes[0].args.p_save_patch.pets || writes[0].args.p_save_patch.pets.every(pet => pet.uid === currentPet.uid));
});

test('an empty authoritative cloud pet inventory stays empty despite old local pets', async () => {
  const stalePet = { uid: 'sold-pet-2', id: 'c2', rarity: 'common' };
  const { service, writes, getState } = createService({
    localSave: {
      bag: { d1: 1 },
      pets: [stalePet],
      equippedPetUids: [stalePet.uid],
      coins: 100
    },
    cloudSave: {
      bag: { d1: 1 },
      pets: [],
      equippedPetUids: [],
      coins: 100
    }
  });

  await service.loadCloudSave();

  assert.deepEqual(getState().pets, []);
  assert.deepEqual(getState().equippedPetUids, []);
  assert.equal(writes.length, 1);
  assert.equal(writes[0].name, 'sync_player_game_save_delta');
  assert.ok(!writes[0].args.p_save_patch.pets || writes[0].args.p_save_patch.pets.length === 0);
});


test('locked dice indexes are included in the cloud save payload', () => {
  const { service, getState } = createService({
    localSave: { bag: { d1: 3 }, lockedDice: ['d1:0', 'd1:2'] },
    cloudSave: { bag: { d1: 3 }, lockedDice: ['d1:0', 'd1:2'] }
  });
  getState().lockedDice = ['d1:0', 'd1:2'];
  const payload = service.savePayload();
  assert.deepEqual(payload.lockedDice, ['d1:0', 'd1:2']);
});


test('concurrent cloud updates preserve a locally fused pet added since the baseline', async () => {
  const basePet = { uid: 'pet-base', id: 'c1', rarity: 'common' };
  const localPet = { uid: 'pet-local-new', id: 'l1', rarity: 'legendary', createdAt: '2026-11-14T00:01:00.000Z' };
  const cloudPet = { uid: 'pet-cloud-new', id: 'r1', rarity: 'rare' };
  const baseSave = { bag: { d1: 1 }, rolls: 10, rollCounts: {}, first: {}, best: {}, pets: [basePet], equippedPetUids: [basePet.uid] };
  const localSave = { ...baseSave, pets: [basePet, localPet], equippedPetUids: [basePet.uid, localPet.uid], _cloudBaseVersion: '2026-11-13T22:00:00.000Z' };
  const cloudSave = { ...baseSave, pets: [basePet, cloudPet], equippedPetUids: [basePet.uid, cloudPet.uid] };
  const { service, getState } = createService({ localSave, cloudSave, baseSave });

  await service.loadCloudSave({ syncAfterLoad: false });

  assert.deepEqual(new Set(getState().pets.map(pet => pet.uid)), new Set([basePet.uid, localPet.uid, cloudPet.uid]));
  assert.deepEqual(new Set(getState().equippedPetUids), new Set([basePet.uid, localPet.uid, cloudPet.uid]));
});

test('a local snapshot omission cannot delete a cloud-authoritative pet', async () => {
  const previouslyFusedPet = { uid: 'pet-fused-cloud', id: 'l1', rarity: 'legendary' };
  const cloudPet = { uid: 'pet-cloud-new', id: 'r1', rarity: 'rare' };
  const baseSave = { bag: { d1: 1 }, rolls: 10, rollCounts: {}, first: {}, best: {}, pets: [previouslyFusedPet], equippedPetUids: [previouslyFusedPet.uid] };
  // Simulate an old tab whose local snapshot omitted a pet that remains in the
  // server inventory. This omission is not a confirmed sale or trade.
  const localSave = { ...baseSave, pets: [], equippedPetUids: [], _cloudBaseVersion: '2026-11-13T22:00:00.000Z' };
  const cloudSave = { ...baseSave, pets: [previouslyFusedPet, cloudPet], equippedPetUids: [previouslyFusedPet.uid, cloudPet.uid] };
  const { service, getState } = createService({ localSave, cloudSave, baseSave });

  await service.loadCloudSave({ syncAfterLoad: false });

  assert.deepEqual(
    new Set(getState().pets.map(pet => pet.uid)),
    new Set([previouslyFusedPet.uid, cloudPet.uid])
  );
});

test('a stale local pet cannot resurrect a pet removed by another device', async () => {
  const removedPet = { uid: 'pet-removed-cloud', id: 'c1', rarity: 'common' };
  const cloudPet = { uid: 'pet-cloud-new', id: 'r1', rarity: 'rare' };
  const baseSave = { bag: { d1: 1 }, rolls: 10, rollCounts: {}, first: {}, best: {}, pets: [removedPet], equippedPetUids: [removedPet.uid] };
  const localSave = { ...baseSave, _cloudBaseVersion: '2026-11-13T22:00:00.000Z' };
  const cloudSave = { ...baseSave, pets: [cloudPet], equippedPetUids: [cloudPet.uid] };
  const { service, getState } = createService({ localSave, cloudSave, baseSave });

  await service.loadCloudSave({ syncAfterLoad: false });

  assert.deepEqual(getState().pets.map(pet => pet.uid), [cloudPet.uid]);
  assert.deepEqual(getState().equippedPetUids, [cloudPet.uid]);
});

test('a regressed local roll counter does not discard a pet fused after the baseline', async () => {
  const basePet = { uid: 'pet-base-regression', id: 'c1', rarity: 'common' };
  const localFusedPet = { uid: 'pet-local-fused-after-base', id: 'l6', rarity: 'legendary', kg: 42 };
  const cloudPet = { uid: 'pet-cloud-current', id: 'r1', rarity: 'rare' };
  const baseSave = {
    bag: { d1: 1 }, rolls: 100, rollCounts: { d1: 100 },
    first: { d1: '2026-11-10T00:00:00.000Z' }, best: { den: 100 },
    pets: [basePet], equippedPetUids: [basePet.uid]
  };
  const localSave = {
    ...baseSave,
    rolls: 99,
    rollCounts: { d1: 99 },
    pets: [basePet, localFusedPet],
    equippedPetUids: [basePet.uid, localFusedPet.uid],
    _cloudBaseVersion: '2026-11-13T22:00:00.000Z'
  };
  const cloudSave = {
    ...baseSave,
    pets: [cloudPet],
    equippedPetUids: [cloudPet.uid]
  };
  const { service, getState } = createService({ localSave, cloudSave, baseSave });

  await service.loadCloudSave({ syncAfterLoad: false });

  assert.deepEqual(new Set(getState().pets.map(pet => pet.uid)),
    new Set([localFusedPet.uid, cloudPet.uid]));
  assert.deepEqual(new Set(getState().equippedPetUids),
    new Set([localFusedPet.uid, cloudPet.uid]));
  assert.equal(getState().rolls, cloudSave.rolls);
});


test('a pet fused while a cloud save RPC is in flight is sent in the next delta', async () => {
  let releaseFirstRpc;
  let rpcCount = 0;
  const rpcImpl = async (_name, args) => {
    rpcCount += 1;
    if (rpcCount === 1) {
      return new Promise(resolve => { releaseFirstRpc = () => resolve({
        data: { ok: true, conflict: false, updated_at: '2026-11-14T00:35:00.000Z', total_rolls: 10 },
        error: null
      }); });
    }
    return {
      data: { ok: true, conflict: false, updated_at: '2026-11-14T00:40:00.000Z', total_rolls: 10 },
      error: null
    };
  };
  const cloudSave = {
    bag: { d1: 1 }, rolls: 10, rollCounts: {}, first: {}, best: {},
    pets: [], equippedPetUids: [], coins: 100
  };
  const { service, writes, getState } = createService({
    localSave: cloudSave,
    cloudSave,
    rpcImpl
  });

  await service.loadCloudSave({ syncAfterLoad: false });
  getState().coins = 101;
  const firstSync = service.syncCloudSave();
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(typeof releaseFirstRpc, 'function', 'first RPC should be pending');

  const fusedPet = { uid: 'pet-created-during-rpc', id: 'l4', kg: 30, createdAt: '2026-11-14T00:36:00.000Z' };
  getState().pets.push(fusedPet);
  service.save();
  releaseFirstRpc();
  await firstSync;

  const followUpSync = await service.syncCloudSave();
  assert.equal(followUpSync, true);

  assert.equal(writes.length, 2, 'a second delta must be sent after the in-flight save');
  assert.deepEqual(writes[1].args.p_save_patch.pets, [fusedPet]);
});


test('trade completion can refresh authoritative cloud pets without redrawing the whole game', async () => {
  const localPet = { uid: 'trade-out', id: 'c1', rarity: 'common' };
  const receivedPet = { uid: 'trade-in', id: 'r1', rarity: 'rare' };
  const { service, getState } = createService({
    localSave: { bag: { d1: 1 }, pets: [localPet], equippedPetUids: [], coins: 100 },
    cloudSave: { bag: { d1: 1 }, pets: [receivedPet], equippedPetUids: [], coins: 100 }
  });
  await service.loadCloudSave({ renderAfterLoad: false });
  assert.deepEqual(getState().pets.map(pet => pet.uid), [receivedPet.uid]);
});

test('a regressed local roll counter preserves positive dice gains and lock changes after the cloud baseline', async () => {
  const baseSave = {
    bag: { d1: 10 }, lockedDice: [], rolls: 100,
    rollCounts: { d1: 100 }, first: { d1: '2026-11-10T00:00:00.000Z' },
    best: { den: 100 }, pets: [], equippedPetUids: [], coins: 100
  };
  const localSave = {
    ...baseSave,
    bag: { d1: 12 }, lockedDice: ['d1:11'],
    rolls: 99, rollCounts: { d1: 99 },
    _cloudBaseVersion: '2026-11-13T22:00:00.000Z'
  };
  const cloudSave = { ...baseSave, lockedDice: [] };
  const { service, writes, getState } = createService({ localSave, cloudSave, baseSave });

  await service.loadCloudSave({ syncAfterLoad: false });
  assert.equal(getState().bag.d1, 12);
  assert.deepEqual(getState().lockedDice, ['d1:11']);

  const synced = await service.syncCloudSave();
  assert.equal(synced, true);
  const saveWrite = writes.find(write => write.name === 'sync_player_game_save_delta');
  assert.deepEqual(saveWrite.args.p_save_patch.bag, { d1: 12 });
  assert.deepEqual(saveWrite.args.p_save_patch.lockedDice, ['d1:11']);
  assert.equal(getState().rolls, 100, 'cloud roll progress remains authoritative');
});

test('authoritative dice sale snapshot updates the local save and cloud baseline', async () => {
  const baseSave = { bag: { d1: 3 }, lockedDice: ['d1:0'], coins: 5, quest: { coinsEarned: 0 }, pets: [], equippedPetUids: [] };
  const { service, getState, storage } = createService({
    localSave: { ...baseSave, _cloudBaseVersion: '2026-11-13T22:00:00.000Z' },
    cloudSave: baseSave, baseSave, baseVersion: '2026-11-13T22:00:00.000Z'
  });
  await service.loadCloudSave({ syncAfterLoad: false, renderAfterLoad: false, skipPendingGrants: true, skipLeaderboards: true });
  const saleSave = { ...baseSave, bag: { d1: 2 }, lockedDice: [], coins: 6, quest: { coinsEarned: 1 } };
  assert.equal(await service.adoptServerSale(saleSave, '2026-11-14T00:00:00.000Z'), true);
  assert.deepEqual(getState().bag, { d1: 2 });
  assert.deepEqual(getState().lockedDice, []);
  assert.equal(getState().coins, 6);
  assert.equal(getState()._cloudBaseVersion, '2026-11-14T00:00:00.000Z');
  const local = JSON.parse(storage.getItem('diceRealmTest_user_user-a'));
  assert.equal(local.coins, 6);
});

test('an older dice sale response cannot overwrite a newer cloud snapshot', async () => {
  const baseSave = { bag: { d1: 3 }, lockedDice: [], coins: 5, quest: { coinsEarned: 0 }, pets: [], equippedPetUids: [] };
  const { service, getState } = createService({
    localSave: { ...baseSave, _cloudBaseVersion: '2026-11-13T22:00:00.000Z' },
    cloudSave: baseSave, baseSave, baseVersion: '2026-11-13T22:00:00.000Z'
  });
  await service.loadCloudSave({ syncAfterLoad: false, renderAfterLoad: false, skipPendingGrants: true, skipLeaderboards: true });
  const newer = { ...baseSave, bag: { d1: 2 }, coins: 6 };
  const older = { ...baseSave, bag: { d1: 1 }, coins: 7 };
  assert.equal(await service.adoptServerSale(newer, '2026-11-14T00:00:00.000Z'), true);
  assert.equal(await service.adoptServerSale(older, '2026-11-13T23:30:00.000Z'), true);
  assert.deepEqual(getState().bag, { d1: 2 });
  assert.equal(getState().coins, 6);
});



test('a delayed roll response cannot restore sold dice or undo newer pet equipment', async () => {
  const pet = { uid: 'pet-equipped-after-roll', id: 'fox', rarity: 'rare' };
  const baseSave = {
    bag: { d1: 3 }, lockedDice: [], coins: 5, quest: { coinsEarned: 0 },
    pets: [pet], equippedPetUids: []
  };
  const { service, getState, storage } = createService({
    localSave: { ...baseSave, _cloudBaseVersion: '2026-11-13T22:00:00.000Z' },
    cloudSave: baseSave, baseSave, baseVersion: '2026-11-13T22:00:00.000Z'
  });
  await service.loadCloudSave({ syncAfterLoad: false, renderAfterLoad: false, skipPendingGrants: true, skipLeaderboards: true });

  const newerSnapshot = {
    ...baseSave, bag: { d1: 2 }, coins: 6, equippedPetUids: [pet.uid]
  };
  const delayedRollSnapshot = {
    ...baseSave, bag: { d1: 3 }, coins: 5, equippedPetUids: []
  };

  assert.equal(await service.adoptServerSale(newerSnapshot, '2026-11-14T00:00:00.000Z'), true);
  assert.equal(await service.adoptServerRoll(delayedRollSnapshot, '2026-11-13T23:59:59.000Z'), true);
  assert.deepEqual(getState().bag, { d1: 2 }, 'sold dice must not reappear');
  assert.deepEqual(getState().equippedPetUids, [pet.uid], 'new equipment must not be undone');
  assert.equal(getState().coins, 6);
  assert.equal(getState()._cloudBaseVersion, '2026-11-14T00:00:00.000Z');
  const local = JSON.parse(storage.getItem('diceRealmTest_user_user-a'));
  assert.deepEqual(local.equippedPetUids, [pet.uid]);
});

test('cloud merge normalizes numeric and string pet UIDs without dropping equipment', async () => {
  const localPet = { uid: 123, id: 'fox', rarity: 'rare' };
  const cloudPet = { uid: '123', id: 'fox', rarity: 'rare' };
  const { service, getState } = createService({
    localSave: {
      bag: { d1: 1 }, pets: [localPet], equippedPetUids: [123], coins: 100
    },
    cloudSave: {
      bag: { d1: 1 }, pets: [cloudPet], equippedPetUids: ['123'], coins: 100
    }
  });
  await service.loadCloudSave({ syncAfterLoad: false });
  assert.deepEqual(getState().pets.map(pet => pet.uid), ['123']);
  assert.deepEqual(getState().equippedPetUids, ['123']);
});

test('cloud merge recognizes numeric-to-string UID changes when an equipped pet is removed', async () => {
  const pet = { uid: '123', id: 'fox', rarity: 'rare' };
  const baseSave = {
    bag: { d1: 1 }, rolls: 10, rollCounts: {}, first: {}, best: {},
    pets: [pet], equippedPetUids: [123]
  };
  const localSave = {
    ...baseSave, equippedPetUids: [], _cloudBaseVersion: '2026-11-13T22:00:00.000Z'
  };
  const cloudSave = { ...baseSave, equippedPetUids: ['123'] };
  const { service, getState } = createService({ localSave, cloudSave, baseSave });
  await service.loadCloudSave({ syncAfterLoad: false });
  assert.deepEqual(getState().equippedPetUids, []);
});


test('a cloud read started before a dice sale cannot restore the sold dice afterward', async () => {
  const baseSave = { bag: { d1: 3 }, lockedDice: [], coins: 5, quest: { coinsEarned: 0 }, pets: [], equippedPetUids: [] };
  let releaseStaleRead;
  let useStaleRead = false;
  const { service, getState } = createService({
    localSave: { ...baseSave, _cloudBaseVersion: '2026-11-13T22:00:00.000Z' },
    cloudSave: baseSave,
    baseSave,
    cloudReadImpl: () => useStaleRead
      ? new Promise(resolve => { releaseStaleRead = resolve; })
      : { data: { save_data: baseSave, updated_at: '2026-11-13T23:00:00.000Z' }, error: null }
  });

  await service.loadCloudSave({ syncAfterLoad: false, renderAfterLoad: false, skipPendingGrants: true, skipLeaderboards: true });
  useStaleRead = true;
  const staleLoad = service.loadCloudSave({ syncAfterLoad: false, renderAfterLoad: false, skipPendingGrants: true, skipLeaderboards: true });
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(typeof releaseStaleRead, 'function', 'the older cloud read should be pending');

  const saleSave = { ...baseSave, bag: { d1: 2 }, coins: 6, quest: { coinsEarned: 1 } };
  assert.equal(await service.adoptServerSale(saleSave, '2026-11-14T00:00:00.000Z'), true);
  releaseStaleRead({ data: { save_data: baseSave, updated_at: '2026-11-13T23:00:00.000Z' }, error: null });
  await staleLoad;

  assert.deepEqual(getState().bag, { d1: 2 });
  assert.equal(getState().coins, 6);
  assert.equal(getState()._cloudBaseVersion, '2026-11-14T00:00:00.000Z');
});


test('a cloud read with the same version but a different snapshot cannot replace a confirmed transaction', async () => {
  const baseSave = { bag: { d1: 3 }, lockedDice: [], coins: 5, quest: { coinsEarned: 0 }, pets: [], equippedPetUids: [] };
  let releaseRead;
  let callCount = 0;
  const { service, getState } = createService({
    localSave: { ...baseSave, _cloudBaseVersion: '2026-11-13T22:00:00.000Z' },
    cloudSave: baseSave,
    baseSave,
    cloudReadImpl: () => {
      callCount++;
      return callCount === 1
        ? { data: { save_data: baseSave, updated_at: '2026-11-13T23:00:00.000Z' }, error: null }
        : new Promise(resolve => { releaseRead = resolve; });
    }
  });
  await service.loadCloudSave({ syncAfterLoad: false, renderAfterLoad: false, skipPendingGrants: true, skipLeaderboards: true });
  const saleSave = { ...baseSave, bag: { d1: 2 }, coins: 6, quest: { coinsEarned: 1 } };
  assert.equal(await service.adoptServerSale(saleSave, '2026-11-14T00:00:00.000Z'), true);
  const staleLoad = service.loadCloudSave({ syncAfterLoad: false, renderAfterLoad: false, skipPendingGrants: true, skipLeaderboards: true });
  await new Promise(resolve => setImmediate(resolve));
  releaseRead({ data: { save_data: baseSave, updated_at: '2026-11-14T00:00:00.000Z' }, error: null });
  await staleLoad;
  assert.deepEqual(getState().bag, { d1: 2 });
  assert.equal(getState().coins, 6);
});


test('an explicit pet unequip is preserved when local dice progress is regressed', async () => {
  const pet = { uid: 'pet-unequip-regressed', id: 'fox', rarity: 'rare' };
  const baseSave = {
    bag: { d1: 1 }, rolls: 100, rollCounts: { d1: 100 },
    first: { d1: '2026-11-10T00:00:00.000Z' }, best: { den: 100 },
    pets: [pet], equippedPetUids: [pet.uid]
  };
  const localSave = {
    ...baseSave,
    rolls: 99,
    rollCounts: { d1: 99 },
    equippedPetUids: [],
    _cloudBaseVersion: '2026-11-13T22:00:00.000Z'
  };
  const cloudSave = { ...baseSave, equippedPetUids: [pet.uid] };
  const { service, getState } = createService({ localSave, cloudSave, baseSave });

  await service.loadCloudSave({ syncAfterLoad: false });

  assert.deepEqual(getState().equippedPetUids, []);
  assert.equal(getState().pets[0].uid, pet.uid);
});


test('an explicit pet equip is preserved when local dice progress is regressed', async () => {
  const pet = { uid: 'pet-equip-regressed', id: 'fox', rarity: 'rare' };
  const baseSave = {
    bag: { d1: 1 }, rolls: 100, rollCounts: { d1: 100 },
    first: { d1: '2026-11-10T00:00:00.000Z' }, best: { den: 100 },
    pets: [pet], equippedPetUids: []
  };
  const localSave = {
    ...baseSave,
    rolls: 99,
    rollCounts: { d1: 99 },
    equippedPetUids: [pet.uid],
    _cloudBaseVersion: '2026-11-13T22:00:00.000Z'
  };
  const cloudSave = { ...baseSave, equippedPetUids: [] };
  const { service, getState } = createService({ localSave, cloudSave, baseSave });

  await service.loadCloudSave({ syncAfterLoad: false });

  assert.deepEqual(getState().equippedPetUids, [pet.uid]);
});
