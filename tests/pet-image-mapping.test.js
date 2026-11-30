import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { PETS, EVENT_PETS, PET_IMAGE_ASSETS, REMOVED_PET_IDS } from '../data/pets.js';

test('all regular and event pets have explicit stable-ID image mappings', () => {
  const regularIds = PETS.map(pet => pet.id);
  const eventIds = EVENT_PETS.map(pet => pet.id);
  const allIds = [...regularIds, 'lion_king_golden', ...eventIds];
  assert.equal(regularIds.length, 40);
  assert.equal(eventIds.length, 6);
  assert.equal(new Set(allIds).size, allIds.length);
  assert.deepEqual(Object.keys(PET_IMAGE_ASSETS), allIds, 'image mapping order must follow regular pets then event pets');
  for (const pet of PETS) {
    assert.equal(typeof PET_IMAGE_ASSETS[pet.id], 'string', pet.id);
    if (pet.id === 'lion_king_mythic') {
      assert.equal(PET_IMAGE_ASSETS[pet.id], 'https://images.stockcake.com/public/6/c/c/6cc6c430-6333-4a8f-9fa0-eabde007fc87_medium/golden-anime-lion-stockcake.jpg');
    } else {
      assert.ok(PET_IMAGE_ASSETS[pet.id].startsWith('data:image/jpeg;base64,'), pet.id);
    }
  }
  assert.equal(PET_IMAGE_ASSETS.lion_king_golden, 'https://images.stockcake.com/public/b/8/f/b8ff4ebb-a9e7-4b73-b395-dcb0c1b26923_small/golden-anime-lion-stockcake.jpg');
  for (const pet of EVENT_PETS) {
    assert.equal(typeof PET_IMAGE_ASSETS[pet.id], 'string', pet.id);
    assert.ok(PET_IMAGE_ASSETS[pet.id].endsWith('/assets/pets/events/event-pets-sprite.jpg'), pet.id);
  }
});

test('retired pet IDs do not retain image mappings', () => {
  for (const id of REMOVED_PET_IDS) assert.equal(Object.hasOwn(PET_IMAGE_ASSETS, id), false, id);
});

test('regular pet image assets are distinct and event pets use the dedicated sprite sheet', () => {
  const regularImages = PETS.map(pet => PET_IMAGE_ASSETS[pet.id]);
  assert.equal(new Set(regularImages).size, regularImages.length);
  const eventImages = EVENT_PETS.map(pet => PET_IMAGE_ASSETS[pet.id]);
  assert.equal(new Set(eventImages).size, 1);
});

test('Lion King variants use the shared game-art mappings with a local SVG fallback', async () => {
  const source = await readFile(new URL('../systems/pets.js', import.meta.url), 'utf8');
  const attribution = await readFile(new URL('../docs/IMAGE_ASSET_ATTRIBUTIONS.md', import.meta.url), 'utf8');
  assert.match(source, /const isLionKing = pet\.id === 'lion_king_mythic'/);
  assert.match(source, /const imageFit = isLionKing \? 'cover' : 'contain'/);
  assert.match(source, /data-pet-fallback="lion-king"/);
  assert.match(source, /image\.src = LION_KING_FALLBACK/);
  assert.match(attribution, /Golden Anime Lion/);
  assert.match(attribution, /StockCake/);
});
