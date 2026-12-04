import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { getPetSkillProgress } from '../systems/pet-skill-progress.js';

const read = path => readFile(new URL(`../${path}`, import.meta.url), 'utf8');
const HOUR = 60 * 60 * 1000;

test('24-hour potion skills show accurate elapsed cooldown and ready state', () => {
  const now = Date.UTC(2026, 11, 4, 12);
  const progress = getPetSkillProgress('s1', { petSkillSecretDailyLastClaimAt: now - 6 * HOUR }, now);
  assert.equal(progress.percent, 25);
  assert.equal(progress.ready, false);
  assert.equal(progress.remaining, 18 * HOUR);
  assert.match(progress.detail, /18 小時/);

  const ready = getPetSkillProgress('eternal_starwish_deer', { petSkillEternalLastClaimAt: now - 24 * HOUR }, now);
  assert.equal(ready.percent, 100);
  assert.equal(ready.ready, true);
  assert.equal(ready.status, '可領取');
});

test('12-hour active skill displays effect time and cooldown progress', () => {
  const now = Date.UTC(2026, 11, 4, 12);
  const active = getPetSkillProgress('s3', {
    petSkillSpeed: { activatedAt: now - 2 * 60 * 1000, expiresAt: now + 8 * 60 * 1000, cooldownUntil: now + 10 * HOUR }
  }, now);
  assert.equal(active.status, '技能生效中');
  assert.equal(active.percent, 80);
  assert.match(active.detail, /效果剩餘/);

  const cooling = getPetSkillProgress('s3', {
    petSkillSpeed: { activatedAt: now - 6 * HOUR, expiresAt: now - 5 * HOUR, cooldownUntil: now + 6 * HOUR }
  }, now);
  assert.equal(cooling.percent, 50);
  assert.equal(cooling.ready, false);
});

test('thousand-roll luck skills show remaining rolls and preserve the correct bonus tier', () => {
  const inProgress = getPetSkillProgress('s6', { rolls: 765 }, Date.now());
  assert.equal(inProgress.percent, 76.5);
  assert.equal(inProgress.remaining, 235);
  assert.match(inProgress.detail, /還差 235 抽/);

  const secretReady = getPetSkillProgress('s6', { rolls: 1000, petSkillLuckCharges: 1, petSkillLuckBonus: 500 }, Date.now());
  assert.equal(secretReady.ready, true);
  assert.match(secretReady.detail, /幸運 \+500%/);

  const mythicNotReady = getPetSkillProgress('m1', { rolls: 1000, petSkillLuckCharges: 1, petSkillLuckBonus: 500 }, Date.now());
  assert.equal(mythicNotReady.ready, false);
  assert.equal(mythicNotReady.percent, 0);

  const mythicReady = getPetSkillProgress('m1', { rolls: 2000, petSkillLuckCharges: 1, petSkillLuckBonus: 100 }, Date.now());
  assert.equal(mythicReady.ready, true);
  assert.match(mythicReady.detail, /幸運 \+100%/);
});

test('daily-cap and login-streak skills expose progress toward their existing limits', () => {
  const now = Date.UTC(2026, 11, 4, 12);
  const dailyDate = new Intl.DateTimeFormat('en-CA', {
    timeZone: 'Asia/Taipei', year: 'numeric', month: '2-digit', day: '2-digit'
  }).format(new Date(now));
  const s4 = getPetSkillProgress('s4', { petSkillDaily: { date: dailyDate, s4: 25_000_000 } }, now);
  assert.equal(s4.percent, 25);
  assert.match(s4.detail, /25,000,000/);

  const stale = getPetSkillProgress('s5', { petSkillDaily: { date: '2026-12-03', s5: 90_000_000 } }, now);
  assert.equal(stale.percent, 0);

  const streak = getPetSkillProgress('s2', { petSkillLogin: { streak: 15 } }, now);
  assert.equal(streak.percent, 50);
  assert.match(streak.detail, /15 \/ 30 天/);
});

test('pet skill dialog wires an accessible progress bar and refreshes it while open', async () => {
  const source = await read('systems/pets.js');
  const css = await read('style.css');
  assert.match(source, /data-pet-skill-progress-track role="progressbar"/);
  assert.match(source, /function updatePetSkillDialogProgress/);
  assert.match(source, /startPetSkillProgressTicker/);
  assert.match(source, /60_000/);
  assert.match(source, /getPetSkillProgress\(ownedPet\.id/);
  assert.match(css, /\.pet-skill-progress-track span\{display:block/);
});
