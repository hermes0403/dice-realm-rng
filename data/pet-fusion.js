import { PETS, PET_INDIVIDUAL_ODDS, PET_TIER_CONFIG, PET_TIER_RATES } from './pets.js?v=20261206-t0218-fusion-30-zones';
import { ETERNAL_PETS, ETERNAL_PET_WEIGHTS, ETERNAL_TIER_CONFIG, ETERNAL_TIER_RATES } from './eternal-update.js?v=20261206-t0218-fusion-30-zones';

export const PET_FUSION_TIER_CONFIG = Object.freeze({ ...PET_TIER_CONFIG, ...ETERNAL_TIER_CONFIG });
export const PET_FUSION_TIER_RATES = Object.freeze({ ...PET_TIER_RATES, ...ETERNAL_TIER_RATES });

const RARITY_COUNTS = Object.freeze({
  early: { common: 3, rare: 2, legendary: 1, mythic: 1 },
  lowerMid: { rare: 2, legendary: 3, mythic: 2 },
  mid: { legendary: 2, mythic: 3, secret: 2 },
  upperMid: { legendary: 2, mythic: 2, secret: 2, eternal: 1 },
  high: { legendary: 1, mythic: 1, secret: 4, eternal: 1 },
  endgame: { legendary: 1, mythic: 1, secret: 3, eternal: 2 }
});

export function getPetFusionRarityCounts(tier) {
  const value = Number(tier);
  if (value >= 1 && value <= 3) return RARITY_COUNTS.early;
  if (value >= 4 && value <= 6) return RARITY_COUNTS.lowerMid;
  if (value >= 7 && value <= 9) return RARITY_COUNTS.mid;
  if (value === 10) return { rare: 1, legendary: 2, mythic: 1, secret: 2, eternal: 1 };
  if (value >= 11 && value <= 19) return RARITY_COUNTS.upperMid;
  if (value >= 20 && value <= 25) return RARITY_COUNTS.high;
  if (value >= 26 && value <= 30) return RARITY_COUNTS.endgame;
  return {};
}

const NORMAL_POOLS = Object.fromEntries(
  ['common', 'rare', 'legendary', 'mythic', 'secret'].map(rarity => [
    rarity,
    PETS.filter(pet => pet.rarity === rarity && !pet.adminOnly && !pet.uniqueReward && !pet.unobtainable)
  ])
);

function buildTierPool(tier) {
  const counts = getPetFusionRarityCounts(tier);
  const pool = [];
  for (const [rarity, count] of Object.entries(counts)) {
    if (rarity === 'eternal') {
      const eternalPets = tier <= 25 ? ETERNAL_PETS.slice(0, 1) : ETERNAL_PETS;
      eternalPets.forEach((pet, index) => {
        pool.push({
          ...pet,
          selectionWeight: tier <= 25 ? 100 : (Number(ETERNAL_PET_WEIGHTS[index]) || 1)
        });
      });
      continue;
    }
    const candidates = NORMAL_POOLS[rarity] || [];
    const weights = PET_INDIVIDUAL_ODDS[rarity] || [];
    if (!candidates.length || count <= 0) continue;
    const start = ((tier - 1) * count) % candidates.length;
    for (let index = 0; index < Math.min(count, candidates.length); index++) {
      const candidateIndex = (start + index) % candidates.length;
      pool.push({
        ...candidates[candidateIndex],
        selectionWeight: Number(weights[candidateIndex]) > 0 ? Number(weights[candidateIndex]) : 1
      });
    }
  }
  return Object.freeze(pool);
}

export const PET_FUSION_TIER_POOLS = Object.freeze(
  Object.fromEntries(Array.from({ length: 30 }, (_, index) => {
    const tier = index + 1;
    return [tier, buildTierPool(tier)];
  }))
);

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
