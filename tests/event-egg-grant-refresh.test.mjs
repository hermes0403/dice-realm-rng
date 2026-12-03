import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { createCloudSaveService } from '../services/cloud-save.js';

function createHarness({ grantedEggs = 1, previouslyKnownEggs = 0 } = {}) {
  const state = {
    eventEggs: previouslyKnownEggs,
    adminGrantApplied: {},
    potions: { inventory: {} },
    pets: []
  };
  const user = { id: 't0195-event-egg-refresh-user' };
  const storage = new Map();
  const timers = [];
  let refreshCount = 0;
  const documentRef = {
    visibilityState: 'visible',
    getElementById() { return { textContent: '', disabled: false }; },
    addEventListener() {}
  };
  const supabaseClient = {
    from(table) {
      assert.equal(table, 'player_grants');
      return {
        select() { return this; },
        eq() { return this; },
        async maybeSingle() {
          return { data: { dice_grants: { event_egg: grantedEggs } }, error: null };
        }
      };
    }
  };
  const service = createCloudSaveService({
    KEY: 'diceRealmT0195',
    D: [],
    POTIONS: [],
    supabaseClient,
    getState: () => state,
    setState: value => Object.assign(state, value),
    getCurrentUser: () => user,
    fresh: () => ({ potions: { inventory: {} } }),
    normalizeGloves: value => value,
    migrateCurrency: value => value,
    ensurePetData() {},
    restoreAutoSellPrefs() {},
    totalUnique: () => 0,
    getPetIncomePerSecond: () => 0,
    render() {},
    refreshLeaderboards: async () => {},
    onEventEggInventoryChanged() { refreshCount += 1; },
    toast() {},
    openAuth() {},
    showAuthMessage() {},
    timerManager: {
      setTimeout(callback) { const timer = { callback }; timers.push(timer); return timer; },
      clearTimeout(timer) { const index = timers.indexOf(timer); if (index >= 0) timers.splice(index, 1); }
    },
    localStorageRef: {
      getItem(key) { return storage.has(key) ? storage.get(key) : null; },
      setItem(key, value) { storage.set(key, String(value)); },
      removeItem(key) { storage.delete(key); }
    },
    documentRef,
    windowRef: { addEventListener() {} }
  });
  return { service, state, getRefreshCount: () => refreshCount };
}

test('event-egg-only grant changes refresh the pet inventory and report a state change', async () => {
  const harness = createHarness({ grantedEggs: 1, previouslyKnownEggs: 0 });

  const changed = await harness.service.applyPendingGrants(true);

  assert.equal(changed, true);
  assert.equal(harness.state.eventEggs, 1);
  assert.equal(harness.getRefreshCount(), 1);
});

test('unchanged event-egg grants do not trigger redundant inventory refreshes', async () => {
  const harness = createHarness({ grantedEggs: 1, previouslyKnownEggs: 1 });

  const changed = await harness.service.applyPendingGrants(true);

  assert.equal(changed, false);
  assert.equal(harness.state.eventEggs, 1);
  assert.equal(harness.getRefreshCount(), 0);
});

test('script connects cloud grant refreshes to the pet inventory renderer', async () => {
  const script = await readFile(new URL('../script.js', import.meta.url), 'utf8');
  assert.match(script, /onEventEggInventoryChanged:\s*\(\)\s*=>\s*\{\s*try\s*\{\s*petSystem\?\.renderPetsPage\?\.\(\)/);
});
