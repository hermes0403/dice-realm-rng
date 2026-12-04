import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { getPetSkillProgress } from '../systems/pets.js';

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

  const legacyMythicCharge = getPetSkillProgress('m1', { rolls: 2000, petSkillLuckCharges: 1 }, Date.now());
  assert.equal(legacyMythicCharge.ready, true);
  assert.match(legacyMythicCharge.detail, /幸運 \\+100%/);

  const legacySecretCharge = getPetSkillProgress('s6', { rolls: 2000, petSkillLuckCharges: 1 }, Date.now());
  assert.equal(legacySecretCharge.ready, false);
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


test('daily capped pet skills show current progress and reset by Taipei date', () => {
  const now = Date.UTC(2026, 11, 4, 4);
  const partial = getPetSkillProgress('s4', {
    petSkillDaily: { date: '2026-12-04', s4: 25_000_000 }
  }, now);
  assert.equal(partial.percent, 25);
  assert.equal(partial.ready, false);
  assert.equal(partial.current, 25_000_000);
  assert.equal(partial.target, 100_000_000);

  const capped = getPetSkillProgress('s5', {
    petSkillDaily: { date: '2026-12-04', s5: 100_000_000 }
  }, now);
  assert.equal(capped.percent, 100);
  assert.equal(capped.ready, true);
  assert.equal(capped.status, '今日已達上限');

  const newDay = getPetSkillProgress('s4', {
    petSkillDaily: { date: '2026-12-03', s4: 90_000_000 }
  }, now);
  assert.equal(newDay.percent, 0);
  assert.equal(newDay.current, 0);
});

test('first-time 24-hour skills are ready when no claim timestamp exists', () => {
  const now = Date.UTC(2026, 11, 4, 4);
  const progress = getPetSkillProgress('s1', {}, now);
  assert.equal(progress.percent, 100);
  assert.equal(progress.ready, true);
  assert.equal(progress.status, '可領取');
});

test('rendering pet inventory refreshes an open skill dialog after equip or unequip', async () => {
  const source = await read('systems/pets.js');
  const start = source.indexOf('function renderPetsPage()');
  const end = source.indexOf('function renderPetCodex()', start);
  assert.ok(start >= 0 && end > start);
  const renderPetsPage = source.slice(start, end);
  assert.match(renderPetsPage, /updatePetSkillDialogProgress\(\);/);
});
