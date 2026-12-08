import test from 'node:test';
import assert from 'node:assert/strict';
import { isPetEquipped, togglePetEquipment } from '../systems/pets.js';
import { createGameStateService } from '../core/game-state.js';

test('DOM string UID matches a numeric legacy equipped UID', () => {
  const state = { pets: [{ uid: 123, id: 'fox' }], equippedPetUids: [123] };
  assert.equal(isPetEquipped(state, '123'), true);
  const result = togglePetEquipment(state, '123');
  assert.deepEqual(result, { changed: true, equipped: false, reason: null });
  assert.deepEqual(state.equippedPetUids, []);
});

test('equip normalizes UID and removes stale or duplicate equipped entries', () => {
  const state = { pets: [{ uid: 123 }, { uid: 'pet-b' }], equippedPetUids: [123, 'missing', '123', 'pet-b'] };
  const result = togglePetEquipment(state, '123');
  assert.deepEqual(result, { changed: true, equipped: false, reason: null });
  assert.deepEqual(state.equippedPetUids, ['pet-b']);
});

test('unowned pets cannot be equipped', () => {
  const state = { pets: [], equippedPetUids: [] };
  assert.deepEqual(togglePetEquipment(state, 'not-owned'), { changed: false, equipped: false, reason: 'not_owned' });
  assert.deepEqual(state.equippedPetUids, []);
});

test('the three-pet slot limit remains enforced', () => {
  const state = { pets: [{ uid: 'a' }, { uid: 'b' }, { uid: 'c' }, { uid: 'd' }], equippedPetUids: ['a', 'b', 'c'] };
  assert.deepEqual(togglePetEquipment(state, 'd'), { changed: false, equipped: false, reason: 'limit' });
  assert.deepEqual(state.equippedPetUids, ['a', 'b', 'c']);
});

test('equipped checks compare string representations consistently', () => {
  const state = { pets: [{ uid: 7 }], equippedPetUids: ['7'] };
  assert.equal(isPetEquipped(state, 7), true);
});


test('local save restore normalizes numeric pet UIDs before filtering equipped pets', () => {
  const localStorageRef = {
    getItem() {
      return JSON.stringify({
        bag: { d1: 1 },
        pets: [{ uid: 123, id: 'fox' }],
        equippedPetUids: ['123']
      });
    }
  };
  const service = createGameStateService({
    KEY: 'diceRealmTest', D: [], G: [], POTIONS: [],
    ensurePetData() {},
    getCurrentUser: () => null,
    getState: () => ({}),
    localStorageRef
  });
  const state = service.load();
  assert.equal(state.pets[0].uid, '123');
  assert.deepEqual(state.equippedPetUids, ['123']);
});
