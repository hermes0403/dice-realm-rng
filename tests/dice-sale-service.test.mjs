import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { createDiceSaleService, normalizeDiceSaleCounts } from '../services/dice-sale.js';

const UUID_A = '11111111-1111-4111-8111-111111111111';
const UUID_B = '22222222-2222-4222-8222-222222222222';

function makeStorage() {
  const values = new Map();
  return {
    getItem: key => values.has(key) ? values.get(key) : null,
    setItem: (key, value) => values.set(key, String(value)),
    removeItem: key => values.delete(key),
    values
  };
}

function makeSaleResult(overrides = {}) {
  return {
    success: true,
    duplicate: false,
    sold_count: 1,
    coins_added: 1,
    coins: 10,
    save_data: { bag: {}, lockedDice: [], coins: 10, quest: { coinsEarned: 1 } },
    updated_at: '2026-12-07T08:00:00.000Z',
    ...overrides
  };
}

function makeService({ rpc, ids = [UUID_A], calls = [], storage = makeStorage() } = {}) {
  let currentUser = { id: 'user-1' };
  const service = createDiceSaleService({
    KEY: 'dice-test',
    supabaseClient: {
      rpc: async (name, args) => {
        calls.push({ type: 'rpc', name, args });
        return rpc ? rpc(name, args) : { data: makeSaleResult(), error: null };
      }
    },
    getCurrentUser: () => currentUser,
    getDeviceLockId: () => 'dev_12345678',
    ensureDeviceLock: async () => { calls.push({ type: 'lock' }); return true; },
    flushCloudSave: async () => { calls.push({ type: 'flush' }); return true; },
    adoptServerSale: async (saveData, updatedAt) => {
      calls.push({ type: 'adopt', saveData, updatedAt });
      return true;
    },
    localStorageRef: storage,
    randomUUID: () => ids.shift() || UUID_B
  });
  return { service, calls, storage, setUser: user => { currentUser = user; } };
}

test('normalizes sale counts and rejects malformed or excessive requests', () => {
  assert.deepEqual(normalizeDiceSaleCounts({ d2: 2, d1: 1 }), { d1: 1, d2: 2 });
  assert.throws(() => normalizeDiceSaleCounts([]), /出售清單格式錯誤/);
  assert.throws(() => normalizeDiceSaleCounts({ d1: 0 }), /有效整數/);
  assert.throws(() => normalizeDiceSaleCounts({ d1: 1.5 }), /有效整數/);
  assert.throws(() => normalizeDiceSaleCounts({ d1: 200, d2: 1 }), /最多出售 200/);
});

test('flushes cloud state before the first server sale and adopts only the server snapshot', async () => {
  const { service, calls, storage } = makeService();
  const result = await service.sellDice({ d1: 1, d2: 1 });
  assert.equal(result.success, true);
  assert.deepEqual(calls.map(call => call.type), ['lock', 'flush', 'rpc', 'adopt']);
  const rpcCall = calls.find(call => call.type === 'rpc');
  assert.equal(rpcCall.name, 'sell_owned_dice');
  assert.equal(rpcCall.args.p_device_id, 'dev_12345678');
  assert.deepEqual(rpcCall.args.p_dice_counts, { d1: 1, d2: 1 });
  assert.equal(storage.getItem('dice-test_pending_dice_sale_user-1'), null);
});

test('retries an ambiguous network failure with the same idempotency key and payload', async () => {
  let attempt = 0;
  const { service, calls, storage } = makeService({
    rpc: async () => {
      attempt++;
      return attempt === 1
        ? { data: null, error: { message: 'network unavailable' } }
        : { data: makeSaleResult({ duplicate: true }), error: null };
    }
  });
  await assert.rejects(service.sellDice({ d1: 1 }), /network unavailable/);
  const pending = JSON.parse(storage.getItem('dice-test_pending_dice_sale_user-1'));
  const result = await service.sellDice({ d1: 1 });
  const rpcCalls = calls.filter(call => call.type === 'rpc');
  assert.equal(result.duplicate, true);
  assert.equal(rpcCalls.length, 2);
  assert.equal(rpcCalls[0].args.p_request_id, pending.request_id);
  assert.equal(rpcCalls[1].args.p_request_id, pending.request_id);
  assert.deepEqual(rpcCalls[1].args.p_dice_counts, pending.dice_counts);
  assert.equal(calls.filter(call => call.type === 'flush').length, 1);
  assert.equal(storage.getItem('dice-test_pending_dice_sale_user-1'), null);
});

test('resolves an earlier ambiguous sale before submitting a different selection', async () => {
  let attempt = 0;
  const { service, calls } = makeService({
    ids: [UUID_A, UUID_B],
    rpc: async () => {
      attempt++;
      if (attempt === 1) return { data: null, error: { message: 'network unavailable' } };
      return { data: makeSaleResult({ sold_count: 1, duplicate: attempt === 2 }), error: null };
    }
  });
  await assert.rejects(service.sellDice({ d1: 1 }), /network unavailable/);
  await service.sellDice({ d2: 1 });
  const rpcCalls = calls.filter(call => call.type === 'rpc');
  assert.equal(rpcCalls.length, 3);
  assert.equal(rpcCalls[0].args.p_request_id, UUID_A);
  assert.equal(rpcCalls[1].args.p_request_id, UUID_A);
  assert.equal(rpcCalls[2].args.p_request_id, UUID_B);
  assert.deepEqual(rpcCalls[1].args.p_dice_counts, { d1: 1 });
  assert.deepEqual(rpcCalls[2].args.p_dice_counts, { d2: 1 });
});

test('clears a pending request after a definitive server validation error', async () => {
  let attempt = 0;
  const { service, storage } = makeService({
    ids: [UUID_A, UUID_B],
    rpc: async () => {
      attempt++;
      return attempt === 1
        ? { data: null, error: { code: '22023', message: 'invalid_dice_sale_counts' } }
        : { data: makeSaleResult(), error: null };
    }
  });
  await assert.rejects(service.sellDice({ d1: 1 }), /invalid_dice_sale_counts/);
  assert.equal(storage.getItem('dice-test_pending_dice_sale_user-1'), null);
  await service.sellDice({ d1: 1 });
  assert.equal(attempt, 2);
});

test('does not call the sale RPC when the device lock cannot be acquired', async () => {
  const calls = [];
  const storage = makeStorage();
  const service = createDiceSaleService({
    KEY: 'dice-test',
    supabaseClient: { rpc: async () => { calls.push('rpc'); return { data: makeSaleResult(), error: null }; } },
    getCurrentUser: () => ({ id: 'user-1' }),
    getDeviceLockId: () => 'dev_12345678',
    ensureDeviceLock: async () => false,
    flushCloudSave: async () => { calls.push('flush'); return true; },
    adoptServerSale: () => true,
    localStorageRef: storage,
    randomUUID: () => UUID_A
  });
  await assert.rejects(service.sellDice({ d1: 1 }), /無法取得裝置鎖定/);
  assert.deepEqual(calls, []);
  assert.equal(storage.getItem('dice-test_pending_dice_sale_user-1'), null);
});

test('database migration enforces atomic inventory, lock, price and idempotency checks', () => {
  const sql = readFileSync(new URL('../docs/migrations/20261207084500_t0228_dice_sale_jsonb_key_count_fix.sql', import.meta.url), 'utf8');
  assert.match(sql, /create table if not exists private\.player_dice_sale_requests/i);
  assert.match(sql, /primary key \(user_id, request_id\)/i);
  assert.match(sql, /from public\.game_saves gs[\s\S]*for update/i);
  assert.match(sql, /v_existing_payload is distinct from p_dice_counts/i);
  assert.match(sql, /from public\.account_device_locks[\s\S]*for update/i);
  assert.match(sql, /dice_sale_insufficient_unlocked/i);
  assert.match(sql, /v_coin_multiplier := greatest\(1, least\(5000/i);
  assert.match(sql, /update public\.game_saves[\s\S]*insert into public\.player_profiles/i);
  assert.match(sql, /grant execute on function public\.sell_owned_dice\(uuid, text, jsonb\) to authenticated/i);
  assert.doesNotMatch(sql, /p_price|p_coins_added|p_new_bag/i);
});
