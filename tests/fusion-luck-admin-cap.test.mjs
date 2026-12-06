import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const html = readFileSync(new URL('../index.html', import.meta.url), 'utf8');
const bindings = readFileSync(new URL('../admin/ui-bindings.js', import.meta.url), 'utf8');
const migration = readFileSync(new URL('../docs/migrations/20261206140600_t0220_rarity_weighted_fusion_luck.sql', import.meta.url), 'utf8');

test('admin fusion luck input is capped at 100 without changing global luck or speed limits', () => {
  assert.match(html, /id="adminFusionLuckPercent"[^>]*max="100"/);
  assert.match(html, /id="adminGlobalLuckPercent"[^>]*max="500"/);
  assert.match(html, /id="adminGlobalSpeedPercent"[^>]*max="500"/);
  assert.match(html, /六種寵物稀有度權重提升抽取權重/);
});

test('admin rejects fusion luck above 100 before calling either RPC', async () => {
  const start = bindings.indexOf("document.getElementById('adminApplyGlobalBoostBtn')");
  const end = bindings.indexOf('\n  let guildXpRequestId', start);
  assert.ok(start >= 0 && end > start);
  let handler;
  let rpcCalls = 0;
  const elements = {
    adminApplyGlobalBoostBtn: { disabled: false, addEventListener(_event, callback) { handler = callback; } },
    adminGlobalLuckPercent: { value: '0' },
    adminGlobalSpeedPercent: { value: '0' },
    adminFusionLuckPercent: { value: '101' },
    adminGlobalBoostSeconds: { value: '60' },
    adminGlobalBoostMessage: { textContent: '' }
  };
  const document = { getElementById: id => elements[id] || null };
  new Function('document', 'isAdmin', 'toast', 'supabaseClient', 'setGlobalBoostState',
    'updateGlobalBoostStatus', 'renderRealmActivity', 'render', 'restartAutoInterval', 'confirm',
    bindings.slice(start, end))(
      document, () => true, () => {},
      { rpc: async () => { rpcCalls++; return { data: {}, error: null }; } },
      () => {}, () => {}, () => {}, () => {}, () => {}, () => true
    );
  await handler();
  assert.equal(rpcCalls, 0);
  assert.match(elements.adminGlobalBoostMessage.textContent, /融合運氣需輸入 0 至 100/);
});

test('draft SQL uses the same six rarity coefficients and normalizes server odds', () => {
  for (const [rarity, weight] of Object.entries({
    common: '0.01', rare: '0.05', legendary: '0.10',
    mythic: '0.20', secret: '0.50', eternal: '2.00'
  })) {
    assert.match(migration, new RegExp(`when '\${rarity}' then \${weight.replace('.', '\\.')}\\b`));
  }
  assert.match(migration, /fusion_luck_percent <= 100/);
  assert.match(migration, /p_fusion_luck_percent > 100/);
  assert.match(migration, /v_base_rate \/ v_rarity_total \* 100/);
  assert.doesNotMatch(migration, /v_donor_key|v_target_total|v_applied_percent/);
  assert.match(migration, /has NOT been applied to production/i);
});
