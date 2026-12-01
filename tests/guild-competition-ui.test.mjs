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
  for (const reward of ['獅子王（黃金）', '天堂藥水 II', '幸運藥水 III', '獅子王', '天堂藥水 I']) {
    assert.ok(ui.includes(reward), '缺少獎勵：' + reward);
  }
  assert.match(ui, /guild_competition_get_overview/);
  assert.match(ui, /guild_competition_get_ranking/);
  assert.match(ui, /admin_start_guild_competition/);
  assert.match(ui, /admin_settle_guild_competition/);
  assert.match(ui, /guild_competition_claim_rewards/);
});

test('獎勵移至排行榜右側的緊湊活動獎勵區，不顯示錯誤倍數', () => {
  assert.match(ui, /rankClass: 'rank-1'/);
  assert.match(ui, /rankClass: 'rank-2'/);
  assert.match(ui, /rankClass: 'rank-3'/);
  assert.match(ui, /rankClass: 'rank-4plus'/);
  assert.match(ui, /guild-competition-ranking-layout/);
  assert.match(ui, /guild-competition-reward-sidebar/);
  assert.doesNotMatch(ui, /×2|guild-competition-reward-quantity/);
  assert.match(css, /guild-competition-reward-sidebar/);
  assert.match(css, /guild-competition-ranking-layout/);
  assert.match(css, /@media\(max-width:760px\)/);
});

test('活動主頁重用既有融合機 DOM，離開後還原原位置', () => {
  assert.match(ui, /id="guildCompetitionFusionMount"/);
  assert.match(ui, /function mountFusionMachine/);
  assert.match(ui, /function restoreFusionMachine/);
  assert.match(ui, /Array\.from\(fusionView\.children\)\.slice\(0, 2\)/);
  assert.match(ui, /mountFusionMachine\(\)/);
  assert.match(ui, /restoreFusionMachine\(\)/);
  assert.match(css, /guild-competition-fusion-mount/);
});

test('點擊獅子王圖片顯示正常與黃金版本每秒收益', () => {
  assert.match(ui, /data-guild-reward-income/);
  assert.match(ui, /variant === 'golden' \? 4800 : 4000/);
  assert.match(ui, /\/s/);
  assert.match(css, /guild-competition-reward-pet/);
});

test('活動獎勵各自使用獨立小卡，頁面採響應式排版', () => {
  assert.match(ui, /guild-competition-reward-item/);
  assert.match(ui, /<img class="guild-competition-reward-image" src=/);
  assert.match(ui, /assets\/items\/potion-heaven-ii\.svg/);
  assert.match(ui, /getPetImage\?\.\(variant === 'golden' \? 'lion_king_golden' : icon\)/);
  assert.match(ui, /data-pet-fallback="lion-king"/);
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


test('活動主頁將我的競賽紀錄放在融合機下方，獎勵說明文字已移除', () => {
  const activity = ui.slice(ui.indexOf('function renderActivity'), ui.indexOf('function renderGameplay'));
  assert.ok(activity.indexOf('guildCompetitionFusionMount') < activity.indexOf('我的競賽紀錄'));
  assert.doesNotMatch(ui, /公會每位符合結算資格的成員，皆可獲得該名次的完整獎勵組合/);
  assert.doesNotMatch(ui, /點擊獅子王可查看收益/);
});


test('競賽個人與公會分數透過 Realtime 廣播更新，且只局部更新成績區', () => {
  assert.match(ui, /guild-competition-scores/);
  assert.match(ui, /guild_score_changed/);
  assert.match(ui, /refreshActivityScores/);
  assert.match(ui, /data-guild-personal-score/);
  assert.match(ui, /data-guild-total-score/);
  assert.match(ui, /data-guild-member-list/);
  assert.match(ui, /memberList\.innerHTML/);
});


test('排行榜即使分數相同也依列表順序連續編號，不共用名次', () => {
  const start = ui.indexOf('function renderRanking');
  const end = ui.indexOf('async function refreshActivityScores', start);
  const ranking = ui.slice(start, end);
  assert.ok(ranking.includes('rows.map((row, index) =>'));
  assert.ok(ranking.includes('(index + 1)'));
  assert.doesNotMatch(ranking, /row\.rank/);
});

test('活動主頁以小字顯示台灣時區的競賽結束時間', () => {
  assert.match(ui, /event\.ends_at/);
  assert.match(ui, /timeZone: 'Asia\/Taipei'/);
  assert.match(ui, /結束時間：/);
  assert.match(ui, /guild-competition-end-time/);
  assert.match(css, /guild-competition-end-time/);
});
