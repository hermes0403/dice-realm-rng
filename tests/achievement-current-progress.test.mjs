import test from 'node:test';
import assert from 'node:assert/strict';
import { createProgressionSystem, isAchievementCompleteForDisplay } from '../systems/progression.js';

test('weather collection 4/5 displays incomplete even when its saved unlock record exists', () => {
  assert.equal(isAchievementCompleteForDisplay('rainCollect2', '已獲得 4/5 種雨天骰子', true), false);
  assert.equal(isAchievementCompleteForDisplay('thunderCollect2', '已獲得 4/5 種打雷骰子', true), false);
  assert.equal(isAchievementCompleteForDisplay('hellCollect2', '已獲得 4/5 種地獄骰子', true), false);
});

test('weather collection 5/5 displays complete', () => {
  for (const id of ['rainCollect2', 'snowCollect2', 'thunderCollect2', 'crystalCollect2', 'hellCollect2']) {
    assert.equal(isAchievementCompleteForDisplay(id, '已獲得 5/5 種天氣骰子', false), true);
  }
});

test('non-weather achievements continue to use their saved completion record', () => {
  assert.equal(isAchievementCompleteForDisplay('collect28', '發現 4/28 種骰子', true), true);
  assert.equal(isAchievementCompleteForDisplay('daily5', '累計完成 4/5 次每日任務', false), false);
});

test('an existing weather achievement record prevents duplicate reward grants', () => {
  const savedRecord = { name: '雨中收藏家', reward: '500$', rewardGiven: true, unlockedAt: '2026-11-01T00:00:00.000Z' };
  const state = {
    rolls: 0,
    first: { rain1: true, rain2: true, rain3: true, rain4: true },
    bag: {},
    achievements: { rainCollect2: savedRecord },
    dailyQuestCompletions: 0,
    coins: 100,
    potions: { inventory: {} }
  };
  const dice = Array.from({ length: 5 }, (_, i) => ({ id: `rain${i + 1}`, weather: 'rain' }));
  const previousDocument = globalThis.document;
  globalThis.document = { getElementById() { return null; }, addEventListener() {} };
  try {
    const progression = createProgressionSystem({
      getState: () => state,
      D: dice,
      DAILY_TASKS: [],
      POTIONS: [],
      format: String,
      compactNum: String,
      totalUnique: () => 0,
      coinEarningMultiplier: () => 1,
      fresh: () => ({ potions: { inventory: {} } }),
      save() {},
      toast() {},
      timerManager: { clearTimeout() {}, setTimeout() { return 1; } }
    });

    progression.checkAchievements();
    assert.equal(state.coins, 100);
    assert.deepEqual(state.achievements.rainCollect2, savedRecord);
  } finally {
    if (previousDocument === undefined) delete globalThis.document;
    else globalThis.document = previousDocument;
  }
});


test('one million rolls unlocks both Heaven Potions exactly once', () => {
  const state = {
    rolls: 1000000,
    first: {},
    bag: {},
    achievements: { roll100: {}, roll1000: {}, roll10000: {}, roll100000: {}, roll200000: {}, roll400000: {} },
    dailyQuestCompletions: 0,
    coins: 0,
    potions: { inventory: {} }
  };
  const previousDocument = globalThis.document;
  globalThis.document = { getElementById() { return null; }, addEventListener() {} };
  try {
    const progression = createProgressionSystem({
      getState: () => state,
      D: [],
      DAILY_TASKS: [],
      POTIONS: [
        { id: 'angel1', name: '天堂藥水 I' },
        { id: 'angel2', name: '天堂藥水 II' }
      ],
      format: String,
      compactNum: String,
      totalUnique: () => 0,
      coinEarningMultiplier: () => 1,
      fresh: () => ({ potions: { inventory: {} } }),
      save() {},
      toast() {},
      timerManager: { clearTimeout() {}, setTimeout() { return 1; } }
    });

    progression.checkAchievements();
    assert.equal(state.achievements.roll1000000.name, '百萬擲骰者');
    assert.equal(state.achievements.roll1000000.desc, '累計擲骰 1,000,000 次');
    assert.equal(state.achievements.roll1000000.reward, '天堂藥水 I ×1 · 天堂藥水 II ×1');
    assert.equal(state.potions.inventory.angel1, 1);
    assert.equal(state.potions.inventory.angel2, 1);

    progression.checkAchievements();
    assert.equal(state.potions.inventory.angel1, 1);
    assert.equal(state.potions.inventory.angel2, 1);
  } finally {
    if (previousDocument === undefined) delete globalThis.document;
    else globalThis.document = previousDocument;
  }
});


test('25 distinct dice unlocks the first collection achievement and 60 unlocks the second', () => {
  const createState = () => ({ rolls: 0, first: {}, bag: {}, achievements: {}, dailyQuestCompletions: 0, coins: 0, potions: { inventory: {} } });
  const previousDocument = globalThis.document;
  globalThis.document = { getElementById() { return null; }, addEventListener() {} };
  try {
    const dice = Array.from({ length: 60 }, (_, i) => ({ id: 'd' + (i + 1) }));
    const state = createState();
    let unique = 25;
    const progression = createProgressionSystem({
      getState: () => state, D: dice, DAILY_TASKS: [], POTIONS: [],
      format: String, compactNum: String, totalUnique: () => unique,
      coinEarningMultiplier: () => 1, fresh: () => ({ potions: { inventory: {} } }),
      save() {}, toast() {}, timerManager: { clearTimeout() {}, setTimeout() { return 1; } }
    });
    progression.checkAchievements();
    assert.equal(state.achievements.collect50.name, '收藏大師 I');
    assert.equal(state.achievements.collect60, undefined);
    unique = 60;
    progression.checkAchievements();
    assert.equal(state.achievements.collect60.name, '骰界百科');
  } finally {
    if (previousDocument === undefined) delete globalThis.document;
    else globalThis.document = previousDocument;
  }
});

test('hidden achievement is represented by a sealed placeholder until unlocked', async () => {
  const { readFile } = await import('node:fs/promises');
  const source = await readFile(new URL('../systems/progression.js', import.meta.url), 'utf8');
  assert.match(source, /achievementRows\\.push\\(\\['hidden_glitch_error_code'/);
  assert.match(source, /'隱藏成就'/);
  assert.match(source, /'\\?\\?\\?'/);
});
