import test from 'node:test';
import assert from 'node:assert/strict';
import { createHiddenAchievementSystem } from '../systems/hidden-achievements.js';

function createHarness() {
  const state = { achievements: {}, hiddenAchievementProgress: { glitchWeatherSummons: 0, lastGlitchWeatherSummonEventId: '' }, coins: 0, potions: { inventory: {} } };
  const popups = [];
  let saves = 0;
  const rewards = [];
  const system = createHiddenAchievementSystem({
    getState: () => state,
    grantAchievementReward(reward) {
      rewards.push(reward);
      if (reward.type === 'coins') state.coins += reward.amount;
      else state.potions.inventory[reward.id] = (state.potions.inventory[reward.id] || 0) + reward.amount;
    },
    showAchievementPopup(item) { popups.push(item); },
    rewardText: reward => reward.id + ' ×' + reward.amount,
    format: String,
    save() { saves++; }
  });
  return { state, popups, rewards, system, get saves() { return saves; } };
}

test('夜間觀測者只在本地 03:33 且分母嚴格大於 512 的成功擲骰解鎖', () => {
  const h = createHarness();
  const at0333 = new Date(2026, 10, 30, 3, 33, 20);
  assert.equal(h.system.recordSuccessfulRoll({ den: 512 }, at0333), false);
  assert.equal(h.system.recordSuccessfulRoll({ den: 513 }, new Date(2026, 10, 30, 3, 32, 59)), false);
  assert.equal(h.system.recordSuccessfulRoll({ den: 513 }, at0333), true);
  assert.equal(h.state.coins, 33300000);
  assert.equal(h.state.achievements.hidden_night_observer.name, '夜間觀測者');
  assert.equal(h.popups.length, 1);
  assert.equal(h.system.recordSuccessfulRoll({ den: 1000000 }, at0333), false);
  assert.equal(h.state.coins, 33300000);
  assert.equal(h.rewards.length, 1);
});

test('故障召喚成就只計算不同的成功事件，第三次發放一瓶天堂藥水 I', () => {
  const h = createHarness();
  assert.equal(h.system.recordSuccessfulWeatherSummon('event-1'), true);
  assert.equal(h.system.recordSuccessfulWeatherSummon('event-1'), false);
  assert.equal(h.state.hiddenAchievementProgress.glitchWeatherSummons, 1);
  assert.equal(h.system.recordSuccessfulWeatherSummon('event-2'), true);
  assert.equal(h.system.recordSuccessfulWeatherSummon('event-1'), false);
  assert.equal(h.state.hiddenAchievementProgress.glitchWeatherSummons, 2);
  assert.equal(h.state.achievements.hidden_glitch_summoner, undefined);
  assert.equal(h.system.recordSuccessfulWeatherSummon('event-3'), true);
  assert.equal(h.state.potions.inventory.angel1, 1);
  assert.equal(h.state.achievements.hidden_glitch_summoner.name, '故障召喚者');
  assert.equal(h.popups.length, 1);
  assert.equal(h.system.recordSuccessfulWeatherSummon('event-3'), false);
  assert.equal(h.state.hiddenAchievementProgress.glitchWeatherSummons, 3);
  assert.equal(h.state.potions.inventory.angel1, 1);
  assert.equal(h.rewards.length, 1);
});
