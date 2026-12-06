import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { EVENT_PETS, PETS } from '../data/pets.js';
import { getPetCodexEntries } from '../systems/pets.js';

const pets = await readFile(new URL('../data/pets.js', import.meta.url), 'utf8');
const competitionUi = await readFile(new URL('../ui/guild-competition.js', import.meta.url), 'utf8');
const petSystem = await readFile(new URL('../systems/pets.js', import.meta.url), 'utf8');
const dragonAsset = await readFile(new URL('../assets/pets/ember-dragon.webp', import.meta.url));

test('公會競賽餘燼龍獎勵保留正式 ID 與單一龍形圖片', () => {
  for (const id of ['guild_rarest_gold_a', 'guild_rarest_a', 'guild_rarest_diamond_a']) {
    assert.ok(pets.includes("id:'" + id + "'"));
    assert.ok(competitionUi.includes(id));
  }
  assert.match(pets, /name:'餘燼龍（黃金變異）'.*rarity:'secret'/);
  assert.match(pets, /name:'餘燼龍'.*rarity:'secret'/);
  assert.match(pets, /guild_rarest_diamond_a:4800,guild_rarest_gold_a:4800,guild_rarest_a:4800/);
});

test('一般、黃金、鑽石餘燼龍共用同一張龍圖，變異只改變外觀濾鏡', () => {
  assert.deepEqual([...dragonAsset.subarray(0, 4)], [0x52, 0x49, 0x46, 0x46]);
  assert.equal(dragonAsset.toString('ascii', 8, 12), 'WEBP');
  assert.match(petSystem, /const emberDragonIds = \['guild_rarest_a', 'guild_rarest_gold_a', 'guild_rarest_diamond_a'\]/);
  assert.match(petSystem, /'\.\/assets\/pets\/ember-dragon\.webp'/);
  assert.match(petSystem, /sepia\(1\) saturate\(1\.8\)/);
  assert.match(petSystem, /hue-rotate\(165deg\) saturate\(1\.5\)/);
});

test('餘燼龍變異只在圖鑑顯示一筆，持有任一變異都會解鎖', () => {
  for (const variantId of ['guild_rarest_a', 'guild_rarest_gold_a', 'guild_rarest_diamond_a']) {
    const entries = getPetCodexEntries([...PETS, ...EVENT_PETS], [variantId]);
    const dragons = entries.filter(pet => pet.id.startsWith('guild_rarest_'));
    assert.equal(dragons.length, 1);
    assert.equal(dragons[0].id, 'guild_rarest_a');
    assert.equal(dragons[0].discovered, true);
  }
});
