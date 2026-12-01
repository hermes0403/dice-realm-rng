import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';

const [html, renderer, dice, state, cloud, worker] = await Promise.all([
  readFile(new URL('../index.html', import.meta.url), 'utf8'),
  readFile(new URL('../ui/main-render.js', import.meta.url), 'utf8'),
  readFile(new URL('../systems/dice.js', import.meta.url), 'utf8'),
  readFile(new URL('../core/game-state.js', import.meta.url), 'utf8'),
  readFile(new URL('../services/cloud-save.js', import.meta.url), 'utf8'),
  readFile(new URL('../sw.js', import.meta.url), 'utf8')
]);

test('主頁資源統計獨立於自動化設定，近期紀錄固定在主頁最底部', () => {
  const statsAt = html.indexOf('home-resource-stats');
  const automationAt = html.indexOf('id="homeAutomationSettings"');
  const historyAt = html.indexOf('id="recentRollHistory"');
  const homeEnd = html.indexOf('</section>', historyAt);
  assert.ok(statsAt >= 0 && statsAt < automationAt);
  assert.ok(historyAt > automationAt && historyAt < homeEnd);
  const automationEnd = html.indexOf('</details>', automationAt);
  const automationMarkup = html.slice(automationAt, automationEnd);
  assert.doesNotMatch(automationMarkup, /coinBalance|bagTotal|bagCapacity/);
  assert.match(html, /最近 10 次/);
});

test('近期擲骰紀錄在新增、本機載入、畫面顯示及雲端存檔時都限制為 10 筆', () => {
  assert.match(dice, /currentState\.rollHistory\.slice\(0, 10\)/);
  assert.match(state, /x\.rollHistory\.filter\(item=>item&&typeof item==='object'&&typeof item\.diceId==='string'\)\.slice\(0,10\)/);
  assert.match(renderer, /S\.rollHistory\.slice\(0, 10\)/);
  assert.match(cloud, /rollHistory: Array\.isArray\(S\.rollHistory\) \? S\.rollHistory\.slice\(0, 10\) : \[\]/);
});

test('主頁樣式與服務工作者快取版本一致', () => {
  const htmlStyleVersion = html.match(/style\.css\?v=([^'"\s]+)/)?.[1];
  const workerStyleVersion = worker.match(/\.\/style\.css\?v=([^'"\s]+)/)?.[1];
  assert.ok(htmlStyleVersion, 'HTML must reference a versioned stylesheet');
  assert.equal(workerStyleVersion, htmlStyleVersion, 'Service Worker must cache the current HTML stylesheet');
  assert.match(worker, /CACHE_NAME = 'dice-realm-shell-v\d+\.\d+'/);
});;
