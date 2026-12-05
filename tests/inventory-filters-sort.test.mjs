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

test('背包種類篩選依全部、一般、天氣、萬聖節、聖誕節順序', () => {
  const labels = ["全部", "一般", "天氣", "萬聖節", "聖誕節"];
  let previous = -1;
  for (const label of labels) {
    const index = inventory.indexOf("label: '" + label + "'");
    assert.ok(index > previous, "missing or out-of-order filter: " + label);
    previous = index;
  }
  assert.doesNotMatch(inventory, /label: '故障'/);
  assert.match(inventory, /item\.weather \|\| item\.glitchBonus/);
  assert.match(inventory, /item\.season === 'christmas' \? 'christmas'/);
  assert.match(inventory, /typeFilter === 'all' \|\| diceKind\(item\) === typeFilter/);
});

test('背包移除指定三種排序，保留倍率分母與首次發現排序', () => {
  assert.doesNotMatch(html, /稀有度：低至高|稀有度：高至低|名稱順序/);
  for (const mode of ['default','multiplier-asc','multiplier-desc','first-asc','first-desc']) {
    assert.ok(html.includes('value="' + mode + '"'));
  }
  assert.doesNotMatch(inventory, /case 'rarity-asc'|case 'rarity-desc'|case 'name-asc'/);
  assert.match(inventory, /case 'multiplier-asc'/);
  assert.match(inventory, /case 'first-desc'/);
});

test('種類循環及出售選取時鎖定控制仍正常', () => {
  assert.match(inventory, /typeCycle\[\(current \+ 1 \+ typeCycle\.length\) % typeCycle\.length\]/);
  assert.match(inventory, /control\.disabled = inventorySellMode/);
  assert.match(inventory, /lockedDiceIndexes\(S, item\.id\)/);
});

test('背包資源快取鍵與首頁及 Service Worker 保持同步', () => {
  const inventoryVersion = script.match(/ui\\/inventory\\.js\\?v=([^'"\\s]+)/)?.[1];
  const styleVersion = html.match(/style\\.css\\?v=([^'"\\s]+)/)?.[1];
  assert.ok(inventoryVersion);
  assert.ok(styleVersion);
  assert.ok(worker.includes('./ui/inventory.js?v=' + inventoryVersion));
  assert.ok(worker.includes('./style.css?v=' + styleVersion));
  assert.match(worker, /CACHE_NAME = 'dice-realm-shell-v\\d+\\.\\d+'/);
  assert.match(css, /\\.inventory-tile \\.tile-chance\\.christmas-gradient/);
});
