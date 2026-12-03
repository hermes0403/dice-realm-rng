import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';

const [inventory, css, codex] = await Promise.all([
  readFile(new URL('../ui/inventory.js', import.meta.url), 'utf8'),
  readFile(new URL('../style.css', import.meta.url), 'utf8'),
  readFile(new URL('../ui/codex.js', import.meta.url), 'utf8')
]);

test('背包只對聖誕骰子名稱套用圖鑑紅綠漸層', () => {
  assert.match(inventory, /item\.season === 'christmas'/);
  assert.match(inventory, /tile-name christmas-gradient/);
  assert.match(inventory, /nameStyle = christmasName \? '' :/);
  assert.match(css, /\.inventory-tile \.tile-name\.christmas-gradient/);
  assert.match(css, /linear-gradient\(110deg,#d32f3b 0%,#168b45 100%\)/);
  assert.match(codex, /season === 'christmas'/);
});

test('非聖誕骰子名稱仍沿用原本的單色文字', () => {
  assert.match(inventory, /nameStyle = christmasName \? '' : ` style="color:\$\{color\}"`/);
  assert.match(inventory, /tile-chance" style="color:\$\{color\}"/);
  assert.match(inventory, /tile-icon" style="color:\$\{color\}"/);
});
