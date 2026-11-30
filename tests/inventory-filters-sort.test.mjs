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

test('背包提供稀有度、種類與倍率／名稱篩選，以及清除篩選', () => {
  for (const id of ['inventoryRarityFilter','inventoryTypeFilter','inventoryMultiplierFilter','clearInventoryFiltersBtn']) {
    assert.match(html, new RegExp('id="' + id + '"'));
  }
  assert.match(html, /data-filter-group="rarity"/);
  assert.match(html, /data-filter-group="type"/);
  assert.doesNotMatch(html, /id="inventoryRarityFilter"<select|id="inventoryTypeFilter"<select/);
  assert.match(inventory, /activeFilter\('rarity'\)/);
  assert.match(inventory, /activeFilter\('type'\)/);
  assert.match(inventory, /aria-pressed/);
  assert.match(inventory, /rarityFilter/);
  assert.match(inventory, /typeFilter/);
  assert.match(inventory, /multiplierQuery/);
  assert.match(inventory, /diceKind\(item\)/);
});

test('背包可依稀有度、倍率、名稱與首次發現時間排序', () => {
  for (const mode of ['rarity-asc','rarity-desc','multiplier-asc','multiplier-desc','name-asc','first-asc','first-desc']) {
    assert.ok(html.includes('value="' + mode + '"'), 'missing sort mode ' + mode);
    assert.ok(inventory.includes("'" + mode + "'"), 'missing sort handler ' + mode);
  }
  assert.match(inventory, /S\.first\?\.\[item\.id\]/);
});

test('出售選取期間鎖定篩選控制，避免隱藏的已選骰子造成誤售', () => {
  assert.match(inventory, /control\.disabled = inventorySellMode/);
  assert.match(inventory, /input\.disabled/);
  assert.match(inventory, /lockedDiceIndexes\(S, item\.id\)/);
});

test('背包工具樣式與模組快取版本一致', () => {
  assert.match(css, /\.inventory-tools/);
  assert.match(css, /\.inventory-filter-chip\.active/);
  assert.ok(css.includes('data-filter-value="mythic"]{--filter-tier:#ff555f}'));
  assert.ok(css.includes('data-filter-value="legendary"]{--filter-tier:#ffc36b}'));
  assert.ok(css.includes('data-filter-value="epic"]{--filter-tier:#b58aff}'));
  assert.ok(css.includes('data-filter-value="rare"]{--filter-tier:#6ea8ff}'));
  assert.match(script, /ui\/inventory\.js\?v=20261201-t0188-t0189-inventory-tools/);
  assert.match(html, /style\.css\?v=20261201-t0188-t0189-inventory-tools/);
  assert.match(worker, /CACHE_NAME = 'dice-realm-shell-v2\.88'/);
  assert.match(worker, /ui\/inventory\.js\?v=20261201-t0188-t0189-inventory-tools/);
  assert.match(worker, /style\.css\?v=20261201-t0188-t0189-inventory-tools/);
});
