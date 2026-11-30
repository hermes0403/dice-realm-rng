import test from 'node:test';
import assert from 'node:assert/strict';
import { D } from '../data/dice.js';
import { POTIONS } from '../data/equipment.js';
import { NEW_DICE } from '../data/eternal-update.js';
import {
  HEAVEN_MIDDLE_IDS,
  buildHeavenBaseEntries,
  applyHeavenPotionWeights,
  heavenWeatherBonus,
  applyHeavenWeatherWeights,
  consumeHeavenPotionCharge
} from '../systems/heaven-potion-odds.js';
import { applyGlitchWeight } from '../systems/glitch-dice.js';
import { addWeatherDiceOdds } from '../systems/dice.js';

const ALL_DICE = [...D, ...NEW_DICE];
const byId = id => ALL_DICE.find(dice => dice.id === id);

test('天堂 I／II 四組基礎表固定骰子、數量及總和正確', () => {
  const cases = [
    { heaven2: false, high: false, fixed: 'd12', percent: 20, error: 0.005, count: 40 },
    { heaven2: false, high: true, fixed: 'd13', percent: 19, error: 0.005, count: 39 },
    { heaven2: true, high: false, fixed: 'd14', percent: 15, error: 0.07, count: 38 },
    { heaven2: true, high: true, fixed: 'd15', percent: 17, error: 0.07, count: 38 }
  ];
  for (const item of cases) {
    const entries = buildHeavenBaseEntries(byId, item.heaven2, item.high);
    assert.equal(entries.length, item.count);
    assert.equal(entries.find(entry => entry.dice.id === item.fixed).weight, item.percent);
    assert.equal(entries.find(entry => entry.dice.id === 'd64').weight, item.error);
    assert.ok(Math.abs(entries.reduce((sum, entry) => sum + entry.weight, 0) - 100) < 1e-10);
    assert.equal(new Set(entries.map(entry => entry.dice.id)).size, entries.length);
  }
});

test('本次九顆新骰子的名稱與分母完全符合設定', () => {
  const expected = new Map([
    ['翠玉骰子', 350000],
    ['炎晶骰子', 850000],
    ['遠古遺物骰子', 12500000],
    ['帝王骰子', 31000000],
    ['鏡界骰子', 42000000],
    ['無聲骰子', 88000000],
    ['禁忌檔案骰子', 150000000],
    ['萬象骰子', 250000000],
    ['禁域骰子', 400000000]
  ]);
  for (const [name, den] of expected) {
    const dice = NEW_DICE.find(item => item.name === name);
    assert.ok(dice, 'missing ' + name);
    assert.equal(dice.den, den);
    assert.ok(HEAVEN_MIDDLE_IDS.includes(dice.id), 'heaven pool missing ' + name);
  }
});

test('本次九顆新骰子都能進入天堂藥水 I／II 四組抽選表', () => {
  const newIds = ['d73', 'd74', 'd75', 'd76', 'd77', 'd78', 'd79', 'd80', 'd81'];
  for (const id of newIds) {
    assert.ok(HEAVEN_MIDDLE_IDS.includes(id), `Heaven pool missing ${id}`);
    for (const [heaven2, high] of [[false, false], [false, true], [true, false], [true, true]]) {
      const entries = buildHeavenBaseEntries(byId, heaven2, high);
      assert.ok(entries.some(entry => entry.dice.id === id), `table missing ${id}`);
    }
  }
});

test('四組中間骰子依分母遞增、權重嚴格遞減且包含奇點骰子', () => {
  assert.ok(HEAVEN_MIDDLE_IDS.includes('d20'));
  for (const [heaven2, high] of [[false, false], [false, true], [true, false], [true, true]]) {
    const fixedId = heaven2 ? (high ? 'd15' : 'd14') : (high ? 'd13' : 'd12');
    const entries = buildHeavenBaseEntries(byId, heaven2, high)
      .filter(entry => HEAVEN_MIDDLE_IDS.includes(entry.dice.id) && entry.dice.id !== fixedId);
    assert.equal(entries.length, HEAVEN_MIDDLE_IDS.length - (HEAVEN_MIDDLE_IDS.includes(fixedId) ? 1 : 0) - (heaven2 ? 1 : 0));
    for (let i = 1; i < entries.length; i++) {
      assert.ok(entries[i].dice.den > entries[i - 1].dice.den);
      assert.ok(entries[i].weight < entries[i - 1].weight);
    }
  }
});

test('天氣加成仍只作用於 1,000,000 至 100,000,000 的骰子', () => {
  const dice = den => ({ den });
  assert.equal(heavenWeatherBonus(dice(999999), ['hell'], false, false), 0);
  assert.equal(heavenWeatherBonus(dice(1000000), ['hell'], false, false), 4);
  assert.equal(heavenWeatherBonus(dice(100000000), ['hell'], false, false), 4);
  assert.equal(heavenWeatherBonus(dice(100000001), ['hell'], false, false), 0);
  assert.equal(heavenWeatherBonus(dice(110050000), ['hell'], false, false), 0);
  assert.equal(heavenWeatherBonus(dice(1000000), ['glitch'], false, false), 5);
  assert.equal(heavenWeatherBonus(dice(1000000), ['hell'], false, true), 4.5);
  assert.equal(heavenWeatherBonus(dice(1000000), ['glitch'], false, true), 6);
  assert.equal(heavenWeatherBonus(dice(1000000), ['hell'], true, true), 5);
  assert.equal(heavenWeatherBonus(dice(1000000), ['glitch'], true, true), 7);
});


test('四顆故障骰子在普通池及四張天堂表中都有正權重，可被抽中', () => {
  const glitchIds = ['d64', 'd65', 'd66', 'd67'];
  const ordinaryPool = ALL_DICE.filter(dice => !dice.weather);
  for (const id of glitchIds) {
    const dice = ordinaryPool.find(item => item.id === id);
    assert.ok(dice, `ordinary pool missing ${id}`);
    assert.ok(applyGlitchWeight(dice, 1 / dice.den, false) > 0);
  }
  for (const [heaven2, high] of [[false, false], [false, true], [true, false], [true, true]]) {
    const entries = buildHeavenBaseEntries(byId, heaven2, high);
    for (const id of glitchIds) {
      const entry = entries.find(item => item.dice.id === id);
      assert.ok(entry, `heaven table missing ${id}`);
      assert.ok(entry.weight > 0, `heaven table has no weight for ${id}`);
      const weatherEntry = applyHeavenWeatherWeights([entry], ['glitch'], heaven2, !heaven2)[0];
      const expected = entry.weight * (1 + heavenWeatherBonus(entry.dice, ['glitch'], heaven2, !heaven2) / 100);
      assert.ok(Math.abs(weatherEntry.weight - expected) < 1e-10, `heaven mode unexpectedly applied glitch x10 to ${id}`);
    }
  }
});

test('普通擲骰的地獄與故障同時存在時採加法 9% 權重，顯示分母與抽選一致', () => {
  const dice = byId('d30');
  assert.equal(heavenWeatherBonus(dice, ['hell', 'glitch'], false, false), 9);
  assert.equal(Math.floor(dice.den / (1 + heavenWeatherBonus(dice, ['hell', 'glitch'], false, false) / 100)), Math.floor(dice.den / 1.09));
});


test('四組機率表套用最大天氣與故障倍率後仍無負值或超過 100% 的單項', () => {
  for (const [heaven2, high] of [[false, false], [false, true], [true, false], [true, true]]) {
    const entries = buildHeavenBaseEntries(byId, heaven2, high);
    for (const weatherTypes of [['hell'], ['glitch'], ['hell', 'glitch']]) {
      const boosted = applyHeavenWeatherWeights(entries, weatherTypes, heaven2, true);
      assert.ok(boosted.every(entry => Number.isFinite(entry.weight) && entry.weight >= 0 && entry.weight <= 100));
      assert.ok(boosted.reduce((sum, entry) => sum + entry.weight, 0) > 0);
    }
  }
});

test('天堂藥水期間故障骰子不套用故障天氣 x10，僅保留天堂天氣加成', () => {
  const entries = ALL_DICE.filter(dice => dice.glitchBonus).map(dice => ({ dice, weight: 2 }));
  const boosted = applyHeavenWeatherWeights(entries, ['glitch'], false, false);
  assert.equal(boosted.length, 4);
  for (const entry of boosted) {
    const expected = 2 * (1 + heavenWeatherBonus(entry.dice, ['glitch'], false, false) / 100);
    assert.ok(Math.abs(entry.weight - expected) < 1e-10);
    assert.ok(entry.weight < applyGlitchWeight(entry.dice, expected, true));
  }
});

test('未使用天堂藥水時故障天氣仍將故障骰子權重乘以 10', () => {
  const dice = byId('d65');
  const baseWeight = 2;
  assert.equal(applyGlitchWeight(dice, baseWeight, true), baseWeight * 10);
  assert.equal(applyGlitchWeight(dice, baseWeight, false), baseWeight);
});


test('天堂 I 創世骰子與天堂 II 終焉骰子的四組基礎機率均錨定 1.5%', () => {
  const cases = [
    { heaven2: false, high: false, target: 'd21' },
    { heaven2: false, high: true, target: 'd21' },
    { heaven2: true, high: false, target: 'd23' },
    { heaven2: true, high: true, target: 'd23' }
  ];
  for (const item of cases) {
    const entries = buildHeavenBaseEntries(byId, item.heaven2, item.high);
    const target = entries.find(entry => entry.dice.id === item.target);
    assert.ok(target, `missing target ${item.target}`);
    assert.ok(Math.abs(target.weight - 1.5) < 1e-9, `unexpected ${item.target} weight: ${target.weight}`);
    assert.ok(Math.abs(entries.reduce((sum, entry) => sum + entry.weight, 0) - 100) < 1e-10);
  }
});

test('四組基礎表的中間骰子均依既定稀有度順序嚴格遞減', () => {
  for (const [heaven2, high] of [[false, false], [false, true], [true, false], [true, true]]) {
    const fixedId = heaven2 ? (high ? 'd15' : 'd14') : (high ? 'd13' : 'd12');
    const middle = buildHeavenBaseEntries(byId, heaven2, high)
      .filter(entry => HEAVEN_MIDDLE_IDS.includes(entry.dice.id) && entry.dice.id !== fixedId);
    for (let index = 1; index < middle.length; index++) {
      assert.ok(middle[index].weight < middle[index - 1].weight);
    }
  }
});

test('地獄與故障天氣仍依原規則提高目標骰子的原始權重', () => {
  for (const [heaven2, high, targetId] of [
    [false, false, 'd21'], [false, true, 'd21'],
    [true, false, 'd23'], [true, true, 'd23']
  ]) {
    const entries = buildHeavenBaseEntries(byId, heaven2, high);
    const baseTarget = entries.find(entry => entry.dice.id === targetId).weight;
    for (const weatherTypes of [['hell'], ['glitch'], ['hell', 'glitch']]) {
      const boosted = applyHeavenWeatherWeights(entries, weatherTypes, heaven2, true, weatherTypes.includes('glitch'));
      const target = boosted.find(entry => entry.dice.id === targetId);
      const expected = baseTarget * (1 + heavenWeatherBonus(target.dice, weatherTypes, heaven2, true) / 100);
      assert.ok(target.weight > baseTarget);
      assert.ok(Math.abs(target.weight - expected) < 1e-10);
    }
  }
});


test('天堂 II 基礎池不含彗星骰子；天堂 I 低運氣固定包含彗星骰子', () => {
  const heaven1 = buildHeavenBaseEntries(byId, false, false);
  const heaven2 = buildHeavenBaseEntries(byId, true, false);
  assert.equal(heaven1.find(entry => entry.dice.id === 'd12')?.weight, 20);
  assert.equal(heaven2.some(entry => entry.dice.id === 'd12'), false);
  assert.equal(heaven2.find(entry => entry.dice.id === 'd14')?.weight, 15);
  assert.equal(heaven2.some(entry => entry.dice.id === 'd13'), false);
  assert.ok(heaven2.every(entry => entry.dice.den >= 16384));
});

test('天堂藥水多抽數會保留模式，直到最後一抽才清空', () => {
  const potions = { angelCharges: 2, angelMode: 'angel2' };
  assert.equal(consumeHeavenPotionCharge(potions), true);
  assert.deepEqual(potions, { angelCharges: 1, angelMode: 'angel2' });
  assert.equal(consumeHeavenPotionCharge(potions), true);
  assert.deepEqual(potions, { angelCharges: 0, angelMode: '' });
  assert.equal(consumeHeavenPotionCharge(potions), false);
  assert.deepEqual(potions, { angelCharges: 0, angelMode: '' });
});

test('待使用天堂藥水模式不會被另一種類型覆蓋', async () => {
  const source = await (await import('node:fs/promises')).readFile(
    new URL('../ui/potions.js', import.meta.url), 'utf8'
  );
  assert.match(source, /pendingCharges > 0 && pendingMode && pendingMode !== id/);
  assert.match(source, /請先完成目前抽數/);
});


test('天堂 II 天氣限定骰子也遵守最低分母 1/16384', () => {
  const entries = [{ dice: { id: 'base', den: 16384 }, weight: 100 }];
  const pool = [
    { id: 'rain-common', den: 9800, weather: 'rain' },
    { id: 'rain-minimum', den: 16384, weather: 'rain' },
    { id: 'rain-rare', den: 85500, weather: 'rain' }
  ];
  const heaven2 = addWeatherDiceOdds(entries.map(entry => ({ ...entry })), pool, ['rain'], 16384);
  assert.deepEqual(heaven2.map(entry => entry.dice.id), ['base', 'rain-minimum', 'rain-rare']);
  const heaven1 = addWeatherDiceOdds(entries.map(entry => ({ ...entry })), pool, ['rain'], 2049);
  assert.ok(heaven1.some(entry => entry.dice.id === 'rain-common'));
});


test('天堂藥水 I／II／III 使用指定分母門檻、倍率並正規化至 100%', () => {
  const cases = [
    { mode: 'angel1', threshold: 10000, multiplier: 251 },
    { mode: 'angel2', threshold: 70000, multiplier: 501 },
    { mode: 'angel3', threshold: 150000, multiplier: 801 }
  ];
  for (const item of cases) {
    const entries = [
      { dice: { id: 'below', den: item.threshold - 1 }, weight: 20 },
      { dice: { id: 'at', den: item.threshold }, weight: 30 },
      { dice: { id: 'above', den: item.threshold + 1 }, weight: 50 }
    ];
    const result = applyHeavenPotionWeights(entries, item.mode);
    const totalRaw = 20 + 80 * item.multiplier;
    assert.ok(Math.abs(result.reduce((sum, entry) => sum + entry.weight, 0) - 100) < 1e-10);
    assert.ok(Math.abs(result.find(entry => entry.dice.id === 'below').weight - 20 / totalRaw * 100) < 1e-10);
    assert.ok(Math.abs(result.find(entry => entry.dice.id === 'at').weight - 30 * item.multiplier / totalRaw * 100) < 1e-10);
  }
});

test('天堂藥水 III 配方正確消耗天堂 II、時空座標與維度骰子', () => {
  const potion = POTIONS.find(item => item.id === 'angel3');
  assert.ok(potion, '天堂藥水 III missing');
  assert.deepEqual(potion.recipe, [['potion:angel2', 1], ['d29', 1], ['d19', 1]]);
  assert.equal(byId('d29').den, 99999);
  assert.equal(byId('d19').den, 524288);
});
