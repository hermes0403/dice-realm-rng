import test from 'node:test';
import assert from 'node:assert/strict';
import { createDiceSaleService } from '../services/dice-sale.js';

function createStorage() {
  const values = new Map();
  return {
    getItem(key) { return values.get(key) ?? null; },
    setItem(key, value) { values.set(key, String(value)); },
    removeItem(key) { values.delete(key); }
  };
}

function createSaleService({ flushResult = true, rpcResult = null, onProgress = () => {} } = {}) {
  const storage = createStorage();
  const calls = [];
  const user = { id: 'user-a' };
  const service = createDiceSaleService({
    KEY: 'diceRealmTest',
    supabaseClient: {
      async rpc(name, args) {
        calls.push({ name, args });
        return {
          data: rpcResult || {
            success: true,
            sold_count: 1,
            coins_added: 1,
            save_data: { bag: {}, coins: 1 },
            updated_at: '2026-12-09T12:00:00.000Z'
          },
          error: null
        };
      }
    },
    getCurrentUser: () => user,
    getDeviceLockId: () => 'device-id-12345678',
    ensureDeviceLock: async () => true,
    flushCloudSave: async () => flushResult,
    adoptServerSale: async () => true,
    localStorageRef: storage,
    randomUUID: () => '123e4567-e89b-42d3-a456-426614174000',
    onProgress
  });
  return { service, calls, storage };
}

test('dice sale reports every stage while the server transaction is running', async () => {
  const progress = [];
  const { service, calls, storage } = createSaleService({
    onProgress: message => progress.push(message)
  });

  const result = await service.sellDice({ d1: 1 });

  assert.equal(result.success, true);
  assert.equal(calls.length, 1);
  assert.equal(calls[0].name, 'sell_owned_dice');
  assert.deepEqual(progress, [
    '核對上一筆…',
    '取得裝置鎖…',
    '同步存檔…',
    '確認出售…',
    '更新背包…'
  ]);
  assert.equal(storage.getItem('diceRealmTest_pending_dice_sale_user-a'), null);
});

test('dice sale stops before the RPC when the cloud save cannot be flushed', async () => {
  const progress = [];
  const { service, calls } = createSaleService({
    flushResult: false,
    onProgress: message => progress.push(message)
  });

  await assert.rejects(service.sellDice({ d1: 1 }), /雲端存檔尚未同步/);
  assert.equal(calls.length, 0);
  assert.deepEqual(progress, [
    '核對上一筆…',
    '取得裝置鎖…',
    '同步存檔…'
  ]);
});
