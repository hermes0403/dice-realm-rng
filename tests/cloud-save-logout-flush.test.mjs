import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';

const [cloudSave, accountActions, script, worker] = await Promise.all([
  readFile(new URL('../services/cloud-save.js', import.meta.url), 'utf8'),
  readFile(new URL('../services/account-actions.js', import.meta.url), 'utf8'),
  readFile(new URL('../script.js', import.meta.url), 'utf8'),
  readFile(new URL('../sw.js', import.meta.url), 'utf8')
]);

test('登出前會重試雲端衝突或同步期間產生的新資料，直到最新快照確認同步', () => {
  const flushStart = cloudSave.indexOf('async function flushCloudSave()');
  const flushEnd = cloudSave.indexOf('\n  let exitFlushPromise', flushStart);
  assert.ok(flushStart >= 0 && flushEnd > flushStart, 'flushCloudSave function exists');
  const flush = cloudSave.slice(flushStart, flushEnd);
  assert.match(flush, /for \(let attempt = 0; attempt < 4; attempt\+\+\)/);
  assert.match(flush, /valuesEqual\(savePayload\(\), lastSyncedPayload\)/);
  assert.match(flush, /saved === true && !hasUnsyncedChanges && !cloudSyncPending/);
  assert.match(flush, /cloud-save-flush-retry/);
  assert.match(flush, /Date\.now\(\) \+ 17000/);
});

test('雲端同步卡住時仍以本機存檔完成登出，且只登出目前裝置', () => {
  assert.match(accountActions, /Promise\.race\([\s\S]*?flushCloudSave\(\)[\s\S]*?7000/);
  assert.match(accountActions, /await supabaseClient\.auth\.signOut\(\{ scope: 'local' \}\)/);
  assert.match(accountActions, /已登出；雲端同步尚未確認，最新進度已先保存在此裝置/);
  assert.doesNotMatch(accountActions, /flushCloudSave\(\)[\s\S]{0,500}removeItem\(KEY\)/);
});

test('雲端存檔模組與 Service Worker 快取版本一致', () => {
  assert.match(script, /services\/cloud-save\.js\?v=20261208-t0236-monotonic-save-snapshots/);
  assert.match(worker, /CACHE_NAME = 'dice-realm-shell-v\d+\.\d+'/);
  assert.match(worker, /services\/cloud-save\.js\?v=20261208-t0236-monotonic-save-snapshots/);
});
