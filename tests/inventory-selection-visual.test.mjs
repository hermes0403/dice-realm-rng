import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';

const inventory = await readFile(new URL('../ui/inventory.js', import.meta.url), 'utf8');
const styles = await readFile(new URL('../style.css', import.meta.url), 'utf8');
const html = await readFile(new URL('../index.html', import.meta.url), 'utf8');

test('出售模式明確標示逐顆選取，且取消後同步移除選取狀態', () => {
  assert.match(inventory, /tile\.classList\.toggle\('is-sell-selected',\s*selected\)/);
  assert.match(inventory, /data-sell-index="\$\{n\}"/);
  assert.match(inventory, /input\.dataset\.sellSelect\s*\+\s*':'\s*\+\s*input\.dataset\.sellIndex/);
  assert.match(inventory, /remaining\.has\(key\)/);
  assert.match(styles, /\.inventory-tile\.is-sell-selected/);
  assert.match(styles, /\.inventory-tile\.is-sell-selected::after/);
  assert.match(styles, /content:"✓"/);
});

test('主頁自動化設定保留自動出售選項，金錢與背包數量獨立顯示', () => {
  assert.match(html, /<h3>自動出售<\/h3>/);
  assert.match(html, /<summary><span><b>自動化設定<\/b>/);
  assert.match(html, /id="autoSellDiceOptions"/);
  assert.match(html, /勾選擲到後要自動出售的骰子/);
  assert.match(html, /id="coinBalance"/);
  assert.match(html, /id="bagTotal"/);
  assert.doesNotMatch(html, /id="bagCapacity"/);
  assert.ok(html.indexOf('home-resource-stats') < html.indexOf('autoSellDiceOptions'), 'resource stats must remain outside and before automation settings');
});;
