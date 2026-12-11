import test from 'node:test';
import assert from 'node:assert/strict';
import { createPresenceService } from '../services/presence.js';

test('presence heartbeat updates only the dedicated presence endpoint', async () => {
  const calls = [];
  let grantChecks = 0;
  let scheduledSyncs = 0;
  const service = createPresenceService({
    supabaseClient: {
      async rpc(name, args) {
        calls.push({ name, args });
        return { data: { updated: true }, error: null };
      }
    },
    getCurrentUser: () => ({ id: 'user-a' }),
    applyPendingGrants: async () => { grantChecks++; return false; },
    scheduleSync() { scheduledSyncs++; }
  });

  await service.heartbeat();

  assert.deepEqual(calls, [{ name: 'touch_player_presence', args: undefined }]);
  assert.equal(grantChecks, 1);
  assert.equal(scheduledSyncs, 0);
});


test('failed presence heartbeat backs off instead of retrying every minute', async () => {
  const originalNow = Date.now;
  let now = 1000000;
  Date.now = () => now;
  let calls = 0;
  const service = createPresenceService({
    supabaseClient: {
      async rpc() {
        calls++;
        return { data: null, error: new Error('database unavailable') };
      }
    },
    getCurrentUser: () => ({ id: 'user-a' }),
    applyPendingGrants: async () => false,
    scheduleSync() {}
  });

  try {
    await service.heartbeat();
    await service.heartbeat();
    assert.equal(calls, 1, 'immediate retry should be suppressed');
    now += 60000;
    await service.heartbeat();
    assert.equal(calls, 2, 'first retry should occur after one minute');
    await service.heartbeat();
    assert.equal(calls, 2, 'second immediate retry should be suppressed');
    now += 119999;
    await service.heartbeat();
    assert.equal(calls, 2, 'second retry should wait two minutes');
    now += 1;
    await service.heartbeat();
    assert.equal(calls, 3, 'second retry should occur after two minutes');
  } finally {
    Date.now = originalNow;
  }
});
