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
  assert.match(source, /data-pet-skill-progress/);
  assert.match(source, /renderPetSkillProgress/);
  assert.match(source, /setInterval/);
  assert.match(source, /stopPetSkillProgressTimer/);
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
  assert.ok(css.includes('.pet-skill-progress-track'));
  assert.ok(css.includes('.pet-skill-progress-detail'));
});

test('T-0168 HTML、模組與 Service Worker 快取版本一致', async () => {
  const html = await readFile(new URL('../index.html', import.meta.url), 'utf8');
  const script = await readFile(new URL('../script.js', import.meta.url), 'utf8');
  const worker = await readFile(new URL('../sw.js', import.meta.url), 'utf8');

  const htmlStyleVersion = html.match(/style\.css\?v=([^'"\s]+)/)?.[1];
  const workerStyleVersion = worker.match(/\.\/style\.css\?v=([^'"\s]+)/)?.[1];
  const htmlScriptVersion = html.match(/script\.js\?v=([^'"\s]+)/)?.[1];
  const workerScriptVersion = worker.match(/\.\/script\.js\?v=([^'"\s]+)/)?.[1];
  const moduleVersions = [
    ['data/pets.js', /data\/pets\.js\?v=([^'"\s]+)/, /\.\/data\/pets\.js\?v=([^'"\s]+)/],
    ['systems/pets.js', /systems\/pets\.js\?v=([^'"\s]+)/, /\.\/systems\/pets\.js\?v=([^'"\s]+)/],
    ['services/cloud-save.js', /services\/cloud-save\.js\?v=([^'"\s]+)/, /\.\/services\/cloud-save\.js\?v=([^'"\s]+)/],
    ['ui/guild-competition.js', /ui\/guild-competition\.js\?v=([^'"\s]+)/, /\.\/ui\/guild-competition\.js\?v=([^'"\s]+)/]
  ];

  assert.ok(htmlStyleVersion, 'HTML stylesheet must have a cache version');
  assert.equal(workerStyleVersion, htmlStyleVersion, 'Service Worker stylesheet version must match HTML');
  assert.ok(htmlScriptVersion, 'HTML entry script must have a cache version');
  assert.equal(workerScriptVersion, htmlScriptVersion, 'Service Worker entry script version must match HTML');
  for (const [label, scriptPattern, workerPattern] of moduleVersions) {
    const scriptVersion = script.match(scriptPattern)?.[1];
    const workerVersion = worker.match(workerPattern)?.[1];
    assert.ok(scriptVersion, label + ' must be versioned in script.js');
    assert.equal(workerVersion, scriptVersion, label + ' cache version must match Service Worker');
  }
  assert.match(worker, /CACHE_NAME = 'dice-realm-shell-v\d+\.\d+'/);
});
