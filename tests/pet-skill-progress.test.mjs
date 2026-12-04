import test from 'node:test';
import assert from 'node:assert/strict';
import { getPetSkillProgress } from '../systems/pet-skills.js';

const HOUR = 60 * 60 * 1000;

test('24 小時領取技能顯示正確冷卻進度與剩餘時間', () => {
  const now = 1_800_000_000_000;
  const ready = getPetSkillProgress('s1', {}, now);
  assert.equal(ready.ready, true);
  assert.equal(ready.progress, 100);
  assert.match(ready.detail, /幸運藥水 III 已可領取/);

  const cooling = getPetSkillProgress('s1', { petSkillSecretDailyLastClaimAt: now - 6 * HOUR }, now);
  assert.equal(cooling.progress, 25);
  assert.match(cooling.detail, /還有 18 小時/);

  const eternal = getPetSkillProgress('eternal_starwish_deer', { petSkillEternalLastClaimAt: now - 12 * HOUR }, now);
  assert.equal(eternal.progress, 50);
  assert.match(eternal.detail, /12 小時/);
});

test('12 小時主動技能顯示生效倒數與冷卻進度', () => {
  const now = 1_800_000_000_000;
  const active = getPetSkillProgress('s3', {
    petSkillSpeed: { activatedAt: now, expiresAt: now + 10 * 60 * 1000, cooldownUntil: now + 12 * HOUR }
  }, now + 5 * 60 * 1000);
  assert.equal(active.status, '技能生效中');
  assert.match(active.detail, /效果剩餘 5 分/);
  assert.equal(active.progress, 5 / 720 * 100);

  const cooling = getPetSkillProgress('s3', {
    petSkillSpeed: { activatedAt: now, expiresAt: now + 10 * 60 * 1000, cooldownUntil: now + 12 * HOUR }
  }, now + 6 * HOUR);
  assert.equal(cooling.status, '冷卻中');
  assert.equal(cooling.progress, 50);

  const ready = getPetSkillProgress('s3', {}, now);
  assert.equal(ready.ready, true);
  assert.equal(ready.progress, 100);
});

test('每 1,000 抽的技能顯示累積抽數、剩餘抽數與已備妥加成', () => {
  const m1 = getPetSkillProgress('m1', { rolls: 1_450 }, 1);
  assert.equal(m1.progress, 45);
  assert.equal(m1.remaining, 550);
  assert.match(m1.detail, /450 \/ 1,000 抽，還差 550 抽/);

  const s6 = getPetSkillProgress('s6', { rolls: 1_999, petSkillLuckCharges: 1, petSkillLuckBonus: 500 }, 1);
  assert.equal(s6.progress, 100);
  assert.equal(s6.ready, true);
  assert.match(s6.detail, /下一抽已備妥 \+500% 幸運/);

  const m1Ready = getPetSkillProgress('m1', { rolls: 1_999, petSkillLuckCharges: 1, petSkillLuckBonus: 100 }, 1);
  assert.equal(m1Ready.progress, 100);
  assert.match(m1Ready.detail, /\+100% 幸運/);
});

test('登入連續天數與每日技能收益上限顯示進度', () => {
  const now = Date.UTC(2026, 11, 4, 4, 0, 0);
  const streak = getPetSkillProgress('s2', { petSkillLogin: { streak: 15, lastDate: '2026-12-04' } }, now);
  assert.equal(streak.progress, 50);
  assert.match(streak.detail, /15 \/ 30 天/);
  assert.equal(streak.status, '今日獎勵已領取');

  const s4 = getPetSkillProgress('s4', { petSkillDaily: { date: '2026-12-04', s4: 25_000_000 } }, now);
  assert.equal(s4.progress, 25);
  assert.match(s4.detail, /25,000,000 \/ 100,000,000\$/);

  const s5 = getPetSkillProgress('s5', { petSkillDaily: { date: '2026-12-03', s5: 90_000_000 } }, now);
  assert.equal(s5.progress, 0);
  assert.match(s5.detail, /0 \/ 100,000,000\$/);
});

test('無固定時間或累積門檻的寵物不顯示虛構進度', () => {
  assert.equal(getPetSkillProgress('unknown', {}, 1), null);
});
