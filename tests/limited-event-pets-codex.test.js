import test from 'node:test';
import assert from 'node:assert/strict';
import { PETS, EVENT_PETS, PET_BASE_INCOME, PET_IMAGE_ASSETS, getPetFusionPool, petById } from '../data/pets.js';
import { getPetCodexEntries } from '../systems/pets.js';

test('all six limited-event pets appear in the codex with the approved tier and income', () => {
  const expected = [
    ['雪球兔', 'common', 15],
    ['聖誕企鵝', 'common', 30],
    ['拐杖糖精靈', 'mythic', 2500],
    ['雪橇馴鹿', 'legendary', 750],
    ['聖誕雪人', 'rare', 100],
    ['聖誕麋鹿王', 'secret', 9500]
  ];
  assert.equal(EVENT_PETS.filter(pet => !pet.id.startsWith('guild_rarest_')).length, 6);
  for (const [name, rarity, income] of expected) {
    const pet = EVENT_PETS.find(item => item.name === name);
    assert.ok(pet, name);
    assert.equal(pet.rarity, rarity);
    assert.equal(PET_BASE_INCOME[pet.id], income);
    assert.equal(petById(pet.id).id, pet.id);
  }
});

test('limited-event pets are listed as undiscovered and do not enter normal fusion pools', () => {
  const entries = getPetCodexEntries(PETS, []);
  for (const pet of EVENT_PETS.filter(item => !item.id.startsWith('guild_rarest_'))) {
    assert.equal(entries.find(item => item.id === pet.id)?.discovered, false, pet.name);
    assert.ok(!getPetFusionPool(pet.rarity).some(item => item.id === pet.id), pet.name);
  }
  assert.equal(entries.filter(item => item.id.startsWith('guild_rarest_')).length, 1, '餘燼龍 variants share one codex entry');
});

test('limited-event pets become discovered from saved ownership or discovery records', () => {
  const target = EVENT_PETS[0];
  const entries = getPetCodexEntries(PETS, [target.id]);
  assert.equal(entries.find(item => item.id === target.id)?.discovered, true);
});


test('all limited-event pets resolve to independent high-resolution SVG assets', () => {
  for (const pet of EVENT_PETS.filter(item => !item.id.startsWith('guild_rarest_'))) {
    assert.match(PET_IMAGE_ASSETS[pet.id], /^\.\/assets\/pets\/christmas-[a-z-]+-final\.jpg$/);
  }
});


test('codex sorts all pets by rarity, then ascending income within each rarity', () => {
  const entries = getPetCodexEntries(PETS, []);
  const rarityOrder = ['common', 'rare', 'legendary', 'mythic', 'secret'];
  const rank = pet => rarityOrder.indexOf(pet.rarity);
  for (let i = 1; i < entries.length; i++) {
    const previous = entries[i - 1];
    const current = entries[i];
    assert.ok(rank(previous) <= rank(current), `${previous.name} must not follow ${current.name}`);
    if (previous.rarity === current.rarity) {
      assert.ok(
        (PET_BASE_INCOME[previous.id] || 0) <= (PET_BASE_INCOME[current.id] || 0),
        `${previous.name} must not earn more than ${current.name}`
      );
    }
  }
  for (const pet of EVENT_PETS.filter(item => !item.id.startsWith('guild_rarest_'))) {
    assert.ok(entries.some(entry => entry.id === pet.id), pet.name);
  }
  assert.equal(entries.filter(entry => entry.id.startsWith('guild_rarest_')).length, 1);

  const special = { id: 'test-special-rarity', name: '特殊品質測試寵物', rarity: 'admin' };
  const withSpecial = getPetCodexEntries([...PETS, special], []);
  assert.equal(withSpecial.at(-1).id, special.id);
});

test('餘燼龍黃金與鑽石變異共用單一圖鑑項目並保留變異發現狀態', () => {
  const variants = ['guild_rarest_gold_a', 'guild_rarest_diamond_a'];
  for (const variantId of variants) {
    const entries = getPetCodexEntries([...PETS, ...EVENT_PETS], [variantId]);
    const dragons = entries.filter(item => item.id.startsWith('guild_rarest_'));
    assert.equal(dragons.length, 1);
    assert.equal(dragons[0].id, 'guild_rarest_a');
    assert.equal(dragons[0].name, '餘燼龍');
    assert.equal(dragons[0].discovered, true);
  }
});
