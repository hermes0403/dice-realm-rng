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
  for (const reward of ['黃金餘燼龍', '黃金餘燼龍', '餘燼龍', '天堂藥水 II', '天堂藥水 I']) {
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


test('活動主頁不再嵌入融合機，直接顯示競賽紀錄', () => {
  const activity = ui.slice(ui.indexOf('function renderActivity'), ui.indexOf('function renderGameplay'));
  assert.ok(activity.indexOf('我的競賽紀錄') >= 0);
  assert.doesNotMatch(ui, /mountFusionMachine|guildCompetitionFusionMount|restoreFusionMachine|data-guild-competition-fusion/);
  assert.doesNotMatch(ui, /透過合成取得成績/);
  assert.match(ui, /競賽頁僅顯示既有紀錄與排名，不提供融合機操作/);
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
  assert.match(ui, /displayEvent\.ends_at/);
  assert.match(ui, /timeZone: 'Asia\/Taipei'/);
  assert.match(ui, /結束時間：/);
  assert.match(ui, /guild-competition-end-time/);
  assert.match(css, /guild-competition-end-time/);
});


test('稀有骰子競賽使用獨立活動名稱、分母計分與天堂藥水排除規則', () => {
  assert.match(ui, /GUILD RAREST DICE COMPETITION/);
  assert.match(ui, /公會稀有骰子競賽/);
  assert.match(ui, /best_denominator/);
  assert.match(ui, /best_dice_name/);
  assert.match(ui, /天堂藥水 I、II、III 不列入計分/);
  assert.match(ui, /p_competition_type: 'rarest_dice'/);
  assert.match(ui, /1\/16,384/);
  assert.match(ui, /19,456 分/);
});

test('稀有骰子競賽顯示五個名次區間的新獎勵，不沿用獅子王圖像', () => {
  const start = ui.indexOf("if (competitionType === 'rarest_dice')");
  const end = ui.indexOf('return REWARD_PACKAGES.map(pack =>', start);
  const rarestRewards = ui.slice(start, end);
  for (const reward of ['黃金餘燼龍', '黃金餘燼龍', '餘燼龍', '天堂藥水 II', '天堂藥水 I', '第 5 名起']) {
    assert.ok(rarestRewards.includes(reward), '缺少獎勵：' + reward);
  }
  assert.doesNotMatch(rarestRewards, /lion_king|lion-king/);
  for (const id of ['guild_rarest_gold_a', 'guild_rarest_a']) assert.ok(rarestRewards.includes(id), '缺少正式寵物 ID：' + id);
  assert.match(rarestRewards, /assets\/pets\/ember-dragon\.webp/);
  assert.match(rarestRewards, /sepia\(1\) saturate\(1\.8\)/);
});

test('舊重量競賽保留獨立顯示分支，公會競賽不再掛載融合機', () => {
  assert.match(ui, /GUILD WEIGHT COMPETITION/);
  assert.match(ui, /RARITY_MULTIPLIERS/);
  assert.doesNotMatch(ui, /if \(!isRarestDiceCompetition\(data\?\.event\)\) mountFusionMachine\(\)/);
  assert.match(ui, /function isRarestDiceCompetition/);
});


test('稀有骰子競賽在伺服器權威計分未就緒前禁止管理員開始', () => {
  assert.match(ui, /rarest_dice_scoring_ready === true/);
  assert.match(ui, /伺服器權威擲骰與藥水資格驗證尚未就緒/);
  assert.match(ui, /adminControlsMarkup\(event, data\)/);
});


test('稀有骰子計分 migration 僅接受可信交易呼叫並以伺服器目錄驗證分母', async () => {
  const migration = await read('../docs/migrations/20261206120000_guild_rarest_dice_competition.sql');
  assert.match(migration, /from private\.pet_fusion_dice_catalog\s+where dice_id=p_dice_id/);
  assert.match(migration, /revoke all on function private\.guild_competition_record_dice_roll\(uuid,uuid,text,text\) from public,anon,authenticated/);
  assert.match(migration, /grant execute on function private\.guild_competition_record_dice_roll\(uuid,uuid,text,text\) to service_role/);
  assert.doesNotMatch(migration, /auth\.role\(\)\s*<>\s*'service_role'/);
  assert.match(migration, /unique \(event_id, user_id, roll_request_id\)/);
  assert.match(migration, /excluded\.best_denominator>coalesce\(public\.guild_competition_scores\.best_denominator,0\)/);
  assert.match(migration, /if p_heaven_potion_mode is not null then[\s\S]*?reason','heaven_potion_active'/);
});

test('未接通伺服器權威擲骰前，稀有骰子競賽不能開賽或沿用舊獎勵結算', async () => {
  const migration = await read('../docs/migrations/20261206120000_guild_rarest_dice_competition.sql');
  assert.match(migration, /rarest_dice_scoring_ready',false/);
  assert.match(migration, /rarest_dice_scoring_not_ready/);
  assert.match(migration, /rarest_dice_reward_settlement_not_ready/);
});


test('舊重量融合計分只寫入重量競賽，不會污染稀有骰子競賽', async () => {
  const migration = await read('../docs/migrations/20261206120000_guild_rarest_dice_competition.sql');
  const start = migration.indexOf('create or replace function private.guild_competition_record_score(');
  const end = migration.indexOf('$function$;', start) + '$function$;'.length;
  const weightRecorder = migration.slice(start, end);
  assert.match(weightRecorder, /competition_type='weight'/);
  assert.match(weightRecorder, /no_active_weight_event/);
});


test('稀有骰子競賽五個名次的獎勵配對完全符合棒子指定內容', () => {
  const start = ui.indexOf("if (competitionType === 'rarest_dice')");
  const end = ui.indexOf('return REWARD_PACKAGES.map(pack =>', start);
  const block = ui.slice(start, end);
  const expected = [
    ["第 1 名", "黃金餘燼龍", "天堂藥水 II", "天堂藥水 I", "1500 XP"],
    ["第 2 名", "黃金餘燼龍", "天堂藥水 II", "天堂藥水 I", "1000 XP"],
    ["第 3 名", "餘燼龍", "天堂藥水 II", "700 XP"],
    ["第 4 名", "天堂藥水 II", "400 XP"],
    ["第 5 名起", "天堂藥水 I", "100 XP"]
  ];
  for (const [rank, ...items] of expected) {
    const startAt = block.indexOf("rank: '" + rank + "'");
    assert.notEqual(startAt, -1, '缺少名次：' + rank);
    const nextAt = block.indexOf("{ rank:", startAt + 1);
    const card = block.slice(startAt, nextAt === -1 ? block.length : nextAt);
    for (const item of items) assert.ok(card.includes(item), rank + ' 缺少 ' + item);
  }
  assert.doesNotMatch(block, /幸運藥水|獅子王|lion_king|lion-king/);
});

test('舊重量競賽結算後，競賽主頁與玩法預設切換為稀有骰子，且不混用舊分數', () => {
  assert.match(ui, /function isLegacySettledWeightEvent/);
  assert.match(ui, /return !\['active', 'scheduled', 'ended'\]\.includes\(event\.status\)/);
  assert.match(ui, /const displayEvent = isLegacySettledWeight \? \{\} : event/);
  assert.match(ui, /const personal = isLegacySettledWeight \? \{\} : \(data\?\.personal \|\| \{\}\)/);
  assert.match(ui, /const legacyWeightHistory = isLegacySettledWeightEvent\(data\?\.event\)/);
  assert.match(ui, /const hasRarestDiceEvent = \['rarest_dice', 'guild_rarest_dice'\]/);
  assert.match(ui, /const rows = hasRarestDiceEvent && Array\.isArray\(data\.guilds\) \? data\.guilds : \[\]/);
  assert.match(ui, /const members = hasRarestDiceEvent && Array\.isArray\(data\.my_guild_members\)/);
});

test('稀有骰子排行榜使用新活動分數，並顯示五個名次獎勵區間', () => {
  const start = ui.indexOf('function renderRanking');
  const end = ui.indexOf('async function refreshActivityScores', start);
  const ranking = ui.slice(start, end);
  assert.match(ranking, /hasRarestDiceEvent/);
  assert.match(ranking, /const rows = hasRarestDiceEvent && Array\.isArray\(data\.guilds\) \? data\.guilds : \[\]/);
  assert.match(ranking, /GUILD RAREST DICE LEADERBOARD/);
  assert.match(ranking, /個人最高稀有骰子分母加總/);
  assert.match(ui, /best_denominator/);
  assert.match(ranking, /memberRowsMarkup\(members, competitionType\)/);
  assert.match(ranking, /rewardMarkup\(competitionType\)/);
  const rewardStart = ui.indexOf("if (competitionType === 'rarest_dice')");
  const rewardEnd = ui.indexOf('return REWARD_PACKAGES.map(pack =>', rewardStart);
  const rewards = ui.slice(rewardStart, rewardEnd);
  for (const rank of ['第 1 名', '第 2 名', '第 3 名', '第 4 名', '第 5 名起']) {
    assert.ok(rewards.includes("rank: '" + rank + "'"), '排行榜獎勵缺少 ' + rank);
  }
  assert.doesNotMatch(rewards, /lion_king|lion-king/);
});


test('稀有骰子競賽五個名次的 XP 獎勵正確顯示並發放為公會經驗', async () => {
  for (const [rank, xp] of [['第 1 名', 1500], ['第 2 名', 1000], ['第 3 名', 700], ['第 4 名', 400], ['第 5 名起', 100]]) {
    assert.ok(ui.includes("rank: '" + rank + "'"), '缺少 ' + rank);
    assert.ok(ui.includes("'" + xp + " XP', 'xp'"), '缺少 ' + xp + ' XP 顯示');
  }
  const migration = await read('../docs/migrations/20261206190000_t0221_rarest_dice_rewards.sql');
  assert.match(migration, /guild_competition_guild_xp_grants/);
  assert.match(migration, /when r\.final_rank=1 then 1500/);
  assert.match(migration, /when r\.final_rank=2 then 1000/);
  assert.match(migration, /when r\.final_rank=3 then 700/);
  assert.match(migration, /when r\.final_rank=4 then 400/);
  assert.match(migration, /else 100/);
  assert.match(migration, /private\.add_guild_xp\(v_xp_award\.guild_id,v_xp_award\.xp_amount\)/);
});


test('稀有骰子活動獎勵使用與圖鑑一致的餘燼龍圖片及變異濾鏡', () => {
  assert.match(ui, /\.\/assets\/pets\/ember-dragon\.webp/);
  assert.match(ui, /sepia\(1\) saturate\(1\.8\) hue-rotate\(350deg\)/);
  assert.match(ui, /isEmberDragonReward/);
});
