import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';

const read = path => readFile(new URL(path, import.meta.url), 'utf8');
const [ui, html, script, css] = await Promise.all([
  read('../ui/guild-competition.js'),
  read('../index.html'),
  read('../script.js'),
  read('../style.css')
]);

test('主頁提供獨立公會競賽入口與頁面容器', () => {
  assert.match(html, /data-open-guild-competition/);
  assert.match(html, /id="page-guild-competition"/);
  assert.match(script, /ui\/guild-competition\.js/);
});

test('競賽導覽切換為活動主頁、排行榜、玩法與返回', () => {
  for (const label of ['活動主頁', '排行榜', '玩法', '返回']) assert.ok(ui.includes('>' + label + '</button>'));
  assert.match(ui, /data-guild-competition-tab="gameplay"/);
  assert.match(ui, /function renderGameplay/);
  assert.match(ui, /data-guild-competition-close/);
  assert.match(ui, /data-guild-competition-tab/);
  assert.match(ui, /originalMobileNav/);
  assert.match(ui, /originalSideNav/);
});

test('計分倍率與獎勵組合符合棒子確認內容', () => {
  for (const value of ["['初始', 1]", "['稀有', 1.2]", "['傳奇', 1.4]", "['神話', 2]", "['秘密', 3]", "['永恆', 5]"]) {
    assert.ok(ui.includes(value), '缺少倍率：' + value);
  }
  for (const reward of ['獅子王（黃金變異）', '天堂藥水 II', '幸運藥水 III', '獅子王', '天堂藥水 I']) {
    assert.ok(ui.includes(reward), '缺少獎勵：' + reward);
  }
  assert.match(ui, /guild_competition_get_overview/);
  assert.match(ui, /guild_competition_get_ranking/);
  assert.match(ui, /admin_start_guild_competition/);
  assert.match(ui, /admin_settle_guild_competition/);
  assert.match(ui, /guild_competition_claim_rewards/);
});

test('獎勵每種道具各發兩份，名次文字使用清楚的獨立配色', () => {
  assert.match(ui, /rankClass: 'rank-1'/);
  assert.match(ui, /rankClass: 'rank-2'/);
  assert.match(ui, /rankClass: 'rank-3'/);
  assert.match(ui, /rankClass: 'rank-4plus'/);
  assert.equal((ui.match(/, (?:'golden'|'') ,? 2\]/g) || []).length, 10);
  assert.match(ui, /guild-competition-reward-quantity/);
  assert.match(css, /rank-1/);
  assert.match(css, /rank-2/);
  assert.match(css, /rank-3/);
  assert.match(css, /rank-4plus/);
});

test('活動獎勵各自使用獨立小卡，頁面採響應式排版', () => {
  assert.match(ui, /guild-competition-reward-item/);
  assert.match(ui, /<img src=/);
  assert.match(ui, /assets\/items\/potion-heaven-ii\.svg/);
  assert.match(ui, /assets\/pets\/lion-king\.svg/);
  assert.match(ui, /guild-competition-reward-items/);
  assert.match(css, /guild-competition-reward-item/);
  assert.match(css, /@media\(max-width:760px\)/);
});

test('獅子王為神話限定獎勵寵物且有獨立圖鑑美術資產', async () => {
  const pets = await read('../data/pets.js');
  const asset = await read('../assets/pets/lion-king.svg');
  assert.match(pets, /id:'lion_king_mythic',name:'獅子王',icon:'🦁',rarity:'mythic',fusionOnly:false,adminOnly:true,uniqueReward:true/);
  assert.match(pets, /lion_king_mythic:4000/);
  assert.match(ui, /assets\/pets\/lion-king\.svg/);
  assert.match(asset, /<svg/);
});
