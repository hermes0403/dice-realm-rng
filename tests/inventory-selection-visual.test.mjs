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

test('主頁將資源資訊獨立於自動化設定，近期紀錄固定在頁面最底部且只顯示 10 筆', () => {
  assert.match(html, /<div class="stats home-resource-stats" aria-label="玩家資源">[\s\S]*?id="coinBalance"[\s\S]*?id="bagTotal"/);
  assert.match(html, /<details class="card automation-settings" id="automationSettings"/);
  const automationStart = html.indexOf('id="automationSettings"');
  const automationEnd = html.indexOf('</details>', automationStart);
  const historyStart = html.indexOf('class="card roll-history-card"');
  const homeEnd = html.indexOf('</section>\n<section class="page" id="page-event">');
  assert.ok(automationStart >= 0 && automationEnd > automationStart);
  assert.ok(historyStart > automationEnd && historyStart < homeEnd);
  assert.match(html, /最近 10 次/);
  assert.match(html, /id="rollHistoryList"/);
  assert.doesNotMatch(html.slice(automationStart, automationEnd), /id="coinBalance"|id="bagTotal"|id="bagCapacity"/);
  assert.match(html, /勾選擲到後要自動出售的骰子/);
});
