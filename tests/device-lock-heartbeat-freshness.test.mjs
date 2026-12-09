import test from 'node:test';
import assert from 'node:assert/strict';
import { isDeviceLockFresh, isDeviceLockHeartbeatActive } from '../services/device-lock.js';

test('device lock is treated as stale before the server 45-second lease expires', () => {
  const now = 100_000;
  assert.equal(isDeviceLockFresh(now - 34_999, now), true);
  assert.equal(isDeviceLockFresh(now - 35_000, now), false);
  assert.equal(isDeviceLockFresh(now - 44_999, now), false);
});

test('missing, invalid, or future heartbeat timestamps are never trusted', () => {
  const now = 100_000;
  assert.equal(isDeviceLockFresh(0, now), false);
  assert.equal(isDeviceLockFresh(Number.NaN, now), false);
  assert.equal(isDeviceLockFresh('not-a-time', now), false);
  assert.equal(isDeviceLockFresh(now + 1, now), false);
});


test('server device lock is active only while its heartbeat is fresh', () => {
  const now = 200_000;
  assert.equal(isDeviceLockHeartbeatActive(true, true, now - 20_000, now), true);
  assert.equal(isDeviceLockHeartbeatActive(true, true, now - 45_000, now), false);
  assert.equal(isDeviceLockHeartbeatActive(true, false, now - 1_000, now), false);
  assert.equal(isDeviceLockHeartbeatActive(false, true, now - 1_000, now), false);
});
