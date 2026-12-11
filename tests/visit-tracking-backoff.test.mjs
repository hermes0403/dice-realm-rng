import test from 'node:test';
import assert from 'node:assert/strict';
import { createVisitTrackingService } from '../services/visit-tracking.js';

test('failed visit tracking writes back off instead of retrying repeatedly', async () => {
  const originalNow = Date.now;
  const originalStorage = Object.getOwnPropertyDescriptor(globalThis, 'localStorage');
  let now = 1000;
  let writes = 0;
  Date.now = () => now;
  Object.defineProperty(globalThis, 'localStorage', {
    configurable: true,
    value: { getItem: () => 'test-visitor', setItem() {} }
  });
  const service = createVisitTrackingService({
    getCurrentUser: () => null,
    getState: () => ({}),
    supabaseClient: {
      from() {
        return { insert: async () => { writes++; return { error: new Error('database unavailable') }; } };
      }
    },
    timerManager: { setInterval() {}, clearScope() {} }
  });

  try {
    await service.recordGameVisit('visit');
    await service.recordGameVisit('heartbeat');
    assert.equal(writes, 1, 'immediate retry should be suppressed');
    now += 60000;
    await service.recordGameVisit('heartbeat');
    assert.equal(writes, 2, 'first retry should occur after one minute');
    await service.recordGameVisit('visible');
    assert.equal(writes, 2, 'visibility event should also respect the backoff');
  } finally {
    Date.now = originalNow;
    if (originalStorage) Object.defineProperty(globalThis, 'localStorage', originalStorage);
    else delete globalThis.localStorage;
  }
});

test('visit and visibility events share a four-minute minimum interval after success', async () => {
  const originalNow = Date.now;
  const originalStorage = Object.getOwnPropertyDescriptor(globalThis, 'localStorage');
  let now = 1000;
  let writes = 0;
  Date.now = () => now;
  Object.defineProperty(globalThis, 'localStorage', {
    configurable: true,
    value: { getItem: () => 'test-visitor', setItem() {} }
  });
  const service = createVisitTrackingService({
    getCurrentUser: () => null,
    getState: () => ({}),
    supabaseClient: {
      from() {
        return { insert: async () => { writes++; return { error: null }; } };
      }
    },
    timerManager: { setInterval() {}, clearScope() {} }
  });

  try {
    await service.recordGameVisit('visit');
    await service.recordGameVisit('visible');
    await service.recordGameVisit('heartbeat');
    assert.equal(writes, 1, 'duplicate events within four minutes should be suppressed');
    now += 240000;
    await service.recordGameVisit('heartbeat');
    assert.equal(writes, 2, 'event should be recorded after the interval');
  } finally {
    Date.now = originalNow;
    if (originalStorage) Object.defineProperty(globalThis, 'localStorage', originalStorage);
    else delete globalThis.localStorage;
  }
});
