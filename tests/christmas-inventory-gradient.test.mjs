import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';

const [inventory, css, codex] = await Promise.all([
  readFile(new URL('../ui/inventory.js', import.meta.url), 'utf8'),
  readFile(new URL('../style.css', import.meta.url), 'utf8'),
  readFile(new URL('../ui/codex.js', import.meta.url), 'utf8')
]);

test('聖誕骰子名稱與機率文字共用紅綠漸層', () => {
  assert.match(inventory, /item\.season === 'christmas'/);
  assert.match(inventory, /tile-name christmas-gradient/);
  assert.match(inventory, /tile-chance christmas-gradient/);
  assert.match(css, /\.inventory-tile \.tile-name\.christmas-gradient,\s*\.inventory-tile \.tile-chance\.christmas-gradient/);
  assert.match(css, /linear-gradient\(110deg,#d32f3b 0%,#168b45 100%\)/);
  assert.match(codex, /season === 'christmas'/);
});

test('非聖誕骰子的機率與名稱保留原本顏色', () => {
  assert.match(inventory, /chanceStyle = christmasName \? '' : ` style="color:\$\{color\}"`/);
  assert.match(inventory, /nameStyle = christmasName \? '' : ` style="color:\$\{color\}"`/);
});
