import test from 'node:test';
import assert from 'node:assert/strict';
import { setupAdminPetOddsUI } from '../admin/pet-odds.js';
import { PET_FUSION_TIER_CONFIG, PET_FUSION_TIER_RATES } from '../data/pet-fusion.js';
import { PET_RARITIES } from '../data/pets.js';

test('資料庫可同步覆蓋全部 30 區，包含永恆機率欄位', async () => {
  globalThis.document = { getElementById: () => null };
  const config = JSON.parse(JSON.stringify(PET_FUSION_TIER_CONFIG));
  const rates = JSON.parse(JSON.stringify(PET_FUSION_TIER_RATES));
  const rows = [
    { tier: 10, min_den: 150001, max_den: 200000, rates: { common: 0, rare: 5, legendary: 45, mythic: 42, secret: 7.9, eternal: 0.1 } },
    { tier: 20, min_den: 25000001, max_den: 40000000, rates: { common: 0, rare: 0, legendary: 4, mythic: 5, secret: 85, eternal: 6 } },
    { tier: 25, min_den: 120000001, max_den: 150000000, rates: { common: 0, rare: 0, legendary: 1, mythic: 3, secret: 80, eternal: 16 } },
    { tier: 30, min_den: 750000001, max_den: null, rates: { common: 0, rare: 0, legendary: 0.2, mythic: 1.8, secret: 68, eternal: 30 } }
  ];
  const supabaseClient = {
    from: () => ({
      select: () => ({
        order: async () => ({ data: rows, error: null })
      })
    })
  };
  const ui = setupAdminPetOddsUI({
    PET_TIER_RATES: rates,
    PET_TIER_CONFIG: config,
    PET_RARITIES,
    supabaseClient,
    isAdmin: () => false,
    toast: () => {},
    loadAdminPetFusionLogs: () => {},
    renderPetChance: () => {},
    dicePairTier: () => 10,
    byId: () => null,
    escapeHTML: value => String(value)
  });
  await ui.loadPetFusionOdds();
  assert.deepEqual(config[10], { min_den: 150001, max_den: 200000 });
  assert.deepEqual(rates[10], rows[0].rates);
  assert.deepEqual(config[20], { min_den: 25000001, max_den: 40000000 });
  assert.deepEqual(rates[20], rows[1].rates);
  assert.deepEqual(config[25], { min_den: 120000001, max_den: 150000000 });
  assert.deepEqual(rates[25], rows[2].rates);
  assert.deepEqual(config[30], { min_den: 750000001, max_den: null });
  assert.deepEqual(rates[30], rows[3].rates);
  assert.equal(PET_RARITIES.some(rarity => rarity.id === 'eternal'), true);
});


test('正式頁面的管理員機率編輯器與融合預覽共用同一組 30 區設定物件', async () => {
  const { readFile } = await import('node:fs/promises');
  const script = await readFile(new URL('../script.js', import.meta.url), 'utf8');
  assert.match(script, /PET_TIER_RATES: PET_FUSION_TIER_RATES, PET_TIER_CONFIG: PET_FUSION_TIER_CONFIG/);
  assert.match(script, /PET_TIER_CONFIG: PET_FUSION_TIER_CONFIG, PET_TIER_RATES: PET_FUSION_TIER_RATES/);
});
