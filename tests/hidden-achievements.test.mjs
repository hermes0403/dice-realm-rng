import test from 'node:test';
import assert from 'node:assert/strict';
import { createHiddenAchievementSystem } from '../systems/hidden-achievements.js';

function createHarness() {
  const state = { achievements: {}, hiddenAchievementProgress: {}, coins: 0, potions: { inventory: {} } };
  const rewards = [];
  const system = createHiddenAchievementSystem({
    getState: () => state,
    grantAchievementReward(reward) { rewards.push(reward); },
    showAchievementPopup() {},
    rewardText: reward => reward.id + ' ×' + reward.amount,
    format: String,
    save() {}
  });
  return { state, rewards, system };
}

test('夜間觀測者在凌晨 03:33 抽中分母大於 512 的骰子時發放天堂藥水 II', () => {
  const h = createHarness();
  assert.equal(h.system.recordSuccessfulRoll({ den: 513 }, new Date(2026, 10, 30, 3, 33, 20)), true);
  assert.equal(h.state.achievements.hidden_night_observer.name, '夜間觀測者');
  assert.equal(h.state.achievements.hidden_night_observer.reward, 'angel2 ×1');
  assert.deepEqual(h.rewards, [{ type: 'potion', id: 'angel2', amount: 1 }]);
});

test('retired glitch summoner achievement no longer tracks events or grants rewards', () => {
  const h = createHarness();
  assert.equal(h.system.recordSuccessfulWeatherSummon('event-1'), false);
  assert.equal(h.system.recordSuccessfulWeatherSummon('event-2'), false);
  assert.equal(h.system.recordSuccessfulWeatherSummon('event-3'), false);
  assert.equal(h.state.hiddenAchievementProgress.glitchWeatherSummons, undefined);
  assert.equal(h.state.achievements.hidden_glitch_summoner, undefined);
  assert.equal(h.rewards.length, 0);
});
