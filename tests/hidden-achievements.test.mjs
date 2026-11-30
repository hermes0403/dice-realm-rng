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

test('retired night observer achievement no longer unlocks or grants rewards', () => {
  const h = createHarness();
  assert.equal(h.system.recordSuccessfulRoll({ den: 513 }, new Date(2026, 10, 30, 3, 33, 20)), false);
  assert.equal(h.state.achievements.hidden_night_observer, undefined);
  assert.equal(h.rewards.length, 0);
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
