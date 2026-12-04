import test from 'node:test';
import assert from 'node:assert/strict';
import { createGloveUI } from '../ui/gloves.js';

function harness(rpcHandler) {
  const state = { bag: { xmas1: 1, xmas2: 1, xmas3: 1, xmas4: 1, xmas5: 1, d1: 1 }, gloves: { g0: 1 }, items: {}, coins: 0, equipped: 'g0', quest: { craft: 0 } };
  const elements = new Map();
  let clickHandler;
  const documentRef = {
    getElementById(id) {
      if (!elements.has(id)) elements.set(id, { textContent: '', innerHTML: '', style: {} });
      return elements.get(id);
    },
    addEventListener(type, handler) { if (type === 'click') clickHandler = handler; }
  };
  const calls = [];
  const messages = [];
  const dice = [
    { id: 'd1', name: '初始骰子', den: 2, icon: '⚄' },
    { id: 'xmas1', name: '雪花骰子', den: 1237, icon: '❄️' },
    { id: 'xmas2', name: '聖誕鈴鐺骰子', den: 8763, icon: '🔔' },
    { id: 'xmas3', name: '糖果手杖骰子', den: 34817, icon: '🍬' },
    { id: 'xmas4', name: '聖誕樹骰子', den: 147293, icon: '🎄' },
    { id: 'xmas5', name: '馴鹿骰子', den: 983621, icon: '🦌' },
    { id: 'd2', name: '微光骰子', den: 4, icon: '✧' }
  ];
  const base = { id: 'g0', name: '基礎手套', icon: '🧤', luck: 0, speed: 0, desc: '' };
  const weather = { id: 'g7', name: '天氣轉換器', icon: '🌦️', luck: 0, speed: 0, desc: '', recipe: [] };
  const ui = createGloveUI({
    getState: () => state, D: dice, G: [base, weather],
    supabaseClient: { async rpc(name, args) { calls.push({ name, args }); return rpcHandler(name, args, state); } },
    getCurrentUser: () => ({ id: 'test-user' }),
    byId: id => dice.find(d => d.id === id),
    glove: () => base, currentGlove: () => base,
    format: String, formatWalletScientific: String, save() {}, flushCloudSave: async () => true,
    adoptServerBag(bag) { state.bag = { ...bag }; return true; },
    render() {}, toast: message => messages.push(message), rewardText: () => '',
    grantAchievementReward() {}, showAchievementPopup() {}, checkAchievements() {}, logCraft() {},
    KEY: 'test', userSaveKey: 'test', documentRef, confirmAction: () => true, openAuth() {}
  });
  function click(selector, dataset = {}) {
    return clickHandler({ target: { nodeType: 1, closest(candidate) { return candidate === selector ? { dataset } : null; } }, preventDefault() {} });
  }
  return { ui, state, elements, calls, messages, click };
}

test('Christmas converter workshop hides odds and displays its five material slots', async () => {
  const h = harness(async name => {
    if (name === 'get_christmas_dice_converter_status') return { data: { owned: false, materials: {} }, error: null };
    if (name === 'get_time_crystal_status') return { data: { owned: false, materials: {} }, error: null };
    throw new Error('Unexpected RPC ' + name);
  });
  await h.ui.loadChristmasConverterStatus(true);
  h.ui.setupGloveUI();
  h.ui.renderGloves();
  let html = h.elements.get('itemWorkshopList').innerHTML;
  assert.match(html, /data-christmas-converter-toggle/);
  assert.doesNotMatch(html, /50%|35%|13%|1\.7%|0\.28%|0\.02%/);
  h.click('[data-christmas-converter-toggle]');
  h.ui.renderGloves();
  html = h.elements.get('itemWorkshopList').innerHTML;
  for (const slot of ['snowflake', 'bell', 'candy_cane', 'christmas_tree', 'reindeer']) {
    assert.match(html, new RegExp('data-christmas-material-add="' + slot + '"'));
  }
});

test('Christmas converter consumes a selected material and converts 1/2 through the server RPC', async () => {
  let materials = { snowflake: 'xmas1', bell: 'xmas2', candy_cane: 'xmas3', christmas_tree: 'xmas4', reindeer: 'xmas5' };
  let owned = true;
  const h = harness(async (name, args) => {
    if (name === 'get_christmas_dice_converter_status') return { data: { owned, materials, cooldown_until: null }, error: null };
    if (name === 'get_time_crystal_status') return { data: { owned: false, materials: {} }, error: null };
    if (name === 'use_christmas_dice_converter') {
      assert.deepEqual(args, undefined);
      return { data: { ok: true, bag: { d2: 1 }, updated_at: '2026-12-05T00:00:00Z', result_id: 'd2', result_den: 4, rarity: 'common', rarity_color: '#9ca3af', cooldown_until: '2026-12-05T01:00:00Z' }, error: null };
    }
    throw new Error('Unexpected RPC ' + name);
  });
  await h.ui.loadChristmasConverterStatus(true);
  h.ui.setupGloveUI();
  h.ui.renderGloves();
  h.click('[data-christmas-use-open]');
  h.click('[data-christmas-use-select]', { christmasUseSelect: 'd1' });
  await h.click('[data-christmas-use-confirm]');
  assert.ok(h.calls.some(call => call.name === 'use_christmas_dice_converter'));
  assert.deepEqual(h.state.bag, { d2: 1 });
  const html = h.elements.get('itemWorkshopList').innerHTML;
  assert.match(html, /恭喜 1\/2 轉換成 1\/4/);
  assert.match(html, /common/);
  assert.doesNotMatch(html, /50%|35%|13%|1\.7%|0\.28%|0\.02%/);
});

test('Christmas converter deposits exactly one selected seasonal die using the authenticated RPC', async () => {
  let materials = {};
  const h = harness(async (name, args) => {
    if (name === 'get_christmas_dice_converter_status') return { data: { owned: false, materials }, error: null };
    if (name === 'get_time_crystal_status') return { data: { owned: false, materials: {} }, error: null };
    if (name === 'deposit_christmas_dice_converter_material') {
      assert.deepEqual(args, { p_die_id: 'xmas1', p_expected_user_id: 'test-user' });
      materials = { snowflake: 'xmas1' };
      return { data: { ok: true, bag: { xmas2: 1, xmas3: 1, xmas4: 1, xmas5: 1, d1: 1 }, materials, updated_at: '2026-12-05T00:00:00Z' }, error: null };
    }
    throw new Error('Unexpected RPC ' + name);
  });
  await h.ui.loadChristmasConverterStatus(true);
  h.ui.setupGloveUI();
  h.ui.renderGloves();
  h.click('[data-christmas-converter-toggle]');
  h.click('[data-christmas-material-add]', { christmasMaterialAdd: 'snowflake' });
  h.click('[data-christmas-material-select]', { christmasMaterialSelect: 'xmas1' });
  await h.click('[data-christmas-material-confirm]');
  assert.ok(h.calls.some(call => call.name === 'deposit_christmas_dice_converter_material'));
  assert.equal(h.state.bag.xmas1, undefined);
  assert.equal(h.state.bag.xmas2, 1);
  assert.equal(h.messages.includes('材料已投入工坊'), true);
});
