import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import {
  PET_FUSION_TIER_CONFIG,
  PET_FUSION_TIER_RATES,
  PET_FUSION_TIER_POOLS,
  getPetFusionPetOdds
} from '../data/pet-fusion.js';
import { ETERNAL_PETS } from '../data/eternal-update.js';

const tiers = Object.keys(PET_FUSION_TIER_CONFIG).map(Number).sort((a, b) => a - b);

test('30 個融合區域連續覆蓋至 10 億以上，沒有缺口或重疊', () => {
  assert.equal(tiers.length, 30);
  assert.equal(tiers[0], 1);
  assert.equal(tiers.at(-1), 30);
  for (let index = 0; index < tiers.length; index++) {
    const tier = tiers[index];
    const range = PET_FUSION_TIER_CONFIG[tier];
    assert.ok(range.min_den >= 2);
    if (index < tiers.length - 1) {
      assert.equal(range.max_den + 1, PET_FUSION_TIER_CONFIG[tiers[index + 1]].min_den);
    } else {
      assert.equal(range.min_den, 750000001);
      assert.equal(range.max_den, null);
    }
  }
});

test('每區稀有度機率合計 100%，最多七隻寵物，個別機率精確合計 100%', () => {
  for (const tier of tiers) {
    const rates = PET_FUSION_TIER_RATES[tier];
    const rarityTotal = Object.values(rates).reduce((sum, value) => sum + Number(value), 0);
    assert.ok(Math.abs(rarityTotal - 100) < 1e-9, `tier ${tier} rarity total`);
    assert.equal(PET_FUSION_TIER_POOLS[tier].length, 7, `tier ${tier} pool size`);
    const outcomes = getPetFusionPetOdds(tier, rates);
    assert.equal(outcomes.length, 7, `tier ${tier} outcome count`);
    const petTotal = outcomes.reduce((sum, pet) => sum + pet.probability, 0);
    assert.ok(Math.abs(petTotal - 100) < 1e-9, `tier ${tier} pet total`);
    for (let index = 1; index < outcomes.length; index++) {
      assert.ok(outcomes[index - 1].probability >= outcomes[index].probability, `tier ${tier} must sort descending`);
    }
    assert.ok(outcomes.every(pet => pet.name && pet.id && pet.rarity));
  }
});

test('20～25 區只放曙光守望者，26～30 區才同時放入兩隻永恆寵物', () => {
  for (let tier = 20; tier <= 25; tier++) {
    const eternal = PET_FUSION_TIER_POOLS[tier].filter(pet => pet.rarity === 'eternal');
    assert.deepEqual(eternal.map(pet => pet.id), ['eternal_dawn_guardian']);
    assert.equal(eternal[0].selectionWeight, 100);
  }
  for (let tier = 26; tier <= 30; tier++) {
    const eternal = PET_FUSION_TIER_POOLS[tier].filter(pet => pet.rarity === 'eternal');
    assert.deepEqual(eternal.map(pet => pet.id), ETERNAL_PETS.map(pet => pet.id));
    assert.deepEqual(eternal.map(pet => pet.selectionWeight), [60, 40]);
  }
});

test('第 20 區後傳奇與神話逐步降低，不會被永恆／秘密以外的高階品質完全清空', () => {
  for (let tier = 20; tier <= 30; tier++) {
    const rates = PET_FUSION_TIER_RATES[tier];
    assert.ok(rates.legendary + rates.mythic < 10, `tier ${tier}`);
  }
  for (let tier = 25; tier <= 30; tier++) {
    const rates = PET_FUSION_TIER_RATES[tier];
    assert.ok(rates.legendary + rates.mythic <= 5, `tier ${tier}`);
  }
});

test('正式 Supabase migrations 同步 30 區機率、每區七寵物池及管理員永恆欄位', () => {
  const migration = readFileSync(
    new URL('../supabase/migrations/20261206000100_t0218_fusion_30_zones.sql', import.meta.url),
    'utf8'
  );
  const adminMigration = readFileSync(
    new URL('../supabase/migrations/20261206000200_t0218_admin_eternal_odds.sql', import.meta.url),
    'utf8'
  );
  assert.match(migration, /create table if not exists private\\.pet_fusion_tier_pet_catalog/i);
  assert.match(migration, /with tier_rarity_counts\\(tier,rarity,pet_count\\) as/i);
  assert.match(migration, /insert into private\\.pet_fusion_tier_pet_catalog/i);
  assert.match(migration, /insert into public\\.pet_fusion_odds/i);
  assert.match(migration, /create or replace function private\\.perform_pet_fusion/i);
  assert.match(migration, /selection_weight numeric not null check \\(selection_weight > 0\\)/i);
  assert.match(migration, /case when c\\.rarity='eternal' and c\\.tier between 20 and 25 then 100/i);
  assert.match(migration, /p\\.pet_id='eternal_dawn_guardian'/);
  assert.match(migration, /p\\.pet_id in \\('eternal_dawn_guardian','eternal_starwish_deer'\\)/);
  assert.match(adminMigration, /v_allowed text\\[\\]:=array\\['common','rare','legendary','mythic','secret','eternal'\\]/);
  assert.match(adminMigration, /p_tier>30/);
  for (const tier of tiers) {
    const range = PET_FUSION_TIER_CONFIG[tier];
    const max = range.max_den == null ? 'null' : String(range.max_den);
    assert.match(migration, new RegExp('\\\\(' + tier + ',' + range.min_den + ',' + max + ','));
  }
});
