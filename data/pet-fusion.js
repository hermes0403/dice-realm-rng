import { PETS, PET_TIER_CONFIG, PET_TIER_RATES } from './pets.js?v=20261206-t0218-fusion-30-zones';
import { ETERNAL_PETS, ETERNAL_TIER_CONFIG, ETERNAL_TIER_RATES } from './eternal-update.js?v=20261206-t0218-fusion-30-zones';

export const PET_FUSION_TIER_CONFIG = { ...PET_TIER_CONFIG, ...ETERNAL_TIER_CONFIG };
export const PET_FUSION_TIER_RATES = { ...PET_TIER_RATES, ...ETERNAL_TIER_RATES };

// These IDs and weights mirror private.pet_fusion_tier_pet_catalog in production.
// Keeping the same explicit pool on both sides makes preview odds identical to the RPC.
const TIER_POOL_ROWS = {
  1: ['c1:15','c2:15','c3:15','r1:15','r2:15','l2:15','m1:15'],
  2: ['c4:14','c5:12','c6:11','r3:14','r5:12','l3:14','m3:14'],
  3: ['c7:9','c8:5','c1:15','r6:10','r7:9','l4:13','m4:13'],
  4: ['r8:7','r9:5','l3:14','l4:13','l5:12','m8:7','m9:5'],
  5: ['r1:15','r2:15','l6:10','l7:9','l8:7','m1:15','m3:14'],
  6: ['r3:14','r5:12','l9:5','l2:15','l3:14','m4:13','m5:12'],
  7: ['l6:10','l7:9','m4:13','m5:12','m6:10','s1:25','s2:22'],
  8: ['l8:7','l9:5','m7:9','m8:7','m9:5','s3:18','s4:15'],
  9: ['l2:15','l3:14','m1:15','m3:14','m4:13','s5:12','s6:8'],
  10: ['l3:14','m3:13','m5:12','s1:25','s2:22','s3:18','s4:15'],
  11: ['l4:13','m6:10','m7:9','s1:25','s2:22','s5:12','s6:8'],
  12: ['l5:12','m8:7','m9:5','s3:18','s4:15','s5:12','s6:8'],
  13: ['l6:10','m1:15','m3:14','s1:25','s2:22','s3:18','s4:15'],
  14: ['l7:9','m4:13','m5:12','s1:25','s2:22','s5:12','s6:8'],
  15: ['l8:7','m6:10','m7:9','s3:18','s4:15','s5:12','s6:8'],
  16: ['l9:5','m8:7','m9:5','s1:25','s2:22','s3:18','s4:15'],
  17: ['l2:15','m1:15','m3:14','s1:25','s2:22','s5:12','s6:8'],
  18: ['l3:14','m4:13','m5:12','s3:18','s4:15','s5:12','s6:8'],
  19: ['l4:13','m6:10','m7:9','s1:25','s2:22','s3:18','s4:15'],
  20: ['l5:12','m5:12','s1:25','s2:22','s5:12','s6:8','eternal_dawn_guardian:100'],
  21: ['l6:10','m6:10','s3:18','s4:15','s5:12','s6:8','eternal_dawn_guardian:100'],
  22: ['l7:9','m7:9','s1:25','s2:22','s3:18','s4:15','eternal_dawn_guardian:100'],
  23: ['l8:7','m8:7','s1:25','s2:22','s5:12','s6:8','eternal_dawn_guardian:100'],
  24: ['l9:5','m9:5','s3:18','s4:15','s5:12','s6:8','eternal_dawn_guardian:100'],
  25: ['l2:15','m1:15','s1:25','s2:22','s3:18','s4:15','eternal_dawn_guardian:100'],
  26: ['l3:14','m3:14','s4:15','s5:12','s6:8','eternal_dawn_guardian:60','eternal_starwish_deer:40'],
  27: ['l4:13','m4:13','s1:25','s2:22','s3:18','eternal_dawn_guardian:60','eternal_starwish_deer:40'],
  28: ['l5:12','m5:12','s4:15','s5:12','s6:8','eternal_dawn_guardian:60','eternal_starwish_deer:40'],
  29: ['l6:10','m6:10','s1:25','s2:22','s3:18','eternal_dawn_guardian:60','eternal_starwish_deer:40'],
  30: ['l7:9','m7:9','s4:15','s5:12','s6:8','eternal_dawn_guardian:60','eternal_starwish_deer:40']
};

const PET_BY_ID = new Map([...PETS, ...ETERNAL_PETS].map(pet => [pet.id, pet]));
export const PET_FUSION_TIER_POOLS = Object.freeze(Object.fromEntries(
  Object.entries(TIER_POOL_ROWS).map(([tier, rows]) => [Number(tier), Object.freeze(rows.map(row => {
    const [id, rawWeight] = row.split(':');
    const pet = PET_BY_ID.get(id);
    if (!pet) throw new Error(`T-0218 fusion pool references unknown pet: ${id}`);
    return Object.freeze({ ...pet, selectionWeight: Number(rawWeight) });
  }))])
));

export function getPetFusionRarityCounts(tier) {
  const counts = {};
  for (const pet of PET_FUSION_TIER_POOLS[Number(tier)] || []) {
    counts[pet.rarity] = (counts[pet.rarity] || 0) + 1;
  }
  return counts;
}

export function getPetFusionTierPool(tier) {
  return PET_FUSION_TIER_POOLS[Number(tier)] || [];
}

export function getPetFusionPetOdds(tier, rarityRates = {}) {
  const pool = getPetFusionTierPool(tier);
  const totals = {};
  for (const pet of pool) totals[pet.rarity] = (totals[pet.rarity] || 0) + pet.selectionWeight;
  return pool.map(pet => ({
    ...pet,
    probability: totals[pet.rarity] > 0
      ? (Number(rarityRates[pet.rarity]) || 0) * pet.selectionWeight / totals[pet.rarity]
      : 0
  })).filter(pet => pet.probability > 0)
    .sort((a, b) => b.probability - a.probability || a.name.localeCompare(b.name, 'zh-Hant'));
}

export function rollPetFusionPet(tier, rarity, random = Math.random) {
  const candidates = getPetFusionTierPool(tier).filter(pet => pet.rarity === rarity);
  const total = candidates.reduce((sum, pet) => sum + pet.selectionWeight, 0);
  if (!candidates.length || total <= 0) return null;
  let roll = Math.max(0, Math.min(0.999999999999, Number(random()) || 0)) * total;
  for (const pet of candidates) {
    roll -= pet.selectionWeight;
    if (roll < 0) return pet;
  }
  return candidates[candidates.length - 1];
}
