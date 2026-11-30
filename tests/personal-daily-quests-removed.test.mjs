import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';

const read = path => readFile(new URL(path, import.meta.url), 'utf8');

test('personal daily quests are removed while achievement archive remains', async () => {
  const [progression, html, script, mainRender, dice, inventory] = await Promise.all([
    read('../systems/progression.js'),
    read('../index.html'),
    read('../script.js'),
    read('../ui/main-render.js'),
    read('../systems/dice.js'),
    read('../ui/inventory.js')
  ]);
  assert.doesNotMatch(progression, /ensureDailyQuest|checkDailyReward|dailyTaskIdsForDate|每日任務資深達人/);
  assert.doesNotMatch(html, /questList|今日任務|每日任務全部完成/);
  assert.match(html, /id="achievementList"/);
  assert.doesNotMatch(script + mainRender + dice + inventory, /checkDailyReward|renderQuests|DAILY_TASKS/);
});

test('guild daily quest system remains available', async () => {
  const guild = await read('../ui/guild.js');
  const migration = await read('../docs/migrations/20261125093419_guild_daily_quests_xp.sql');
  assert.match(guild, /公會今日任務/);
  assert.match(guild, /guild_get_daily_tasks/);
  assert.match(guild, /guild_get_daily_tasks/);
  assert.match(migration, /guild_daily_member_progress/);
});
