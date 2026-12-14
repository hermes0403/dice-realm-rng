import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const html = readFileSync(new URL('../index.html', import.meta.url), 'utf8');
const navigation = readFileSync(new URL('../ui/navigation.js', import.meta.url), 'utf8');
const pets = readFileSync(new URL('../systems/pets.js', import.meta.url), 'utf8');
const eggMigration = readFileSync(new URL('../docs/migrations/20261209100000_t0243_gameplay_transaction_reliability.sql', import.meta.url), 'utf8');

test('limited event entry is placed inside the home hero before stats', () => {
  const welcome = html.indexOf('id="realmHero"');
  const entry = html.indexOf('class="limited-event-entry"');
  const stats = html.indexOf('class="stats"', welcome);
  assert.ok(welcome >= 0 && entry > welcome && stats > entry);
  assert.match(html, /class="limited-event-entry"[^>]*hidden/);
});

test('event eggs render as individual clickable slots inside the pet backpack', () => {
  assert.match(html, /id="petInventoryGrid"/);
  assert.doesNotMatch(html, /id="eventEggCount"|id="eventEggOpenBtn"|class="card event-egg-card"/);
  assert.match(pets, /Array\.from\(\{ length: eventEggs \}/);
  assert.match(pets, /class="pet-card event-egg-slot" data-event-egg-open/);
  assert.match(pets, /documentRef\.addEventListener\('click', event => \{/);
  assert.match(pets, /event\.target\?\.closest\?\.\('#petInventoryGrid \[data-event-egg-open\]'\)/);
  assert.match(pets, /openEventEgg\(\);/);
  assert.doesNotMatch(pets, /eggSlot\) \{ event\.preventDefault\(\); openEventEgg\(\); return; \}/);
  assert.match(pets, /function openEventEgg\(\)/);
  assert.match(navigation, /if \(!isAdmin\(\)\) \{ toast\('沒有管理員權限'\)/);
});

test('event egg purchases share the pet capacity, but hatching counts pets only', () => {
  assert.match(pets, /buyButton\.disabled = !getCurrentUser\(\)/);
  assert.doesNotMatch(pets, /buyButton\.disabled = [^;]*(?:giftCoins|eventEggs|pets\.length)/);
  const purchaseStart = eggMigration.indexOf('CREATE OR REPLACE FUNCTION public.purchase_event_egg()');
  const hatchStart = eggMigration.indexOf('CREATE OR REPLACE FUNCTION public.hatch_event_egg()');
  const purchase = eggMigration.slice(purchaseStart, hatchStart);
  const hatch = eggMigration.slice(hatchStart);
  assert.match(purchase, /v_pets \+ v_eggs >= 20/);
  assert.match(hatch, /jsonb_array_length\(v_pets\)>=20/);
  assert.doesNotMatch(hatch, /jsonb_array_length\(v_pets\) \+ v_event_eggs/);
});
test('limited event entry uses exact desktop and mobile dimensions and hides for non-admins', () => {
  const css = readFileSync(new URL('../style.css', import.meta.url), 'utf8');
  assert.match(css, /width:138px;\s*height:29px;\s*min-height:29px;/);
  assert.ok(css.includes('width:130px;height:27px;min-height:27px;'));
  assert.ok(css.includes('.limited-event-entry:hover'));
  assert.ok(css.includes('.limited-event-entry:active'));
  assert.ok(css.includes('.limited-event-entry:focus-visible'));
  assert.ok(css.includes('.limited-event-entry[hidden]{display:none!important}'));
});

test('dragon crystal egg odds are the requested 100 percent table', () => {
  const data = readFileSync(new URL('../data/pets.js', import.meta.url), 'utf8');
  const expected = [
    ['雪球兔', 'odds:45'], ['聖誕企鵝', 'odds:30'], ['拐杖糖精靈', 'odds:14.6'],
    ['雪橇馴鹿', 'odds:8.5'], ['聖誕雪人', 'odds:1.5'], ['聖誕麋鹿王', 'odds:0.4']
  ];
  for (const [pet, odds] of expected) { assert.ok(data.includes(pet), pet); assert.ok(data.includes(odds), odds); }
  assert.equal([45, 30, 14.6, 8.5, 1.5, 0.4].reduce((a, b) => a + b, 0), 100);
});
