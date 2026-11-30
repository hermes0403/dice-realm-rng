import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { petById, SECRET_PET_SKILLS, MYTHIC_PET_SKILLS } from '../data/pets.js';

test('秘密與神話寵物都能取得技能名稱及說明，無技能寵物不產生空資料', () => {
  for (const [id, skill] of Object.entries(SECRET_PET_SKILLS)) {
    const pet = petById(id);
    assert.equal(pet.skill, skill.skill);
    assert.equal(pet.skillName, skill.skill.split(/[：:]/, 1)[0]);
  }
  for (const [id, skill] of Object.entries(MYTHIC_PET_SKILLS)) {
    const pet = petById(id);
    assert.equal(pet.skill, skill.skill);
    assert.equal(pet.skillName, skill.skill.split(/[：:]/, 1)[0]);
  }
  assert.equal(petById('c1').skill, undefined);
});

test('我的寵物技能由圖片入口開啟，卡片不再常駐插入技能長文字', async () => {
  const source = await readFile(new URL('../systems/pets.js', import.meta.url), 'utf8');
  assert.match(source, /data-pet-skill-open/);
  assert.match(source, /showPetSkillDetails/);
  assert.ok(source.includes('showModal()'));
  assert.match(source, /data-pet-skill-close/);
  const inventoryRender = source.slice(source.indexOf('function renderPetsPage()'), source.indexOf('function renderPetCodex()'));
  assert.doesNotMatch(inventoryRender, /pet-skill-description/);
  assert.match(source, /data-pet-skill-use/);
  assert.match(source, /data-pet-secret-daily-claim/);
});

test('技能視窗及寵物卡片在手機版有固定版面與可見焦點', async () => {
  const css = await readFile(new URL('../style.css', import.meta.url), 'utf8');
  assert.ok(css.includes('#petInventoryGrid{align-items:stretch!important;grid-auto-rows:1fr!important}'));
  assert.ok(css.includes('#petInventoryGrid .pet-card{height:100%;'));
  assert.ok(css.includes('#petInventoryGrid .pet-skill-trigger:focus-visible'));
  assert.ok(css.includes('.pet-skill-dialog::backdrop'));
});

test('T-0168 HTML、模組與 Service Worker 快取版本一致', async () => {
  const html = await readFile(new URL('../index.html', import.meta.url), 'utf8');
  const script = await readFile(new URL('../script.js', import.meta.url), 'utf8');
  const worker = await readFile(new URL('../sw.js', import.meta.url), 'utf8');
  const scriptVersion = '20261130-t0178-achievement-25-hidden-codex';
  const petSystemVersion = '20261130-t0176-lion-king-photo-fit';
  const styleVersion = '20261130-t0184-guild-reward-lion-photo';
  const cloudSaveVersion = '20261130-t0174-cloud-pet-merge-authority';
  const guildCompetitionVersion = '20261130-t0183-guild-competition-lion-photo';
  const unchangedAssetVersion = '20261130-t0176-lion-king-photo';
  assert.ok(html.includes('style.css?v=' + styleVersion));
  assert.ok(html.includes('script.js?v=' + scriptVersion));
  assert.ok(script.includes('data/pets.js?v=' + unchangedAssetVersion));
  assert.ok(script.includes('systems/pets.js?v=' + petSystemVersion));
  assert.ok(worker.includes('./script.js?v=' + scriptVersion));
  assert.ok(worker.includes('./systems/pets.js?v=' + petSystemVersion));
  assert.ok(worker.includes('./services/cloud-save.js?v=' + cloudSaveVersion));
  assert.ok(worker.includes('./ui/guild-competition.js?v=' + guildCompetitionVersion));
  assert.ok(worker.includes('./style.css?v=' + styleVersion));
  assert.ok(worker.includes("CACHE_NAME = 'dice-realm-shell-v2.83'"));
});
