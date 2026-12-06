import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { PETS, EVENT_PETS, PET_IMAGE_ASSETS, REMOVED_PET_IDS } from '../data/pets.js';

test('all regular and event pets have explicit stable-ID image mappings', () => {
  const regularIds = PETS.map(pet => pet.id);
  const eventIds = EVENT_PETS.map(pet => pet.id);
  const allIds = [...regularIds, ...eventIds];
  assert.equal(regularIds.length, 40);
  assert.equal(eventIds.length, 9);
  assert.equal(new Set(allIds).size, allIds.length);
  const mappedIds = Object.keys(PET_IMAGE_ASSETS);
  assert.equal(mappedIds.length, allIds.length + 1, 'only the explicit golden lion variant may be an additional image key');
  for (const id of allIds) assert.ok(Object.hasOwn(PET_IMAGE_ASSETS, id), 'missing image mapping: ' + id);
  assert.ok(Object.hasOwn(PET_IMAGE_ASSETS, 'lion_king_golden'));
  assert.equal(PET_IMAGE_ASSETS.lion_king_golden, PET_IMAGE_ASSETS.lion_king_mythic, 'codex and second-place lion use the unified anime artwork');
  for (const pet of PETS) {
    assert.equal(typeof PET_IMAGE_ASSETS[pet.id], 'string', pet.id);
    if (pet.id === 'lion_king_mythic') {
      assert.match(PET_IMAGE_ASSETS[pet.id], /^https:\/\/images\.stockcake\.com\/.*golden-anime-lion-stockcake\.jpg$/, 'lion king must use the approved anime artwork');
    } else {
      assert.ok(PET_IMAGE_ASSETS[pet.id].startsWith('data:image/jpeg;base64,'), pet.id);
    }
  }
  for (const pet of EVENT_PETS) {
    assert.equal(typeof PET_IMAGE_ASSETS[pet.id], 'string', pet.id);
    if (pet.id.startsWith('guild_rarest_')) assert.match(PET_IMAGE_ASSETS[pet.id], /^\.\/assets\/pets\/guild-rarest-[a-z-]+\.svg$/, pet.id);
    else assert.match(PET_IMAGE_ASSETS[pet.id], /^\.\/assets\/pets\/christmas-[a-z-]+\.jpg$/, pet.id);
  }
});

test('retired pet IDs do not retain image mappings', () => {
  for (const id of REMOVED_PET_IDS) assert.equal(Object.hasOwn(PET_IMAGE_ASSETS, id), false, id);
});

test('regular and event pet image assets are distinct individual files', () => {
  const regularImages = PETS.map(pet => PET_IMAGE_ASSETS[pet.id]);
  assert.equal(new Set(regularImages).size, regularImages.length);
  const eventImages = EVENT_PETS.map(pet => PET_IMAGE_ASSETS[pet.id]);
  assert.equal(new Set(eventImages).size, eventImages.length);
});

test('Lion King uses the anime artwork with a local SVG fallback while other pets keep contain', async () => {
  const source = await readFile(new URL('../systems/pets.js', import.meta.url), 'utf8');
  const attribution = await readFile(new URL('../docs/IMAGE_ASSET_ATTRIBUTIONS.md', import.meta.url), 'utf8');
  assert.match(source, /const isLionKing = pet\.id === 'lion_king_mythic'/);
  assert.match(source, /const imageFit = isLionKing \|\| isEmberDragon \? 'cover' : 'contain'/);
  assert.match(source, /data-pet-fallback="lion-king"/);
  assert.match(source, /image\.src = LION_KING_FALLBACK/);
  assert.match(source, /const imagePosition = isLionKing \? '50% 40%' : 'center'/);
  assert.match(attribution, /Golden Anime Lion/);
  assert.match(attribution, /StockCake/);
  assert.match(attribution, /stockcake\.com\/i\/golden-anime-lion/);
});

test('Christmas pets render as independent image elements without sprite cropping', async () => {
  const source = await readFile(new URL('../systems/pets.js', import.meta.url), 'utf8');
  assert.doesNotMatch(source, /background-size:\s*300%\s+200%/);
  assert.doesNotMatch(source, /const eventPosition/);
  assert.match(source, /<img src="\$\{src\}"/);
});

test('Christmas pets use the six final detailed artworks with character-specific mapping', async () => {
  const expected = {
    christmas_snowball_rabbit: './assets/pets/christmas-snowball-rabbit-final.jpg',
    christmas_penguin: './assets/pets/christmas-penguin-final.jpg',
    christmas_snowman: './assets/pets/christmas-snowman-final.jpg',
    christmas_sleigh_reindeer: './assets/pets/christmas-sleigh-reindeer-final.jpg',
    christmas_candy_cane_elf: './assets/pets/christmas-candy-cane-elf-final.jpg',
    christmas_reindeer_king: './assets/pets/christmas-reindeer-king-final.jpg'
  };
  for (const [id, asset] of Object.entries(expected)) {
    assert.equal(PET_IMAGE_ASSETS[id], asset, id);
    const bytes = await readFile(new URL('../' + asset.replace('./', ''), import.meta.url));
    assert.deepEqual([...bytes.subarray(0, 3)], [0xff, 0xd8, 0xff], id + ' must be a real JPEG asset');
  }
});
