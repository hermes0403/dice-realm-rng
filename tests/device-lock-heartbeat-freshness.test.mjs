import test from 'node:test';
import assert from 'node:assert/strict';
import { isDeviceLockFresh } from '../services/device-lock.js';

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


test('roll actions require a locally fresh heartbeat, not merely a running timer', async () => {
  const { readFile } = await import('node:fs/promises');
  const source = await readFile(new URL('../services/device-lock.js', import.meta.url), 'utf8');
  assert.match(source, /isHeartbeatActive:\s*\(\)\s*=>\s*heartbeatTimer !== null && lockHeld && isDeviceLockFresh\(lastHeartbeatAt\)/);
});
