import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';

const [html, inventory, worker, script, css] = await Promise.all([
  readFile(new URL('../index.html', import.meta.url), 'utf8'),
  readFile(new URL('../ui/inventory.js', import.meta.url), 'utf8'),
  readFile(new URL('../sw.js', import.meta.url), 'utf8'),
  readFile(new URL('../script.js', import.meta.url), 'utf8'),
  readFile(new URL('../style.css', import.meta.url), 'utf8')
]);

test('背包只顯示單一種類循環篩選按鈕，不再顯示稀有度與倍率名稱搜尋', () => {
  assert.match(html, /id="inventoryTypeCycleBtn"/);
  for (const label of ['全部','一般','天氣','萬聖節','故障']) assert.ok(inventory.includes(`label: '${label}'`));
  assert.doesNotMatch(html, /inventoryRarityFilter|inventoryMultiplierFilter|倍率／名稱/);
  assert.doesNotMatch(inventory, /rarityFilter|multiplierQuery|inventoryMultiplierFilter/);
  assert.match(inventory, /typeFilter === 'all' \|\| diceKind\(item\) === typeFilter/);
});

test('種類按鈕依全部、一般、天氣、萬聖節、故障順序循環，清除時回到全部', () => {
  assert.match(inventory, /typeCycle\[\(current \+ 1 \+ typeCycle\.length\) % typeCycle\.length\]/);
  assert.match(inventory, /typeCycleButton\.dataset\.filterValue = 'all'/);
  assert.match(inventory, /typeCycleButton\.textContent = '全部'/);
});

test('保留原本排序選項與出售選取時鎖定控制', () => {
  for (const mode of ['default','rarity-asc','rarity-desc','multiplier-asc','multiplier-desc','name-asc','first-asc','first-desc']) {
    assert.ok(html.includes('value="' + mode + '"'));
  }
  assert.match(inventory, /control\.disabled = inventorySellMode/);
  assert.match(inventory, /lockedDiceIndexes\(S, item\.id\)/);
});

test('背包篩選控制維持兩列並更新快取版本', () => {
  assert.match(css, /\.inventory-type-cycle-row/);
  assert.match(css, /\.inventory-sort-row/);
  assert.match(script, /ui\/inventory\.js\?v=20261203-t0201-christmas-inventory-gradient/);
  assert.ok(script.includes('ui/codex.js?v=20261202-christmas-roll-pool'));
  assert.match(html, /style\.css\?v=20261203-t0201-christmas-inventory-gradient/);
  assert.ok(html.includes('script.js?v=20261203-t0201-christmas-inventory-gradient'));
  assert.match(worker, /CACHE_NAME = 'dice-realm-shell-v3\.07'/);
  assert.match(worker, /ui\/inventory\.js\?v=20261203-t0201-christmas-inventory-gradient/);
  assert.ok(worker.includes('ui/codex.js?v=20261202-christmas-roll-pool'));
  assert.match(worker, /style\.css\?v=20261203-t0201-christmas-inventory-gradient/);
  assert.ok(worker.includes('script.js?v=20261203-t0201-christmas-inventory-gradient'));
});
