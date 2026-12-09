import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const petSelling = readFileSync(new URL('../ui/pet-selling.js', import.meta.url), 'utf8');
const script = readFileSync(new URL('../script.js', import.meta.url), 'utf8');
const sw = readFileSync(new URL('../sw.js', import.meta.url), 'utf8');

test('reopening the pet sale modal clears all previous selections', () => {
  const openStart = petSelling.indexOf('function open() {');
  const openEnd = petSelling.indexOf('\n    function close()', openStart);
  assert.notEqual(openStart, -1);
  assert.notEqual(openEnd, -1);
  const openBody = petSelling.slice(openStart, openEnd);
  assert.match(openBody, /querySelectorAll\('#petSellChoices \.pet-sell-check'\)/);
  assert.match(openBody, /input\.checked = false/);
  assert.ok(openBody.indexOf('input.checked = false') < openBody.indexOf('renderChoices()'));
});

test('pet sale selection fix refreshes the script and service-worker caches', () => {
  assert.match(script, /pet-selling\.js\?v=20261208-t0241-pet-sale-conflict-recovery/);
  assert.match(sw, /CACHE_NAME = 'dice-realm-shell-v\d+\.\d+'/);
  assert.ok(sw.includes('./script.js?v=20261209-t0246-admin-player-multipliers'));
  assert.match(sw, /pet-selling\.js\?v=20261208-t0241-pet-sale-conflict-recovery/);
});


test('pet sale reloads the authoritative cloud snapshot before submitting selected UIDs', () => {
  assert.match(petSelling, /await refreshCloudSave\(\{ authoritative: true \}\)/);
  assert.match(script, /forceAuthoritativeSnapshot: authoritative/);
  assert.match(script, /renderAfterLoad: false/);
  assert.match(script, /cloud-save\.js\?v=20261208-t0241-pet-sale-conflict-recovery/);
  assert.match(script, /pet-selling\.js\?v=20261208-t0241-pet-sale-conflict-recovery/);
  assert.match(sw, /CACHE_NAME = 'dice-realm-shell-v3\.61'/);
  assert.match(sw, /cloud-save\.js\?v=20261208-t0241-pet-sale-conflict-recovery/);
  assert.match(sw, /pet-selling\.js\?v=20261208-t0241-pet-sale-conflict-recovery/);
});
