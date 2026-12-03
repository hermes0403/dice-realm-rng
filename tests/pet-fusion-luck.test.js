import test from 'node:test';
import assert from 'node:assert/strict';
import { applyFusionLuckToRates } from '../systems/pets.js';

import { ETERNAL_PETS, ETERNAL_PET_WEIGHTS, ETERNAL_PET_INCOME, ETERNAL_TIER_CONFIG, ETERNAL_TIER_RATES, NEW_DICE } from '../data/eternal-update.js';

test('fusion luck +50% increases mythic and secret proportionally and preserves total', () => {
  const result = applyFusionLuckToRates({ common: 70, rare: 20, legendary: 8.9, mythic: 1, secret: 0.1 }, 50);
  assert.equal(result.rates.mythic, 1.5);
  assert.ok(Math.abs(result.rates.secret - 0.15) < 1e-12);
  assert.equal(result.donorKey, 'common');
  assert.ok(Math.abs(result.rates.common - 69.45) < 1e-12);
  assert.ok(Math.abs(Object.values(result.rates).reduce((a,b)=>a+b,0)-100)<1e-10);
});

test('fusion luck +100% doubles target rarities and deducts 1.1 percentage points', () => {
  const result = applyFusionLuckToRates({ common: 70, rare: 20, legendary: 8.9, mythic: 1, secret: 0.1 }, 100);
  assert.equal(result.rates.mythic, 2);
  assert.equal(result.rates.secret, 0.2);
  assert.ok(Math.abs(result.deductedPercent - 1.1) < 1e-12);
  assert.ok(Math.abs(Object.values(result.rates).reduce((a,b)=>a+b,0)-100)<1e-10);
});

test('fusion luck never creates negative rarity probabilities', () => {
  const result = applyFusionLuckToRates({ common: 0.01, rare: 0.02, legendary: 0.03, mythic: 50, secret: 49.94 }, 500);
  assert.ok(Object.values(result.rates).every(value => value >= 0));
  assert.ok(result.appliedPercent < 500);
  assert.ok(Math.abs(Object.values(result.rates).reduce((a,b)=>a+b,0)-100)<1e-10);
});

test('zero fusion luck leaves base probabilities unchanged', () => {
  const base = { common: 60, rare: 25, legendary: 13, mythic: 1.5, secret: 0.5 };
  assert.deepEqual(applyFusionLuckToRates(base, 0).rates, base);
});


test('永恆階級九個分母區間連續且各組品質機率總和為 100%', () => {
  const tiers = Object.keys(ETERNAL_TIER_CONFIG).map(Number).sort((a,b)=>a-b);
  assert.equal(tiers.length, 13);
  for (let i = 0; i < tiers.length; i++) {
    const range = ETERNAL_TIER_CONFIG[tiers[i]];
    const rates = ETERNAL_TIER_RATES[tiers[i]];
    assert.equal(Object.values(rates).reduce((sum,value)=>sum+value,0), 100);
    assert.equal(rates.eternal, [0.05,0.1,1,5,7,12,49,65,80,90,97,99.5,100][i]);
    if (i < tiers.length - 1) {
      assert.equal(range.max_den + 1, ETERNAL_TIER_CONFIG[tiers[i+1]].min_den);
    } else {
      assert.equal(range.min_den, 200000000);
      assert.equal(range.max_den, null);
    }
  }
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


test('永恆融合九段分母與四種高階品質機率完全符合指定表', () => {
  const expected = [
    [1100001, 5000001, 70, 27.95, 2, 0.05],
    [5000002, 10000000, 63, 30.9, 6, 0.1],
    [10000001, 25000000, 52, 32, 15, 1],
    [25000001, 40000000, 20, 38, 37, 5],
    [40000001, 60000000, 0, 40, 53, 7],
    [60000001, 80000000, 0, 8, 80, 12],
    [80000001, 100000000, 0, 1, 50, 49],
    [100000001, 119999999, 0, 0, 35, 65],
    [120000000, 140000000, 0, 0, 20, 80],
    [140000001, 159999999, 0, 0, 10, 90],
    [160000000, 179999999, 0, 0, 3, 97],
    [180000000, 199999999, 0, 0, 0.5, 99.5],
    [200000000, null, 0, 0, 0, 100]
  ];
  for (let i = 0; i < expected.length; i++) {
    const [min, max, legendary, mythic, secret, eternal] = expected[i];
    const tier = 10 + i;
    assert.deepEqual(ETERNAL_TIER_CONFIG[tier], { min_den: min, max_den: max });
    assert.deepEqual(
      ['legendary', 'mythic', 'secret', 'eternal'].map(key => ETERNAL_TIER_RATES[tier][key]),
      [legendary, mythic, secret, eternal]
    );
  }
  assert.ok(Object.values(ETERNAL_TIER_RATES).every(rates =>
    ['legendary', 'mythic', 'secret', 'eternal'].every(key => key in rates)
  ));
});
