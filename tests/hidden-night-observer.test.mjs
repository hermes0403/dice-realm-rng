import test from 'node:test';
import assert from 'node:assert/strict';
import { createHiddenAchievementSystem } from '../systems/hidden-achievements.js';

function createHarness() {
  const state = { achievements: {} };
  const rewards = [];
  let saves = 0;
  const system = createHiddenAchievementSystem({
    getState: () => state,
    grantAchievementReward: reward => rewards.push(reward),
    showAchievementPopup: () => {},
    rewardText: reward => (reward.id === 'angel2' ? '天堂藥水 II' : reward.id) + ' ×' + reward.amount,
    format: String,
    save: () => { saves += 1; }
  });
  return { state, rewards, get saves() { return saves; }, system };
}

test('夜間觀測者在凌晨 03:33 抽中分母大於 512 時獲得天堂藥水 II', () => {
  const h = createHarness();
  const time = new Date(2026, 11, 2, 3, 33, 20);
  assert.equal(h.system.recordSuccessfulRoll({ id: 'test-dice', den: 513 }, time), true);
  const record = h.state.achievements.hidden_night_observer;
  assert.equal(record.name, '夜間觀測者');
  assert.equal(record.reward, '天堂藥水 II ×1');
  assert.deepEqual(h.rewards, [{ type: 'potion', id: 'angel2', amount: 1 }]);
  assert.equal(h.saves, 1);
});

test('夜間觀測者不接受 03:33 以外時間或分母 512', () => {
  const h = createHarness();
  assert.equal(h.system.recordSuccessfulRoll({ den: 513 }, new Date(2026, 11, 2, 3, 32, 59)), false);
  assert.equal(h.system.recordSuccessfulRoll({ den: 512 }, new Date(2026, 11, 2, 3, 33, 10)), false);
  assert.equal(h.state.achievements.hidden_night_observer, undefined);
  assert.equal(h.rewards.length, 0);
});

test('夜間觀測者重複觸發不會重複發放獎勵', () => {
  const h = createHarness();
  const time = new Date(2026, 11, 2, 3, 33, 0);
  h.system.recordSuccessfulRoll({ den: 600 }, time);
  assert.equal(h.system.recordSuccessfulRoll({ den: 700 }, time), false);
  assert.equal(h.rewards.length, 1);
});


test('既有夜間觀測者舊獎勵會遷移為天堂藥水 II，且只補發一次', () => {
  const h = createHarness();
  h.state.achievements.hidden_night_observer = {
    name: '夜間觀測者',
    reward: '33.3M$',
    rewardGiven: true,
    unlockedAt: '2026-11-30T03:33:00.000Z'
  };
  const time = new Date(2026, 10, 30, 3, 33, 20);
  h.system.recordSuccessfulRoll({ den: 513 }, time);
  assert.equal(h.state.achievements.hidden_night_observer.reward, '天堂藥水 II ×1');
  assert.deepEqual(h.rewards, [{ type: 'potion', id: 'angel2', amount: 1 }]);
  h.system.recordSuccessfulRoll({ den: 513 }, time);
  assert.equal(h.rewards.length, 1);
});
