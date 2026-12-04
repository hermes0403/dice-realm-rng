import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';

const [codex, script, worker] = await Promise.all([
  readFile(new URL('../ui/codex.js', import.meta.url), 'utf8'),
  readFile(new URL('../script.js', import.meta.url), 'utf8'),
  readFile(new URL('../sw.js', import.meta.url), 'utf8')
]);

test('聖誕骰子圖鑑顯示實際抽取次數，不再顯示已獲得', () => {
  assert.match(codex, /const rolls = Number\(S\.rollCounts\?\.\[dice\.id\]\) \|\| 0/);
  assert.match(codex, /\$\{discovered \? `抽到 \$\{format\(rolls\)\} 次` : '\?\?\?'} /);
  assert.doesNotMatch(codex, /已獲得/);
});

test('天氣骰子圖鑑只顯示抽取次數，不再顯示 exist 統計', () => {
  assert.match(codex, /\$\{discovered \? `抽到 \$\{format\(rolls\)\} 次` : '\?\?\?'} /);
  assert.doesNotMatch(codex, /exist:|weatherDiceExistCounts|weatherDiceStats/);
  assert.doesNotMatch(script, /get_weather_dice_exist_counts|loadWeatherDiceExistCounts|weatherDiceStats/);
});

test('圖鑑模組資源版本已更新且 Service Worker 使用相同版本', () => {
  const version = '20261204-t0206-codex-roll-count-display';
  assert.ok(script.includes('ui/codex.js?v=' + version));
  assert.ok(worker.includes('./ui/codex.js?v=' + version));
  assert.match(worker, /CACHE_NAME = 'dice-realm-shell-v3\.09'/);
});
