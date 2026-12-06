import test from 'node:test';
import assert from 'node:assert/strict';
import { applyFusionLuckToRates, FUSION_LUCK_RARITY_WEIGHTS } from '../systems/pets.js';
import { ETERNAL_PETS, ETERNAL_PET_WEIGHTS, ETERNAL_PET_INCOME, ETERNAL_TIER_CONFIG, ETERNAL_TIER_RATES, NEW_DICE } from '../data/eternal-update.js';

test('fusion luck rarity weight coefficients are ordered by rarity', () => {
  assert.deepEqual(FUSION_LUCK_RARITY_WEIGHTS, {
    common: 0.01, rare: 0.05, legendary: 0.10, mythic: 0.20, secret: 0.50, eternal: 2.00
  });
});

test('fusion luck +50% increases all rarity weights and normalizes to 100%', () => {
  const base = { common: 70, rare: 20, legendary: 8.9, mythic: 1, secret: 0.1, eternal: 0 };
  const result = applyFusionLuckToRates(base, 50);
  assert.equal(result.appliedPercent, 50);
  assert.equal(result.requestedPercent, 50);
  assert.equal(result.rates.eternal, 0);
  assert.ok(result.rates.rare > base.rare);
  assert.ok(result.rates.legendary > base.legendary);
  assert.ok(result.rates.mythic > base.mythic);
  assert.ok(result.rates.secret > base.secret);
  assert.ok(result.rates.common < base.common);
  assert.ok(Math.abs(Object.values(result.rates).reduce((sum, value) => sum + value, 0) - 100) < 1e-10);
});

test('fusion luck +100% weights eternal most, then secret, and keeps total at 100%', () => {
  const base = { common: 0, rare: 0, legendary: 0.2, mythic: 1.8, secret: 68, eternal: 30 };
  const result = applyFusionLuckToRates(base, 100);
  assert.ok(result.rates.eternal > base.eternal);
  assert.ok(result.rates.secret < base.secret);
  assert.ok(result.rates.mythic < base.mythic);
  assert.ok(result.rates.legendary < base.legendary);
  assert.ok(Math.abs(result.rates.eternal - 46.30105978) < 1e-6);
  assert.ok(Math.abs(result.rates.secret - 52.47453442) < 1e-6);
  assert.ok(Math.abs(Object.values(result.rates).reduce((sum, value) => sum + value, 0) - 100) < 1e-10);
});

test('fusion luck is capped at 100% and never produces negative or invalid odds', () => {
  const base = { common: 0.01, rare: 0.02, legendary: 0.03, mythic: 50, secret: 49.94, eternal: 0 };
  const result = applyFusionLuckToRates(base, 500);
  assert.equal(result.appliedPercent, 100);
  assert.ok(Object.values(result.rates).every(value => Number.isFinite(value) && value >= 0));
  assert.ok(Math.abs(Object.values(result.rates).reduce((sum, value) => sum + value, 0) - 100) < 1e-10);
});

test('zero fusion luck leaves every base probability unchanged', () => {
  const base = { common: 60, rare: 25, legendary: 13, mythic: 1.5, secret: 0.5, eternal: 0 };
  assert.deepEqual(applyFusionLuckToRates(base, 0).rates, base);
});

test('fusion luck is safe for empty, malformed and negative inputs', () => {
  assert.deepEqual(applyFusionLuckToRates({}, 100).rates, {});
  assert.deepEqual(applyFusionLuckToRates({ common: -10, rare: NaN }, 100).rates, { common: 0, rare: 0 });
  assert.equal(applyFusionLuckToRates({ common: 100 }, -20).appliedPercent, 0);
});

test('永恆階級第 10～30 區間連續且各區機率總和為 100%', () => {
  const tiers = Object.keys(ETERNAL_TIER_CONFIG).map(Number).sort((a,b)=>a-b);
  const expectedEternal = [0,0,0,0,0,0,0,0,0,0,6,8,10,12,14,16,19,21,24,26,30];
  assert.equal(tiers.length, 21);
  for (let i = 0; i < tiers.length; i++) {
    const tier = tiers[i];
    const range = ETERNAL_TIER_CONFIG[tier];
    const rates = ETERNAL_TIER_RATES[tier];
    assert.equal(rates.eternal, expectedEternal[i]);
    assert.ok(Math.abs(Object.values(rates).reduce((sum,value)=>sum+value,0)-100)<1e-9);
    if (i < tiers.length - 1) {
      assert.equal(range.max_den + 1, ETERNAL_TIER_CONFIG[tiers[i+1]].min_den);
    } else {
      assert.equal(range.min_den, 750000001);
      assert.equal(range.max_den, null);
    }
  }
});

test('後期區域保留秘密為主、永恆逐步提高，傳奇與神話合計低於 10%', () => {
  assert.deepEqual(
    ['legendary','mythic','secret','eternal'].map(key => ETERNAL_TIER_RATES[20][key]),
    [4,5,85,6]
  );
  assert.deepEqual(
    ['legendary','mythic','secret','eternal'].map(key => ETERNAL_TIER_RATES[25][key]),
    [1,3,80,16]
  );
  assert.deepEqual(
    ['legendary','mythic','secret','eternal'].map(key => ETERNAL_TIER_RATES[26][key]),
    [0.8,2.2,78,19]
  );
  assert.deepEqual(
    ['legendary','mythic','secret','eternal'].map(key => ETERNAL_TIER_RATES[30][key]),
    [0.2,1.8,68,30]
  );
});

test('永恆寵物兩隻的融合比率、技能與每秒收益符合設定', () => {
  assert.equal(ETERNAL_PETS.length, 2);
  assert.deepEqual(ETERNAL_PET_WEIGHTS, [60, 40]);
  assert.deepEqual(ETERNAL_PET_INCOME, { eternal_dawn_guardian: 50000, eternal_starwish_deer: 62500 });
  assert.match(ETERNAL_PETS[0].skill, /運氣 \+35%.*速度 \+35%/);
  assert.match(ETERNAL_PETS[1].skill, /24 小時.*天堂藥水 I（40%）.*幸運藥水 III（60%）/);
});

test('十四顆新增骰子分母與 ID 不重複', () => {
  assert.deepEqual(NEW_DICE.map(dice => dice.den), [
    24888888, 8050000, 110050000, 8255000, 974000,
    350000, 850000, 12500000, 31000000, 42000000,
    88000000, 150000000, 250000000, 400000000
  ]);
  assert.equal(new Set(NEW_DICE.map(dice => dice.id)).size, 14);
});


test('T-0218 fusion preview uses 30 authoritative seven-pet pools with descending exact odds', async () => {
  const {
    PET_FUSION_TIER_CONFIG,
    PET_FUSION_TIER_RATES,
    PET_FUSION_TIER_POOLS,
    getPetFusionPetOdds
  } = await import('../data/pet-fusion.js');
  const tiers = Object.keys(PET_FUSION_TIER_CONFIG).map(Number);
  assert.equal(tiers.length, 30);
  for (const tier of tiers) {
    const pool = PET_FUSION_TIER_POOLS[tier];
    const outcomes = getPetFusionPetOdds(tier, PET_FUSION_TIER_RATES[tier]);
    assert.equal(pool.length, 7, `tier ${tier} candidate count`);
    assert.equal(outcomes.length, 7, `tier ${tier} visible outcome count`);
    assert.ok(Math.abs(outcomes.reduce((sum, pet) => sum + pet.probability, 0) - 100) < 1e-9);
    for (let index = 1; index < outcomes.length; index++) {
      assert.ok(outcomes[index - 1].probability >= outcomes[index].probability);
    }
  }
});
