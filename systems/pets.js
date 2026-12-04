/** Pet gameplay, inventory, fusion preview, and pet-related skill calculations. */
import { resolveSecretLoginReward, resolveSecretRollRewards, resolveSecretSpeedSkill, taipeiDateKey } from './secret-pet-skills.js?v=20261122-secret-skill-swap-v1';
import { unlockedDiceCount, consumeUnlockedDice } from './dice-locks.js';

/** Build codex entries while excluding retired pets for every player, including previous owners. */
import { EVENT_PETS, PET_BASE_INCOME } from '../data/pets.js?v=20261203-christmas-pet-assets';
export function getPetCodexEntries(petDefinitions = [], discoveredIds = []) {
  const discovered = new Set(Array.isArray(discoveredIds) ? discoveredIds : []);
  const definitions = Array.isArray(petDefinitions) ? petDefinitions : [];
  const knownIds = new Set(definitions.map(pet => pet?.id).filter(Boolean));
  const rarityOrder = ['common', 'rare', 'legendary', 'mythic', 'secret'];
  return [...definitions, ...EVENT_PETS.filter(pet => !knownIds.has(pet.id))]
    .filter(pet => pet && pet.unobtainable !== true)
    .sort((a, b) => {
      const rankA = rarityOrder.indexOf(a.rarity);
      const rankB = rarityOrder.indexOf(b.rarity);
      const rarityDiff = (rankA < 0 ? rarityOrder.length : rankA) - (rankB < 0 ? rarityOrder.length : rankB);
      if (rarityDiff !== 0) return rarityDiff;
      const incomeA = Number(PET_BASE_INCOME[a.id]) || 0;
      const incomeB = Number(PET_BASE_INCOME[b.id]) || 0;
      return incomeA - incomeB || String(a.name || '').localeCompare(String(b.name || ''), 'zh-Hant');
    })
    .map(pet => ({ ...pet, discovered: discovered.has(pet.id) }));
}
const DAY_MS = 24 * 60 * 60 * 1000;
const HALF_DAY_MS = 12 * 60 * 60 * 1000;
const TEN_MINUTES_MS = 10 * 60 * 1000;
const THOUSAND_ROLLS = 1000;
const DAILY_CAP = 100_000_000;

function clamp(value, min, max) {
  return Math.min(max, Math.max(min, Number(value) || 0));
}

function formatRemaining(milliseconds) {
  const seconds = Math.max(0, Math.ceil(milliseconds / 1000));
  const hours = Math.floor(seconds / 3600);
  const minutes = Math.floor((seconds % 3600) / 60);
  const remainingSeconds = seconds % 60;
  if (hours > 0) return hours + ' 小時 ' + minutes + ' 分';
  if (minutes > 0) return minutes + ' 分 ' + remainingSeconds + ' 秒';
  return remainingSeconds + ' 秒';
}

function cooldownProgress(lastUsedAt, duration, now) {
  const last = Math.max(0, Number(lastUsedAt) || 0);
  if (!last) return { percent: 100, ready: true, remaining: 0, detail: '已就緒，可使用' };
  const elapsed = clamp(now - last, 0, duration);
  const remaining = Math.max(0, duration - elapsed);
  return {
    percent: elapsed / duration * 100,
    ready: remaining <= 0,
    remaining,
    detail: remaining > 0 ? '剩餘 ' + formatRemaining(remaining) : '已就緒，可使用'
  };
}

/** Calculate display-only progress for existing pet skills; never changes gameplay state. */
export function getPetSkillProgress(petId, state = {}, now = Date.now(), localLastUse = 0) {
  if (petId === 's1') {
    const progress = cooldownProgress(state.petSkillSecretDailyLastClaimAt, DAY_MS, now);
    return { title: '幸運藥水 III', status: progress.ready ? '可領取' : '冷卻中', ...progress };
  }

  if (petId === 'eternal_starwish_deer') {
    const progress = cooldownProgress(state.petSkillEternalLastClaimAt, DAY_MS, now);
    return { title: '每日隨機藥水', status: progress.ready ? '可領取' : '冷卻中', ...progress };
  }

  if (petId === 's3') {
    const skill = state.petSkillSpeed || {};
    const last = Math.max(Number(skill.activatedAt) || 0, Number(localLastUse) || 0);
    const cooldownUntil = Math.max(Number(skill.cooldownUntil) || 0, last + HALF_DAY_MS);
    const expiresAt = Number(skill.expiresAt) || 0;
    if (expiresAt > now) {
      const remaining = expiresAt - now;
      return {
        title: '速度 +100%',
        status: '技能生效中',
        percent: clamp(remaining / TEN_MINUTES_MS * 100, 0, 100),
        ready: false,
        remaining,
        detail: '效果剩餘 ' + formatRemaining(remaining)
      };
    }
    const progress = cooldownProgress(cooldownUntil > now ? cooldownUntil - HALF_DAY_MS : 0, HALF_DAY_MS, now);
    return { title: '速度 +100%', status: progress.ready ? '可啟動' : '冷卻中', ...progress };
  }

  if (petId === 's6' || petId === 'm1') {
    const requiredBonus = petId === 's6' ? 500 : 100;
    const chargeReady = Number(state.petSkillLuckCharges) > 0
      && Number(state.petSkillLuckBonus) === requiredBonus;
    const currentRolls = Math.max(0, Math.floor(Number(state.rolls) || 0));
    const progressRolls = currentRolls % THOUSAND_ROLLS;
    const remainingRolls = chargeReady ? 0 : THOUSAND_ROLLS - progressRolls;
    return {
      title: '千抽幸運加成',
      status: chargeReady ? '已充能' : '累積中',
      percent: chargeReady ? 100 : progressRolls / THOUSAND_ROLLS * 100,
      ready: chargeReady,
      current: chargeReady ? THOUSAND_ROLLS : progressRolls,
      target: THOUSAND_ROLLS,
      remaining: remainingRolls,
      detail: chargeReady
        ? '下一抽生效：幸運 +' + requiredBonus + '%'
        : '已累積 ' + progressRolls.toLocaleString('en-US') + ' / 1,000 抽，還差 ' + remainingRolls.toLocaleString('en-US') + ' 抽'
    };
  }

  if (petId === 's4' || petId === 's5') {
    const daily = state.petSkillDaily || {};
    const today = taipeiDateKey(new Date(now));
    const amount = daily.date === today ? clamp(daily[petId], 0, DAILY_CAP) : 0;
    const percent = amount / DAILY_CAP * 100;
    return {
      title: '每日金幣上限',
      status: amount >= DAILY_CAP ? '今日已達上限' : '今日累積',
      percent,
      ready: amount >= DAILY_CAP,
      current: amount,
      target: DAILY_CAP,
      detail: '今日已獲得 ' + amount.toLocaleString('en-US') + ' / 100,000,000$'
    };
  }

  if (petId === 's2') {
    const streak = clamp(state.petSkillLogin?.streak, 0, 30);
    return {
      title: '連續登入獎勵',
      status: streak >= 30 ? '已達最高階' : '累積中',
      percent: streak / 30 * 100,
      ready: streak >= 30,
      current: streak,
      target: 30,
      detail: '目前連續登入 ' + streak + ' / 30 天'
    };
  }

  return null;
}

const LION_KING_FALLBACK = new URL('../assets/pets/lion-king.svg', import.meta.url).href;
let lionKingFallbackListenerInstalled = false;
/** Increase mythic and secret pet-fusion odds while preserving a 100% total. */
export function applyFusionLuckToRates(rates, bonusPercent = 0) {
  const adjusted = Object.fromEntries(Object.entries(rates || {}).map(([key, value]) => [key, Math.max(0, Number(value) || 0)]));
  const targets = ['mythic', 'secret'];
  const donorKey = ['common', 'rare', 'legendary'].filter(key => Object.prototype.hasOwnProperty.call(adjusted, key)).sort((a, b) => adjusted[b] - adjusted[a])[0] || null;
  const targetTotal = targets.reduce((sum, key) => sum + (adjusted[key] || 0), 0);
  const requestedPercent = Math.max(0, Number(bonusPercent) || 0);
  const requestedDelta = targetTotal * requestedPercent / 100;
  const appliedDelta = Math.min(requestedDelta, donorKey ? adjusted[donorKey] : 0);
  const appliedPercent = targetTotal > 0 ? appliedDelta / targetTotal * 100 : 0;
  if (appliedDelta > 0) {
    for (const key of targets) adjusted[key] = (adjusted[key] || 0) * (1 + appliedPercent / 100);
    adjusted[donorKey] = Math.max(0, adjusted[donorKey] - appliedDelta);
  }
  return { rates: adjusted, appliedPercent, requestedPercent, donorKey, deductedPercent: appliedDelta };
}


export function sortOwnedPets(pets, { mode = 'rarity-desc', petById, petIncomePerSecond, rarityOrder }) {
  const owned = Array.isArray(pets) ? pets : [];
  return [...owned].sort((a, b) => {
    const da = petById(a.id) || { rarity: 'common', name: '未知寵物' };
    const db = petById(b.id) || { rarity: 'common', name: '未知寵物' };
    const ra = rarityOrder.indexOf(da.rarity);
    const rb = rarityOrder.indexOf(db.rarity);
    const nameOrder = da.name.localeCompare(db.name, 'zh-Hant');
    const weightOrder = (Number(a.kg) || 0) - (Number(b.kg) || 0);
    if (mode === 'income-asc') return petIncomePerSecond(a) - petIncomePerSecond(b) || ra - rb || nameOrder || weightOrder;
    if (mode === 'income-desc') return petIncomePerSecond(b) - petIncomePerSecond(a) || rb - ra || nameOrder || weightOrder;
    const direction = mode === 'rarity-asc' ? 1 : -1;
    return direction * (ra - rb) || nameOrder || weightOrder;
  });
}

/** Returns safe, individually styled tags for appearance and weather mutations. */
export function formatPetMutationTags(pet, PET_MUTATIONS = {}) {
  if (!pet || typeof pet !== 'object') return [];
  const tags = [];
  const seen = new Set();
  const add = (key, label, className) => {
    if (!label || seen.has(key)) return;
    seen.add(key);
    tags.push({ label, className });
  };
  const variantStyles = {
    golden: { label: '黃金', className: 'pet-mutation-golden' },
    diamond: { label: '鑽石', className: 'pet-mutation-diamond' },
    rainbow: { label: '彩虹', className: 'pet-mutation-rainbow' }
  };
  const variants = Array.isArray(pet.variants) ? pet.variants : (Array.isArray(pet.variant) ? pet.variant : [pet.variant]);
  for (const variant of variants) {
    const style = variantStyles[variant];
    if (style) add(`variant:${variant}`, style.label, style.className);
  }
  const mutations = Array.isArray(pet.mutations) ? pet.mutations : (Array.isArray(pet.mutation) ? pet.mutation : [pet.mutation]);
  for (const key of mutations) {
    const mutation = PET_MUTATIONS[key];
    const label = mutation?.name?.replace(/變異$/, '');
    if (label) add(`weather:${key}`, label, `pet-mutation-weather-${key}`);
  }
  return tags;
}

/** Plain-text compatibility helper for prompts and tests. */
export function formatPetMutationLabels(pet, PET_MUTATIONS = {}) {
  return formatPetMutationTags(pet, PET_MUTATIONS).map(tag => tag.label).join('、');
}

export function createPetSystem({
  getState,
  PETS,
  PET_RARITIES,
  PET_TIER_CONFIG,
  PET_TIER_RATES,
  PET_MUTATIONS,
  PET_IMAGE_ASSETS,
  D,
  petById,
  getDiceById,
  randomPet,
  petIncomePerSecond,
  rollPetVariant,
  renderPetIncome,
  format,
  escapeHTML,
  save,
  render,
  toast,
  getCurrentUser,
  openAuth,
  recordPetFusion,
  showPetAutoSellNotice,
  performPetAutoSell = null,
  documentRef,
  confirmAction,
  getFusionLuckBoost = () => null,
  performPetFusion = null,
  localStorageRef = globalThis.localStorage
}) {
  let petSortMode = 'rarity-desc';
  let petLockMode = false;
  let petFusionBusy = false;
  let eventEggBusy = false;
  let pendingPetFusionRequest = null;
  let petSkillProgressTimer = null;

  if (!lionKingFallbackListenerInstalled && documentRef?.addEventListener) {
    documentRef.addEventListener('error', event => {
      const image = event.target;
      if (image?.dataset?.petFallback !== 'lion-king' || image.dataset.fallbackApplied === 'true') return;
      image.dataset.fallbackApplied = 'true';
      image.src = LION_KING_FALLBACK;
    }, true);
    lionKingFallbackListenerInstalled = true;
  }

  function petRarity(id) {
    return PET_RARITIES.find(rarity => rarity.id === id) || PET_RARITIES[0];
  }

  function equippedPetHas(id) {
    const S = getState();
    const equipped = new Set(Array.isArray(S.equippedPetUids) ? S.equippedPetUids : []);
    return (S.pets || []).some(pet => pet.id === id && equipped.has(pet.uid));
  }

  function applyPetSkillDailyReset() {
    const S = getState();
    const today = taipeiDateKey();
    S.petSkillDaily = S.petSkillDaily || { date: today, s4: 0, s5: 0 };
    if (S.petSkillDaily.date !== today) S.petSkillDaily = { date: today, s4: 0, s5: 0 };
  }

  function petBonusTotals() {
    const S = getState();
    const rarityBonus = {
      common: { luck: 1, speed: 0 },
      rare: { luck: 1, speed: 1 },
      legendary: { luck: 2, speed: 1 },
      mythic: { luck: 3, speed: 3 },
      secret: { luck: 7, speed: 7 },
      eternal: { luck: 35, speed: 35 }
    };
    const mutationMultiplier = { rain: 1.2, snow: 1.3, thunder: 1.4, crystal: 1.7, hell: 2 };
    let luck = 0;
    let speed = 0;
    const owned = Array.isArray(S.pets) ? S.pets : [];
    const equipped = new Set(Array.isArray(S.equippedPetUids) ? S.equippedPetUids : []);
    for (const item of owned) {
      if (!equipped.has(item.uid)) continue;
      const pet = petById(item.id);
      const bonus = rarityBonus[pet?.rarity];
      if (bonus) {
        const multiplier = pet?.rarity === 'eternal' ? 1 : (mutationMultiplier[item.mutation] || 1) * petWeightSkillMultiplier(item.kg);
        luck += bonus.luck * multiplier;
        speed += bonus.speed * multiplier;
      }
    }
    return { luck, speed };
  }

  function applyPetRollSkills(dice) {
    const S = getState();
    const petLuckWasUsed = (Number(S.petSkillLuckCharges) || 0) > 0;
    if (petLuckWasUsed) {
      S.petSkillLuckCharges = Math.max(0, (Number(S.petSkillLuckCharges) || 0) - 1);
      if (!S.petSkillLuckCharges) S.petSkillLuckBonus = 0;
    }
    applyPetSkillDailyReset();
    const rollRewards = resolveSecretRollRewards({
      den: dice.den,
      daily: S.petSkillDaily,
      hasS4: equippedPetHas('s4'),
      hasS5: equippedPetHas('s5')
    });
    S.petSkillDaily = rollRewards.daily;
    const petSkillReward = rollRewards.reward;
    if (Number(S.rolls) % 1000 === 0) {
      if (equippedPetHas('s6')) { S.petSkillLuckCharges = 1; S.petSkillLuckBonus = 500; }
      else if (equippedPetHas('m1')) { S.petSkillLuckCharges = 1; S.petSkillLuckBonus = 100; }
    }
    updatePetSkillDialogProgress();
    return petSkillReward;
  }

  async function applyPetLoginSkill() {
    const userId = getCurrentUser()?.id;
    if (!userId) return 0;
    const locks = globalThis.navigator?.locks;
    if (!locks?.request) {
      toast('此瀏覽器不支援多分頁登入獎勵防重複，混沌祝福暫停發放');
      return 0;
    }
    return locks.request('diceRealmSecretPetS2Login:' + userId, { ifAvailable: true }, async lock => {
      if (!lock || !equippedPetHas('s2')) return 0;
      const S = getState();
      const today = taipeiDateKey();
      const markerKey = 'diceRealmSecretPetS2LoginDate:' + userId;
      try {
        if (localStorageRef?.getItem(markerKey) === today) return 0;
      } catch {}
      const result = resolveSecretLoginReward(S.petSkillLogin || {}, today);
      if (!result.claimed) return 0;
      S.petSkillLogin = result.state;
      S.coins = (Number(S.coins) || 0) + result.reward;
      S.quest = S.quest || {};
      S.quest.coinsEarned = (Number(S.quest.coinsEarned) || 0) + result.reward;
      try { localStorageRef?.setItem(markerKey, today); } catch {}
      save();
      toast('混沌祝福：連續登入第 ' + result.state.streak + ' 天，獲得 ' + format(result.reward) + '$');
      return result.reward;
    });
  }

  async function useSecretDailySkill(uid) {
    const userId = getCurrentUser()?.id;
    if (!userId) { openAuth(); toast('請先登入帳號才能領取寵物技能獎勵'); return false; }
    const lockName = 'diceRealmSecretPetS1DailySkill:' + userId;
    const locks = globalThis.navigator?.locks;
    if (!locks?.request) { toast('此瀏覽器不支援技能防重複鎖定，請使用單一分頁操作'); return false; }
    return locks.request(lockName, { ifAvailable: true }, async lock => {
      if (!lock) { toast('星界之狼技能正在其他分頁處理'); return false; }
      const current = getState();
      const pet = (current.pets || []).find(item => item.uid === uid && item.id === 's1');
      if (!pet || !equippedPetHas('s1')) { toast('請先裝備星界之狼'); return false; }
      const now = Date.now();
      const last = Math.max(0, Number(current.petSkillSecretDailyLastClaimAt) || 0);
      const cooldown = 24 * 60 * 60 * 1000;
      if (now - last < cooldown) {
        toast('星界之狼技能冷卻中，約 ' + Math.ceil((cooldown - (now - last)) / 3600000) + ' 小時後可再次領取');
        return false;
      }
      current.potions = current.potions || {};
      current.potions.inventory = current.potions.inventory || {};
      current.potions.inventory.luck3 = Math.max(0, Number(current.potions.inventory.luck3) || 0) + 1;
      current.petSkillSecretDailyLastClaimAt = now;
      save();
      render();
      renderPetsPage();
      updatePetSkillDialogProgress();
      toast('星界之狼帶來祝福：獲得幸運藥水 III ×1');
      return true;
    });
  }

  async function useEternalDailySkill(uid) {
    const userId = getCurrentUser()?.id;
    if (!userId) { openAuth(); toast('請先登入帳號才能領取寵物技能獎勵'); return false; }
    const S = getState();
    const pet = (S.pets || []).find(item => item.uid === uid && item.id === 'eternal_starwish_deer');
    if (!pet || !equippedPetHas('eternal_starwish_deer')) { toast('請先裝備星願靈鹿'); return false; }
    const lockName = 'diceRealmEternalDailySkill:' + userId;
    const locks = globalThis.navigator?.locks;
    if (!locks?.request) { toast('此瀏覽器不支援技能防重複鎖定，請使用單一分頁操作'); return false; }
    return locks.request(lockName, { ifAvailable: true }, async lock => {
      if (!lock) { toast('星願靈鹿技能正在其他分頁處理'); return false; }
      const current = getState();
      const currentPet = (current.pets || []).find(item => item.uid === uid && item.id === 'eternal_starwish_deer');
      if (!currentPet || !equippedPetHas('eternal_starwish_deer')) return false;
      const now = Date.now();
      const last = Math.max(0, Number(current.petSkillEternalLastClaimAt) || 0);
      const cooldown = 24 * 60 * 60 * 1000;
      if (now - last < cooldown) {
        const hours = Math.ceil((cooldown - (now - last)) / 3600000);
        toast('星願靈鹿技能冷卻中，約 ' + hours + ' 小時後可再次領取');
        return false;
      }
      const rewardId = Math.random() < 0.4 ? 'angel1' : 'luck3';
      const rewardName = rewardId === 'angel1' ? '天堂藥水 I' : '幸運藥水 III';
      current.potions = current.potions || {};
      current.potions.inventory = current.potions.inventory || {};
      current.potions.inventory[rewardId] = Math.max(0, Number(current.potions.inventory[rewardId]) || 0) + 1;
      current.petSkillEternalLastClaimAt = now;
      save();
      render();
      renderPetsPage();
      updatePetSkillDialogProgress();
      toast('星願靈鹿帶來祝福：獲得 ' + rewardName);
      return true;
    });
  }

  async function usePetSkillS3(uid) {
    const S = getState();
    const pet = (S.pets || []).find(item => item.uid === uid && item.id === 's3');
    if (!pet || !equippedPetHas('s3')) return false;
    const now = Date.now();
    const userId = getCurrentUser()?.id || 'guest';
    const markerKey = 'diceRealmSecretPetS3:' + userId;
    const locks = globalThis.navigator?.locks;
    if (!locks?.request) {
      toast('此瀏覽器不支援多分頁技能防重複，永寂恩賜暫停使用');
      return false;
    }
    return locks.request(markerKey, { ifAvailable: true }, async lock => {
      if (!lock) {
        toast('永寂恩賜正在其他分頁處理');
        return false;
      }
      const current = getState();
      const currentPet = (current.pets || []).find(item => item.uid === uid && item.id === 's3');
      if (!currentPet || !equippedPetHas('s3')) return false;
      let localLastUse = 0;
      try { localLastUse = Number(localStorageRef?.getItem(markerKey)) || 0; } catch {}
      const result = resolveSecretSpeedSkill(current.petSkillSpeed || {}, now, localLastUse);
      if (!result.activated) {
        toast('永寂恩賜冷卻中，約 ' + Math.ceil((result.cooldownUntil - now) / 60000) + ' 分鐘後可再次使用');
        return false;
      }
      current.petSkillSpeed = result.state;
      try { localStorageRef?.setItem(markerKey, String(now)); } catch {}
      save();
      render();
      renderPetsPage();
      updatePetSkillDialogProgress();
      toast('永寂恩賜已啟動：速度 +100%，持續 10 分鐘');
      return true;
    });
  }

  function populateAdminPetSelects() {
    const options = PETS.filter(pet => !pet.unobtainable).map(pet => `<option value="${pet.id}">${pet.name}（${petRarity(pet.rarity).name}）</option>`).join('');
    for (const id of ['adminSinglePetId', 'adminAllPetId']) {
      const element = documentRef.getElementById(id);
      if (element && !element.options.length) element.innerHTML = options;
    }
  }

  function petArt(pet, small = false) {
    if (!pet) return '◈';
    const rarity = petRarity(pet.rarity);
    const isLionKing = pet.id === 'lion_king_mythic';
    const special = isLionKing ? '0 0 18px #f7c45b99'
      : pet.rarity === 'secret' ? '0 0 20px #ffffff88'
        : pet.rarity === 'mythic' ? '0 0 16px #ff334f88'
          : pet.rarity === 'legendary' ? '0 0 13px #ffc53377'
            : '0 0 9px ' + rarity.a + '66';
    const imageFit = isLionKing ? 'cover' : 'contain';
    const imagePosition = isLionKing ? '50% 40%' : 'center';
    const fallbackAttribute = isLionKing ? ' data-pet-fallback="lion-king"' : '';
    const src = pet.id === 'eternal_dawn_guardian' ? './assets/pets/eternal-dawn-guardian.svg'
      : pet.id === 'eternal_starwish_deer' ? './assets/pets/eternal-starwish-deer.svg'
        : PET_IMAGE_ASSETS[pet.id];
    if (!src) return `<span role="img" aria-label="${pet.name}" title="${pet.name}" style="display:flex;align-items:center;justify-content:center;width:100%;height:100%;min-height:${small ? '72px' : '100px'};font-size:${small ? '42px' : '64px'};filter:drop-shadow(${special})">${pet.icon || '◈'}</span>`;
    return `<span role="img" aria-label="${pet.name}" title="${pet.name}" style="display:flex;align-items:center;justify-content:center;width:100%;height:100%;min-height:${small ? '72px' : '100px'};overflow:hidden;filter:drop-shadow(${special});user-select:none"><img src="${src}" alt="${pet.name}" loading="lazy"${fallbackAttribute} style="display:block;width:100%;height:${small ? '82px' : '120px'};object-fit:${imageFit};object-position:${imagePosition};border-radius:8px;background:transparent"></span>`;
  }

  function petTierFromDen(den) {
    const value = Number(den) || 0;
    for (const tier of Object.keys(PET_TIER_CONFIG).map(Number).sort((a, b) => a - b)) {
      const range = PET_TIER_CONFIG[tier];
      if (value >= Number(range.min_den) && (range.max_den == null || value <= Number(range.max_den))) return tier;
    }
    return 0;
  }

  function fusionAdjustedTierRates(tier) {
    const baseRates = PET_TIER_RATES[tier] || PET_TIER_RATES[1];
    const boost = getFusionLuckBoost();
    const active = boost && Number(new Date(boost.ends_at).getTime()) > Date.now() && Number(boost.percent) > 0;
    return applyFusionLuckToRates(baseRates, active ? boost.percent : 0);
  }

  function weightedPetRarity(tier) {
    const rates = fusionAdjustedTierRates(tier).rates;
    const roll = Math.random() * 100;
    let cumulative = 0;
    for (const rarity of PET_RARITIES) {
      cumulative += rates[rarity.id] || 0;
      if (roll < cumulative) return rarity.id;
    }
    return 'common';
  }

  function ensurePetData(pets) {
    if (!Array.isArray(pets)) return;
    for (const pet of pets) {
      if (!pet || typeof pet !== 'object') continue;
      if (!Number.isFinite(Number(pet.kg)) || Number(pet.kg) <= 0) pet.kg = rollPetWeightKg();
      if (!Object.prototype.hasOwnProperty.call(pet, 'mutation')) pet.mutation = null;
    }
  }

  function petMutationForDice(da, db) {
    const wa = da?.weather && PET_MUTATIONS[da.weather] ? da.weather : null;
    const wb = db?.weather && PET_MUTATIONS[db.weather] ? db.weather : null;
    if (wa && wb && wa === wb) return Math.random() < 0.8 ? wa : null;
    if (wa && wb && wa !== wb) {
      const roll = Math.random();
      if (roll < 0.4) return wa;
      if (roll < 0.8) return wb;
      return null;
    }
    const weather = wa || wb;
    return weather && Math.random() < 0.4 ? weather : null;
  }

  function petMutationLabel(pet) {
    return formatPetMutationLabels(pet, PET_MUTATIONS);
  }

  function rollPetWeightKg() {
    // 重量越高越稀有；1 AU 約為 149,597,870,700 kg，僅作極端彩蛋重量。
    const roll = Math.random() * 100;
    let lo;
    let hi;
    if (roll < 70) { lo = 1; hi = 50; }
    else if (roll < 90) { lo = 51; hi = 99; }
    else if (roll < 98) { lo = 100; hi = 200; }
    else if (roll < 99.5) { lo = 201; hi = 500; }
    else if (roll < 99.75) { lo = 501; hi = 1000; }
    else if (roll < 99.87) { lo = 1001; hi = 2000; }
    else if (roll < 99.93) { lo = 2001; hi = 5000; }
    else if (roll < 99.955) { lo = 5001; hi = 10000; }
    else if (roll < 99.975) { lo = 10001; hi = 40000; }
    else if (roll < 99.985) { lo = 40001; hi = 100000; }
    else if (roll < 99.990) { lo = 100001; hi = 500000; }
    else if (roll < 99.993) { lo = 500001; hi = 3000000; }
    else if (roll < 99.995) { lo = 3000001; hi = 8000000; }
    else if (roll < 99.996) { lo = 8000001; hi = 10000000; }
    else if (roll < 99.999) { lo = 10000001; hi = 1000000000; }
    else if (roll < 99.9999) { lo = 1000000001; hi = 149597870699; }
    else if (roll < 99.999999) return 149597870700;
    else { lo = 1; hi = 50; }
    return Math.floor(lo + Math.random() * (hi - lo + 1));
  }

  function addPet(rarity, tier) {
    const S = getState();
    S.pets = Array.isArray(S.pets) ? S.pets : [];
    if (S.pets.length >= 20) return null;
    S.petDiscovered = S.petDiscovered || {};
    const definition = randomPet(rarity);
    const pet = {
      uid: 'pet-' + Date.now().toString(36) + '-' + Math.random().toString(36).slice(2, 8),
      id: definition.id,
      sourceTier: tier,
      createdAt: new Date().toISOString(),
      kg: rollPetWeightKg()
    };
    S.pets.push(pet);
    S.petDiscovered[definition.id] = true;
    return pet;
  }

  function applyPetAutoSell(pet) {
    const S = getState();
    const rarity = petRarity(petById(pet.id)?.rarity).id;
    const selected = S.petAutoSellRarities || {};
    if (!selected[rarity] || rarity === 'secret' || rarity === 'eternal') return false;
    const values = { common: 100, rare: 1000, legendary: 10000, mythic: 50000 };
    S.pets = (S.pets || []).filter(item => item.uid !== pet.uid);
    S.equippedPetUids = (S.equippedPetUids || []).filter(uid => uid !== pet.uid);
    S.coins = (Number(S.coins) || 0) + (values[rarity] || 0);
    showPetAutoSellNotice(petRarity(rarity).name, petById(pet.id)?.name || '寵物');
    return true;
  }

  function ownedPetName(item) {
    const pet = petById(item?.id);
    return pet ? pet.name : '未知寵物';
  }

  function updatePetSkillDialogProgress() {
    const dialog = documentRef.getElementById('petSkillDialog');
    if (!dialog) return;
    const progressBox = dialog.querySelector('[data-pet-skill-progress]');
    if (!progressBox) return;
    const uid = dialog.dataset.petUid;
    const ownedPet = (Array.isArray(getState().pets) ? getState().pets : []).find(item => String(item.uid) === String(uid));
    if (!ownedPet) { progressBox.hidden = true; return; }
    let localLastUse = 0;
    if (ownedPet.id === 's3') {
      const userId = getCurrentUser()?.id || 'guest';
      try { localLastUse = Number(localStorageRef?.getItem('diceRealmSecretPetS3:' + userId)) || 0; } catch {}
    }
    const progress = getPetSkillProgress(ownedPet.id, getState(), Date.now(), localLastUse);
    if (!progress) { progressBox.hidden = true; return; }
    const equipped = (getState().equippedPetUids || []).includes(ownedPet.uid);
    let status = progress.status;
    let detail = progress.detail;
    if (!equipped && (ownedPet.id === 's1' || ownedPet.id === 'eternal_starwish_deer' || ownedPet.id === 's3')) {
      status = progress.ready ? '已就緒' : '冷卻中';
      detail += '；裝備後即可領取或啟動';
    } else if (!equipped && (ownedPet.id === 's6' || ownedPet.id === 'm1')) {
      detail += '；需在千抽節點裝備才能獲得加成';
    } else if (!equipped && (ownedPet.id === 's4' || ownedPet.id === 's5')) {
      detail += '；裝備後才會累積技能收益';
    }
    progressBox.hidden = false;
    progressBox.querySelector('[data-pet-skill-progress-title]').textContent = progress.title;
    progressBox.querySelector('[data-pet-skill-progress-status]').textContent = status;
    progressBox.querySelector('[data-pet-skill-progress-detail]').textContent = detail;
    const percent = Math.max(0, Math.min(100, Number(progress.percent) || 0));
    const track = progressBox.querySelector('[data-pet-skill-progress-track]');
    track.setAttribute('aria-valuenow', String(Math.round(percent)));
    track.setAttribute('aria-valuetext', detail);
    progressBox.querySelector('[data-pet-skill-progress-fill]').style.width = percent + '%';
  }

  function startPetSkillProgressTicker() {
    if (petSkillProgressTimer !== null || typeof globalThis.setInterval !== 'function') return;
    petSkillProgressTimer = globalThis.setInterval(() => {
      const dialog = documentRef.getElementById('petSkillDialog');
      if (dialog?.open || dialog?.hasAttribute?.('open')) updatePetSkillDialogProgress();
    }, 60_000);
    petSkillProgressTimer?.unref?.();
  }

  function showPetSkillDetails(uid) {
    const S = getState();
    const ownedPet = (Array.isArray(S.pets) ? S.pets : []).find(item => String(item.uid) === String(uid));
    if (!ownedPet) return;
    const definition = petById(ownedPet.id);
    const description = String(definition?.skill || '').trim();
    if (!description) return;

    let dialog = documentRef.getElementById('petSkillDialog');
    if (!dialog) {
      dialog = documentRef.createElement('dialog');
      dialog.id = 'petSkillDialog';
      dialog.className = 'pet-skill-dialog';
      dialog.setAttribute('aria-labelledby', 'petSkillDialogTitle');
      dialog.setAttribute('aria-describedby', 'petSkillDialogDescription');
      dialog.innerHTML = '<div class="pet-skill-dialog-panel"><div class="pet-skill-dialog-head"><div><span class="pet-skill-dialog-kicker">PET SKILL</span><h3 id="petSkillDialogTitle" data-pet-skill-title></h3><p data-pet-skill-pet></p></div><button type="button" class="quiet pet-skill-dialog-close" data-pet-skill-close>關閉</button></div><p class="pet-skill-dialog-description" id="petSkillDialogDescription" data-pet-skill-description></p><section class="pet-skill-progress" data-pet-skill-progress hidden><div class="pet-skill-progress-head"><b data-pet-skill-progress-title></b><strong data-pet-skill-progress-status></strong></div><div class="pet-skill-progress-track" data-pet-skill-progress-track role="progressbar" aria-label="技能進度" aria-valuemin="0" aria-valuemax="100" aria-valuenow="0"><span data-pet-skill-progress-fill></span></div><p data-pet-skill-progress-detail></p></section></div>';
      documentRef.body.appendChild(dialog);
      dialog.addEventListener('click', event => {
        if (event.target === dialog || event.target.closest('[data-pet-skill-close]')) {
          if (typeof dialog.close === 'function' && dialog.open) dialog.close();
          else dialog.removeAttribute('open');
        }
      });
    }

    dialog.querySelector('[data-pet-skill-title]').textContent = definition.skillName || '寵物技能';
    dialog.querySelector('[data-pet-skill-pet]').textContent = definition.name || '未知寵物';
    dialog.querySelector('[data-pet-skill-description]').textContent = description;
    dialog.dataset.petUid = String(uid);
    updatePetSkillDialogProgress();
    if (!dialog.open) {
      if (typeof dialog.showModal === 'function') dialog.showModal();
      else dialog.setAttribute('open', '');
    }
  }
  function renderPetsPage() {
    const S = getState();
    const pets = Array.isArray(S.pets) ? S.pets : [];
    const eventEggs = Math.max(0, Math.floor(Number(S.eventEggs) || 0)) + Math.max(0, Math.floor(Number(S.purchasedEventEggs) || 0));
    const giftBalance = documentRef.getElementById('giftCoinBalance');
    if (giftBalance) giftBalance.textContent = String(Math.max(0, Number(S.giftCoins) || 0));
    const buyButton = documentRef.getElementById('buyEventEggBtn');
    if (buyButton) buyButton.disabled = !getCurrentUser() || (Number(S.giftCoins) || 0) < 10 || pets.length + eventEggs >= 20;
    const grid = documentRef.getElementById('petInventoryGrid');
    const count = documentRef.getElementById('petInventoryCount');
    const owned = documentRef.getElementById('petOwnedCount');
    if (count) count.textContent = pets.length + ' 隻';
    if (owned) owned.textContent = '持有 ' + pets.length + ' 隻寵物';
    const sortSelect = documentRef.getElementById('petSortMode');
    if (sortSelect && sortSelect.value !== petSortMode) sortSelect.value = petSortMode;
    if (grid) {
      if (!pets.length && !eventEggs) {
        grid.innerHTML = '<div class="empty">尚未擁有寵物，先使用兩顆骰子合成。</div>';
      } else {
        const rarityOrder = PET_RARITIES.map(rarity => rarity.id);
        const sorted = sortOwnedPets(pets, {
          mode: petSortMode, petById, petIncomePerSecond, rarityOrder
        });
        grid.innerHTML = sorted.map(pet => {
          const definition = petById(pet.id) || { id: pet.id, name: '未知寵物', icon: '❔', rarity: 'common' };
          const rarity = petRarity(definition.rarity);
          const equipped = (S.equippedPetUids || []).includes(pet.uid);
          const locked = pet.locked === true;
          const income = petIncomePerSecond(pet);
          const hasSkill = typeof definition.skill === 'string' && definition.skill.trim().length > 0;
          const petArtControl = hasSkill
            ? `<button type="button" class="pet-art pet-skill-trigger" data-pet-skill-open="${escapeHTML(pet.uid)}" aria-label="查看${escapeHTML(definition.name)}技能" aria-haspopup="dialog">${petArt(definition, true)}<span class="pet-skill-hint" aria-hidden="true">技能</span></button>`
            : `<div class="pet-art">${petArt(definition, true)}</div>`;
          const mutationTags = formatPetMutationTags(pet, PET_MUTATIONS);
          const skillState = S.petSkillSpeed || {};
          const skillActive = Number(skillState.expiresAt) > Date.now();
          const skillCooling = Number(skillState.cooldownUntil) > Date.now();
          const eternalLast = Number(S.petSkillEternalLastClaimAt) || 0;
          const eternalReady = Date.now() - eternalLast >= 24 * 60 * 60 * 1000;
          const eternalRemain = Math.max(0, 24 * 60 * 60 * 1000 - (Date.now() - eternalLast));
          const eternalWait = Math.ceil(eternalRemain / 3600000);
          const secretDailyLast = Number(S.petSkillSecretDailyLastClaimAt) || 0;
          const secretDailyReady = Date.now() - secretDailyLast >= 24 * 60 * 60 * 1000;
          const secretDailyRemain = Math.max(0, 24 * 60 * 60 * 1000 - (Date.now() - secretDailyLast));
          const secretDailyWait = Math.ceil(secretDailyRemain / 3600000);
          const skillButton = definition.id === 's3'
            ? `<button type="button" class="${equipped && !skillActive && !skillCooling ? 'primary' : 'quiet'}" data-pet-skill-use="${escapeHTML(pet.uid)}" ${!equipped || skillActive || skillCooling ? 'disabled' : ''}>${!equipped ? '裝備後可使用' : skillActive ? '技能生效中' : skillCooling ? '技能冷卻中' : '啟動速度 +100% 技能'}</button>`
            : definition.id === 's1'
              ? `<button type="button" class="${equipped && secretDailyReady ? 'primary' : 'quiet'}" data-pet-secret-daily-claim="${escapeHTML(pet.uid)}" ${!equipped || !secretDailyReady ? 'disabled' : ''}>${!equipped ? '裝備後可領取' : secretDailyReady ? '領取每日幸運藥水 III' : '技能冷卻中（約 ' + secretDailyWait + ' 小時）'}</button>`
              : definition.id === 'eternal_starwish_deer'
              ? `<button type="button" class="${equipped && eternalReady ? 'primary' : 'quiet'}" data-pet-daily-claim="${escapeHTML(pet.uid)}" ${!equipped || !eternalReady ? 'disabled' : ''}>${!equipped ? '裝備後可領取' : eternalReady ? '領取每日隨機藥水' : '技能冷卻中（約 ' + eternalWait + ' 小時）'}</button>`
              : '';
          const mutationColors = {
            'pet-mutation-golden': '#ffe69a',
            'pet-mutation-diamond': '#b9e8ff',
            'pet-mutation-rainbow': 'rainbow',
            'pet-mutation-weather-thunder': '#fff12d',
            'pet-mutation-weather-crystal': '#ff9bd5',
            'pet-mutation-weather-hell': '#ff5364',
            'pet-mutation-weather-snow': '#fff4e8',
            'pet-mutation-weather-rain': '#72baff'
          };
          return `<div class="pet-card ${locked ? 'pet-is-locked' : ''}">${locked ? `<button type="button" class="pet-lock-star is-locked" data-pet-lock-toggle="${escapeHTML(pet.uid)}" aria-label="解除寵物鎖定" aria-pressed="true">★</button>` : ''}${petArtControl}<div class="pet-name ${rarity.cls}">${escapeHTML(definition.name)}</div><div class="pet-meta">${rarity.name} · ${Math.round(Number(pet.kg) || 0)} kg · ${format(income)}$/秒</div>${mutationTags.length ? `<div class="pet-mutations">${mutationTags.map(tag => {
            const color = mutationColors[tag.className] || '#ffffff';
            const rainbowStyle = color === 'rainbow' ? 'color:transparent!important;background:linear-gradient(90deg,#ff6b6b,#ffd166,#7ee787,#70c7ff,#c69bff,#ff8bd1);background-clip:text;-webkit-background-clip:text;' : `color:${color}!important;`;
            return `<span class="pet-mutation-tag ${tag.className}" style="${rainbowStyle}border-color:${color === 'rainbow' ? '#c69bff' : color}!important;text-shadow:0 0 7px ${color === 'rainbow' ? '#c69bff88' : color + '88'}">${escapeHTML(tag.label)}</span>`;
          }).join('')}</div>` : ''}<div class="pet-card-actions"><button type="button" class="${equipped ? 'quiet' : 'primary'}" data-pet-equip="${escapeHTML(pet.uid)}">${equipped ? '卸下' : '裝備'}</button>${skillButton}</div></div>`;
        }).join('');
        const eggCards = Array.from({ length: eventEggs }, (_, index) =>
          `<button type="button" class="pet-card event-egg-slot" data-event-egg-open aria-label="孵化第 ${index + 1} 顆節日蛋"><div class="pet-art"><span class="event-egg-slot-art" aria-hidden="true">🎄🥚</span></div><div class="pet-name">節日蛋</div><div class="pet-meta">點擊孵化</div></button>`
        ).join('');
        grid.insertAdjacentHTML('beforeend', eggCards);
      }
    }
    renderPetIncome();
    refreshPetDiceSelects();
    updatePetDicePreview();
  }

  function renderPetCodex() {
    const S = getState();
    const owned = new Set([
      ...Object.keys(S.petDiscovered || {}),
      ...(Array.isArray(S.pets) ? S.pets.map(pet => pet?.id).filter(Boolean) : [])
    ]);
    const all = getPetCodexEntries([...PETS, ...EVENT_PETS], [...owned]);
    const count = all.filter(pet => pet.discovered).length;
    const percentage = all.length ? Math.round(count / all.length * 100) : 0;
    documentRef.getElementById('codexPct').textContent = percentage + '% · 已發現 ' + count + '/' + all.length;
    documentRef.getElementById('codexBar').style.width = percentage + '%';
    documentRef.querySelectorAll('[data-codex-category]').forEach(button => button.classList.toggle('active', button.dataset.codexCategory === 'pets'));
    documentRef.querySelector('#page-codex .hero .eyebrow').textContent = 'PET ARCHIVE DATABASE';
    documentRef.querySelector('#page-codex .hero h1').textContent = '記錄每一個生命。';
    documentRef.querySelector('#page-codex .hero .muted').textContent = '已退場寵物已從圖鑑永久下架。';
    const grid = documentRef.getElementById('codexGrid');
    grid.className = 'pet-catalog-grid';
    grid.innerHTML = all.map(pet => {
      const discovered = pet.discovered;
      const rarity = petRarity(pet.rarity);
      return `<div class="pet-card ${discovered ? '' : 'undiscovered'}" style="--rarity-color:${rarity.a}"><div class="pet-art">${discovered ? petArt(pet, true) : '<span style="font-size:42px;color:#50566e">?</span>'}</div><div class="pet-name ${rarity.cls}">${discovered ? pet.name : '???'}</div><div class="pet-meta ${rarity.cls}">${discovered ? rarity.name : '尚未發現'}</div>${discovered && pet.skill ? `<div class="pet-skill-description">${escapeHTML(pet.skill)}</div>` : ''}</div>`;
    }).join('');
  }

  function renderPetChance(tier) {
    const rows = documentRef.getElementById('petChanceRows');
    const bar = documentRef.getElementById('petChanceBar');
    if (bar) bar.innerHTML = '';
    if (!tier) {
      rows.innerHTML = '<div class="empty">放入兩顆骰子後顯示機率。</div>';
      return;
    }
    const { rates, appliedPercent, requestedPercent, donorKey } = fusionAdjustedTierRates(tier);
    const note = requestedPercent > 0 ? `<div class="mini" style="margin:4px 0 8px;color:#d7a2ff">融合運氣 +${Number(appliedPercent.toFixed(2))}%｜神話、秘密提高，${donorKey || '其他品質'}扣除機率</div>` : '';
    rows.innerHTML = note + PET_RARITIES.map(rarity => {
      const value = rates[rarity.id] || 0;
      return `<div class="pet-prob-row" style="display:grid;grid-template-columns:64px minmax(0,1fr) 48px;align-items:center;gap:10px;padding:8px 2px;border-bottom:1px solid #ffffff12"><b class="${rarity.cls}" style="background:linear-gradient(90deg,${rarity.a},${rarity.b});-webkit-background-clip:text;background-clip:text;color:transparent;text-shadow:0 0 10px ${rarity.a}33">${rarity.name}</b><div class="pet-prob-track" aria-label="${rarity.name} ${value}%" style="background:linear-gradient(90deg,#171c30,#252b43)"><span style="width:${Math.max(0, Math.min(100, value))}%;--prob-a:${rarity.a};--prob-b:${rarity.b};background:linear-gradient(90deg,${rarity.a},${rarity.b});box-shadow:0 0 8px ${rarity.a}66"></span></div><strong style="text-align:right">${value}%</strong></div>`;
    }).join('');
  }

  function dicePairAllowed(da, db) {
    if (!da || !db) return false;
    const x = Number(da.den) || 0;
    const y = Number(db.den) || 0;
    if (x <= 0 || y <= 0) return false;
    return Math.max(x, y) / Math.min(x, y) <= 1000;
  }

  function dicePairTier(da, db) {
    if (!dicePairAllowed(da, db)) return 0;
    return petTierFromDen((Number(da.den) || 0) + (Number(db.den) || 0));
  }

  function refreshPetDiceSelects() {
    const S = getState();
    const a = documentRef.getElementById('petDiceSlotA');
    const b = documentRef.getElementById('petDiceSlotB');
    if (!a || !b) return;
    const all = D.filter(die => unlockedDiceCount(S, die.id) >= 1).sort((x, y) => x.den - y.den);
    const oldA = a.value;
    const oldB = b.value;
    const optionsFor = otherId => all.filter(die => {
      if (!otherId) return true;
      if (die.id === otherId) return unlockedDiceCount(S, die.id) >= 2;
      return unlockedDiceCount(S, die.id) >= 1 && dicePairAllowed(die, getDiceById(otherId));
    });
    const make = (items, placeholder) => '<option value="">' + placeholder + '</option>' + items.map(die => `<option value="${die.id}">${die.name}（1/${die.den.toLocaleString('en-US')}）×${unlockedDiceCount(S, die.id)} 可用</option>`).join('');
    const listA = optionsFor(oldB);
    const listB = optionsFor(oldA);
    a.innerHTML = make(listA, '選擇骰子');
    b.innerHTML = make(listB, '選擇骰子');
    if (listA.some(die => die.id === oldA)) a.value = oldA;
    if (listB.some(die => die.id === oldB)) b.value = oldB;
  }

  function updatePetDicePreview() {
    const S = getState();
    const a = documentRef.getElementById('petDiceSlotA');
    const b = documentRef.getElementById('petDiceSlotB');
    const idA = a?.value;
    const idB = b?.value;
    const da = getDiceById(idA);
    const db = getDiceById(idB);
    const same = !!(da && db && idA === idB);
    const countA = unlockedDiceCount(S, idA);
    const countB = unlockedDiceCount(S, idB);
    const button = documentRef.getElementById('petDiceCraftBtn');
    for (const [die, artId, infoId] of [[da, 'petDiceArtA', 'petDiceInfoA'], [db, 'petDiceArtB', 'petDiceInfoB']]) {
      documentRef.getElementById(artId).textContent = die ? (die.icon || '🎲') : '🎲';
      documentRef.getElementById(infoId).textContent = die ? `${die.name} · 1/${Number(die.den).toLocaleString('en-US')} · 持有 ${Number(S.bag[die.id]) || 0} 顆` : '尚未選擇';
    }
    const ratioOK = dicePairAllowed(da, db);
    const enough = same ? countA >= 2 : (countA >= 1 && countB >= 1);
    const petFull = (Array.isArray(S.pets) ? S.pets.length : 0) >= 20;
    const valid = !!(da && db && ratioOK && enough && !petFull);
    // Keep invalid selections clickable so craftPetFromDice can explain the exact reason.
    // Disable only while a server transaction is in flight.
    button.disabled = petFusionBusy;
    button.setAttribute('aria-disabled', String(petFusionBusy));
    const tier = valid ? dicePairTier(da, db) : 0;
    renderPetChance(tier);
    const info = documentRef.getElementById('petDiceCraftInfo');
    const wa = da?.weather && PET_MUTATIONS[da.weather] ? da.weather : null;
    const wb = db?.weather && PET_MUTATIONS[db.weather] ? db.weather : null;
    const weatherInfo = !wa && !wb ? '天氣變異：0%'
      : (wa && wb && wa === wb ? `${PET_MUTATIONS[wa].name}：80%`
        : wa && wb && wa !== wb ? `${PET_MUTATIONS[wa].name}：40%、${PET_MUTATIONS[wb].name}：40%`
          : `${PET_MUTATIONS[wa || wb].name}：40%`);
    info.textContent = petFull ? '寵物背包已滿（20/20），請先出售寵物才能繼續合成。'
      : (da && db && !ratioOK ? '兩顆骰子的機率分母比例不可超過 1,000 倍。'
        : (valid ? `已放入「${da.name}」＋「${db.name}」。合成區間依兩顆骰子的分母相加計算（${(Number(da.den) + Number(db.den)).toLocaleString('en-US')}）。${same ? '合成會消耗同種骰子 2 顆。' : '合成會各消耗 1 顆骰子。'}｜${weatherInfo}；黃金、鑽石、彩虹等外觀變異仍會另外獨立判定。`
          : (da && db && ratioOK && !enough ? '未鎖定骰子數量不足，請先解除星號。' : '請選擇兩顆骰子，且確認持有數量足夠。')));
  }

  function onPetDiceSelectionChange(changed) {
    const a = documentRef.getElementById('petDiceSlotA');
    const b = documentRef.getElementById('petDiceSlotB');
    if (changed === 'a' && a.value && b.value && !dicePairAllowed(getDiceById(a.value), getDiceById(b.value))) b.value = '';
    if (changed === 'b' && a.value && b.value && !dicePairAllowed(getDiceById(a.value), getDiceById(b.value))) a.value = '';
    refreshPetDiceSelects();
    updatePetDicePreview();
  }

  async function craftPetFromDice() {
    const S = getState();
    if (petFusionBusy) return;
    const retryingPendingFusion = !!pendingPetFusionRequest;
    if (!getCurrentUser()) {
      openAuth();
      toast('請先登入帳號才能合成寵物');
      return;
    }
    if (!retryingPendingFusion && (S.pets || []).length >= 20) {
      toast('寵物背包已滿（20/20），請先出售寵物');
      return;
    }
    let idA = documentRef.getElementById('petDiceSlotA').value;
    let idB = documentRef.getElementById('petDiceSlotB').value;
    if (retryingPendingFusion) {
      idA = pendingPetFusionRequest.diceIdA;
      idB = pendingPetFusionRequest.diceIdB;
    }
    const da = getDiceById(idA);
    const db = getDiceById(idB);
    const same = idA === idB;
    const countA = unlockedDiceCount(S, idA);
    const countB = unlockedDiceCount(S, idB);
    if (!da || !db || !dicePairAllowed(da, db) || (!retryingPendingFusion && (same ? countA < 2 : (countA < 1 || countB < 1)))) {
      toast('骰子種類、未鎖定持有數量或 1,000 倍比例限制不符合');
      return;
    }
    const tier = dicePairTier(da, db);
    const { rates, appliedPercent, requestedPercent, donorKey } = fusionAdjustedTierRates(tier);
    const preview = PET_RARITIES.map(rarity => `${rarity.name} ${Number((rates[rarity.id] || 0).toFixed(4))}%`).join('、');
    const wa = da.weather && PET_MUTATIONS[da.weather] ? da.weather : null;
    const wb = db.weather && PET_MUTATIONS[db.weather] ? db.weather : null;
    const weatherInfo = !wa && !wb ? '天氣變異：0%'
      : (wa && wb && wa === wb ? `${PET_MUTATIONS[wa].name}：80%`
        : wa && wb && wa !== wb ? `${PET_MUTATIONS[wa].name}：40%、${PET_MUTATIONS[wb].name}：40%`
          : `${PET_MUTATIONS[wa || wb].name}：40%`);
    const denSum = Number(da.den) + Number(db.den);
    const fusionLuckInfo = requestedPercent > 0 ? `\n融合運氣：要求 +${requestedPercent}%、實際 +${Number(appliedPercent.toFixed(2))}%，由${donorKey || '其他品質'}扣除。` : '';
    if (!retryingPendingFusion && !confirmAction(`確定消耗「${da.name}」＋「${db.name}」合成寵物？\n兩顆骰子分母相加：${denSum.toLocaleString('en-US')}\n合成品質機率：${preview}${fusionLuckInfo}\n${weatherInfo}\n黃金、鑽石、彩虹等外觀變異另外獨立判定，可與天氣變異同時取得。\n此操作會消耗${same ? '同種骰子 2 顆' : '兩種骰子各 1 顆'}。`)) return;
    if (!retryingPendingFusion && (same ? unlockedDiceCount(S, idA) < 2 : (unlockedDiceCount(S, idA) < 1 || unlockedDiceCount(S, idB) < 1))) {
      toast('未鎖定骰子數量不足，請先解除星號');
      refreshPetDiceSelects();
      updatePetDicePreview();
      return;
    }
    if (typeof performPetFusion !== 'function') {
      toast('伺服器合成服務尚未設定，請稍後再試');
      return;
    }

    petFusionBusy = true;
    const craftButton = documentRef.getElementById('petDiceCraftBtn');
    const originalLabel = craftButton?.textContent || '合成寵物';
    if (craftButton) {
      craftButton.disabled = true;
      craftButton.textContent = '合成中…';
    }
    if (!pendingPetFusionRequest) {
      pendingPetFusionRequest = {
        requestId: globalThis.crypto?.randomUUID?.()
          || ('fusion-' + Date.now().toString(36) + '-' + Math.random().toString(36).slice(2)),
        diceIdA: idA,
        diceIdB: idB
      };
    }
    try {
      const result = await performPetFusion({
        diceIdA: idA,
        diceIdB: idB,
        requestId: pendingPetFusionRequest.requestId
      });
      if (!result?.success || !result.pet?.id) throw new Error('伺服器沒有回傳有效的合成結果');
      pendingPetFusionRequest = null;
      const pet = result.pet;
      const rarity = result.rarity;
      const definition = petById(pet.id);
      render();
      renderPetsPage();
      renderPetCodex();
      refreshPetDiceSelects();
      updatePetDicePreview();
      if (result.auto_sold === true || pet.autoSold === true) {
        showPetAutoSellNotice?.(petRarity(rarity).name, definition?.name || '寵物');
      }
      toast(result.auto_sold === true || pet.autoSold === true
        ? `合成成功：${definition?.name || '寵物'}（${petRarity(rarity).name}），已自動出售`
        : `合成成功：${definition?.name || '寵物'}（${petRarity(rarity).name}）`);
      // The confirmed result is shown immediately; authoritative inventory hydration
      // completes in the background and then refreshes the pet views.
      // Rare-result broadcasts are cosmetic; never hold the fusion lock open for network delivery.
      void Promise.resolve(recordPetFusion(
        { ...da, name: same ? da.name : da.name + ' + ' + db.name, den: denSum },
        pet,
        rarity
      )).catch(error => console.debug('Pet fusion announcement unavailable', error));
    } catch (error) {
      if (error?.code) pendingPetFusionRequest = null;
      toast(error?.message || '合成失敗，請重試；若交易已完成會自動沿用同一筆結果');
    } finally {
      petFusionBusy = false;
      if (craftButton) {
        craftButton.disabled = false;
        craftButton.textContent = originalLabel;
      }
      updatePetDicePreview();
    }
  }

  let petSystemUISetup = false;
  function setupPetSystemUI() {
    if (petSystemUISetup) return false;
    documentRef.getElementById('petLockModeBtn')?.addEventListener('click', () => {
      petLockMode = !petLockMode;
      const button = documentRef.getElementById('petLockModeBtn');
      if (button) {
        button.textContent = petLockMode ? '解除鎖定' : '鎖定';
        button.classList.toggle('active', petLockMode);
        button.setAttribute('aria-pressed', String(petLockMode));
      }
      toast(petLockMode ? '已開啟寵物鎖定模式，點擊寵物卡片切換鎖定' : '已關閉寵物鎖定模式');
    });
    documentRef.getElementById('buyEventEggBtn')?.addEventListener('click', () => {
      const S = getState();
      if (!getCurrentUser()) { openAuth(); toast('請先登入帳號'); return; }
      const pets = Array.isArray(S.pets) ? S.pets : [];
      const eggs = Math.max(0, Math.floor(Number(S.eventEggs) || 0)) + Math.max(0, Math.floor(Number(S.purchasedEventEggs) || 0));
      if (pets.length + eggs >= 20) { toast('寵物背包已滿，請先整理背包'); return; }
      if ((Number(S.giftCoins) || 0) < 10) { toast('禮物幣不足，需要 10 枚'); return; }
      S.giftCoins = Math.max(0, Number(S.giftCoins) || 0) - 10;
      S.purchasedEventEggs = Math.max(0, Number(S.purchasedEventEggs) || 0) + 1;
      save();
      renderPetsPage();
      toast('購買成功！獲得 1 顆節日蛋');
    });
    async function openEventEgg() {
      if (eventEggBusy) return;
      eventEggBusy = true;
      try {
        const S = getState();
        const ownedPets = Array.isArray(S.pets) ? S.pets : (S.pets = []);
        const grantedEggs = Math.max(0, Math.floor(Number(S.eventEggs) || 0));
        const purchasedEggs = Math.max(0, Math.floor(Number(S.purchasedEventEggs) || 0));
        const eggs = grantedEggs + purchasedEggs;
        if (!getCurrentUser()) { openAuth(); toast('請先登入帳號'); return; }
        if (eggs < 1) { toast('目前沒有節日蛋'); return; }
        if (ownedPets.length + eggs > 20) { toast('寵物背包容量異常，請先整理背包'); return; }
        const totalWeight = EVENT_PETS.reduce((sum, pet) => sum + Number(pet.odds || 0), 0);
        let roll = Math.random() * totalWeight;
        let definition = EVENT_PETS[EVENT_PETS.length - 1];
        for (const pet of EVENT_PETS) { roll -= Number(pet.odds || 0); if (roll < 0) { definition = pet; break; } }
        if (purchasedEggs > 0) S.purchasedEventEggs = purchasedEggs - 1;
        else {
          S.eventEggs = grantedEggs - 1;
          S.adminGrantApplied = S.adminGrantApplied || {};
          S.adminGrantApplied.event_egg = Math.max(0, Number(S.adminGrantApplied.event_egg) || 0) + 1;
        }
        const hatchedPet = {
          uid: 'pet-' + Date.now().toString(36) + '-' + Math.random().toString(36).slice(2, 8),
          id: definition.id,
          sourceTier: 'event_egg',
          source: 'event_egg',
          variant: rollPetVariant(),
          createdAt: new Date().toISOString(),
          kg: rollPetWeightKg()
        };
        ownedPets.push(hatchedPet);
        S.petDiscovered = S.petDiscovered || {};
        S.petDiscovered[definition.id] = true;
        save();

        let autoSale = null;
        let autoSaleError = null;
        const shouldAutoSell = !!S.petAutoSellRarities?.[definition.rarity]
          && definition.rarity !== 'secret' && definition.rarity !== 'eternal';
        if (shouldAutoSell && typeof performPetAutoSell === 'function') {
          try {
            autoSale = await performPetAutoSell(hatchedPet.uid);
            if (!autoSale?.success || Number(autoSale.sold_count) !== 1) {
              throw new Error('伺服器沒有確認自動出售結果');
            }
          } catch (error) {
            autoSaleError = error;
            console.error('Event egg auto-sale failed; keeping the hatched pet', error);
          }
        }

        render();
        renderPetsPage();
        renderPetCodex();
        const reveal = documentRef.createElement('div');
        reveal.className = 'event-egg-reveal';
        reveal.setAttribute('role', 'status');
        const revealCard = documentRef.createElement('div');
        revealCard.className = 'event-egg-reveal-card';
        const eggIcon = documentRef.createElement('div');
        eggIcon.className = 'event-egg-reveal-egg';
        eggIcon.textContent = '🥚';
        const title = documentRef.createElement('strong');
        title.textContent = '節日蛋孵化成功！';
        const petIcon = documentRef.createElement('div');
        petIcon.className = 'event-egg-reveal-pet';
        petIcon.textContent = definition.icon || '🐾';
        const petName = documentRef.createElement('b');
        petName.textContent = definition.name || '未知寵物';
        const rarity = documentRef.createElement('small');
        const rarityNames = {common:'普通',rare:'稀有',legendary:'傳奇',mythic:'神話',secret:'秘密'};
        rarity.textContent = (rarityNames[definition.rarity] || '限定寵物') + (autoSale ? ' · 已自動出售' : '');
        revealCard.append(eggIcon, title, petIcon, petName, rarity);
        reveal.appendChild(revealCard);
        documentRef.body.appendChild(reveal);
        setTimeout(() => reveal.remove(), 2600);
        if (autoSale) {
          toast('節日蛋孵化成功：' + definition.name + '，已自動出售並獲得 +' + Math.max(0, Number(autoSale.coins_added) || 0).toLocaleString('en-US') + '$');
        } else if (autoSaleError) {
          toast('自動出售未完成，寵物已保留在背包，請稍後再試');
        } else {
          toast('節日蛋孵化成功：' + definition.name);
        }
      } finally {
        eventEggBusy = false;
      }
    }
    documentRef.getElementById('petSortMode')?.addEventListener('change', event => {
      petSortMode = event.target.value;
      renderPetsPage();
    });
    documentRef.getElementById('petAutoEquipBestBtn')?.addEventListener('click', () => {
      const S = getState();
      const best = [...(Array.isArray(S.pets) ? S.pets : [])].sort((a, b) => {
        const incomeDiff = petIncomePerSecond(b) - petIncomePerSecond(a);
        if (incomeDiff) return incomeDiff;
        const weightDiff = (Number(b.kg) || 0) - (Number(a.kg) || 0);
        if (weightDiff) return weightDiff;
        return String(a.uid).localeCompare(String(b.uid));
      }).slice(0, 3);
      S.equippedPetUids = best.map(pet => pet.uid);
      save();
      renderPetsPage();
      toast(best.length ? `已自動裝備收益最高的 ${best.length} 隻寵物` : '目前沒有可裝備的寵物');
    });
    // The inventory grid is replaced on every pet render, so keep egg clicks on document.
    documentRef.addEventListener('click', event => {
      const eggSlot = event.target?.closest?.('#petInventoryGrid [data-event-egg-open]');
      if (!eggSlot) return;
      event.preventDefault();
      event.stopPropagation();
      void openEventEgg();
    });
    documentRef.getElementById('petInventoryGrid')?.addEventListener('click', event => {
      const skillTrigger = event.target.closest('[data-pet-skill-open]');
      if (skillTrigger) { event.preventDefault(); showPetSkillDetails(skillTrigger.dataset.petSkillOpen); return; }
      const lockButton = event.target.closest('[data-pet-lock-toggle]');
      if (lockButton) {
        event.preventDefault();
        event.stopPropagation();
        if (!petLockMode) { toast('請先開啟鎖定模式'); return; }
        const S = getState();
        const pet = (S.pets || []).find(item => String(item.uid) === String(lockButton.dataset.petLockToggle));
        if (!pet) return;
        pet.locked = pet.locked !== true;
        save();
        renderPetsPage();
        toast(pet.locked ? '寵物已鎖定，無法出售或交易' : '已解除寵物鎖定');
        return;
      }
      const petCard = event.target.closest('.pet-card');
      if (petLockMode && petCard && !event.target.closest('button')) {
        const S = getState();
        const uid = petCard.querySelector('[data-pet-equip]')?.dataset.petEquip;
        const pet = (S.pets || []).find(item => String(item.uid) === String(uid));
        if (!pet) return;
        pet.locked = pet.locked !== true;
        save();
        renderPetsPage();
        toast(pet.locked ? '寵物已鎖定，無法出售或交易' : '已解除寵物鎖定');
        return;
      }
      const secretDailyButton = event.target.closest('[data-pet-secret-daily-claim]');
      if (secretDailyButton) { useSecretDailySkill(secretDailyButton.dataset.petSecretDailyClaim); return; }
      const dailyClaimButton = event.target.closest('[data-pet-daily-claim]');
      if (dailyClaimButton) { useEternalDailySkill(dailyClaimButton.dataset.petDailyClaim); return; }
      const skillButton = event.target.closest('[data-pet-skill-use]');
      if (skillButton) {
        usePetSkillS3(skillButton.dataset.petSkillUse);
        return;
      }
      const button = event.target.closest('[data-pet-equip]');
      if (!button) return;
      const S = getState();
      const uid = button.dataset.petEquip;
      S.equippedPetUids = Array.isArray(S.equippedPetUids) ? S.equippedPetUids : [];
      if (S.equippedPetUids.includes(uid)) {
        S.equippedPetUids = S.equippedPetUids.filter(value => value !== uid);
        toast('已卸下寵物');
      } else {
        if (S.equippedPetUids.length >= 3) {
          toast('最多只能裝備 3 隻寵物');
          return;
        }
        if (!S.pets.some(pet => pet.uid === uid)) return;
        S.equippedPetUids.push(uid);
        toast('已裝備寵物');
      }
      save();
      renderPetsPage();
      updatePetSkillDialogProgress();
    });
    documentRef.getElementById('petDiceSlotA')?.addEventListener('change', () => onPetDiceSelectionChange('a'));
    documentRef.getElementById('petDiceSlotB')?.addEventListener('change', () => onPetDiceSelectionChange('b'));
    // Delegate from the stable document: the fusion view can recreate its button during renders.
    // A direct listener on the old button is lost when that DOM node is replaced.
    documentRef.addEventListener('click', event => {
      const craftButton = event.target?.closest?.('#petDiceCraftBtn');
      if (!craftButton || craftButton.disabled) return;
      event.preventDefault();
      void craftPetFromDice();
    });
    startPetSkillProgressTicker();
    petSystemUISetup = true;
    return true;
  }

  return {
    fusionAdjustedTierRates,
    equippedPetHas,
    applyPetSkillDailyReset,
    applyPetRollSkills,
    applyPetLoginSkill,
    usePetSkillS3,
    useSecretDailySkill,
    useEternalDailySkill,
    petBonusTotals,
    populateAdminPetSelects,
    petById,
    petRarity,
    petArt,
    petTierFromDen,
    weightedPetRarity,
    ensurePetData,
    petMutationForDice,
    petMutationLabel,
    formatPetMutationTags,
    rollPetWeightKg,
    petWeightSkillMultiplier,
    addPet,
    applyPetAutoSell,
    ownedPetName,
    renderPetsPage,
    renderPetCodex,
    renderPetChance,
    dicePairAllowed,
    dicePairTier,
    refreshPetDiceSelects,
    updatePetDicePreview,
    onPetDiceSelectionChange,
    craftPetFromDice,
    setupPetSystemUI
  };
}

    };
  }

  if (petId === 's2') {
    const streak = clamp(state.petSkillLogin?.streak, 0, 30);
    return {
      title: '連續登入獎勵',
      status: streak >= 30 ? '已達最高階' : '累積中',
      percent: streak / 30 * 100,
      ready: streak >= 30,
      current: streak,
      target: 30,
      detail: '目前連續登入 ' + streak + ' / 30 天'
    };
  }

  return null;
}

export { formatRemaining };


import { petWeightSkillMultiplier } from './pet-skills.js';
import { unlockedDiceCount, consumeUnlockedDice } from './dice-locks.js';

const LION_KING_FALLBACK = new URL('../assets/pets/lion-king.svg', import.meta.url).href;
let lionKingFallbackListenerInstalled = false;
/** Increase mythic and secret pet-fusion odds while preserving a 100% total. */
export function applyFusionLuckToRates(rates, bonusPercent = 0) {
  const adjusted = Object.fromEntries(Object.entries(rates || {}).map(([key, value]) => [key, Math.max(0, Number(value) || 0)]));
  const targets = ['mythic', 'secret'];
  const donorKey = ['common', 'rare', 'legendary'].filter(key => Object.prototype.hasOwnProperty.call(adjusted, key)).sort((a, b) => adjusted[b] - adjusted[a])[0] || null;
  const targetTotal = targets.reduce((sum, key) => sum + (adjusted[key] || 0), 0);
  const requestedPercent = Math.max(0, Number(bonusPercent) || 0);
  const requestedDelta = targetTotal * requestedPercent / 100;
  const appliedDelta = Math.min(requestedDelta, donorKey ? adjusted[donorKey] : 0);
  const appliedPercent = targetTotal > 0 ? appliedDelta / targetTotal * 100 : 0;
  if (appliedDelta > 0) {
    for (const key of targets) adjusted[key] = (adjusted[key] || 0) * (1 + appliedPercent / 100);
    adjusted[donorKey] = Math.max(0, adjusted[donorKey] - appliedDelta);
  }
  return { rates: adjusted, appliedPercent, requestedPercent, donorKey, deductedPercent: appliedDelta };
}


export function sortOwnedPets(pets, { mode = 'rarity-desc', petById, petIncomePerSecond, rarityOrder }) {
  const owned = Array.isArray(pets) ? pets : [];
  return [...owned].sort((a, b) => {
    const da = petById(a.id) || { rarity: 'common', name: '未知寵物' };
    const db = petById(b.id) || { rarity: 'common', name: '未知寵物' };
    const ra = rarityOrder.indexOf(da.rarity);
    const rb = rarityOrder.indexOf(db.rarity);
    const nameOrder = da.name.localeCompare(db.name, 'zh-Hant');
    const weightOrder = (Number(a.kg) || 0) - (Number(b.kg) || 0);
    if (mode === 'income-asc') return petIncomePerSecond(a) - petIncomePerSecond(b) || ra - rb || nameOrder || weightOrder;
    if (mode === 'income-desc') return petIncomePerSecond(b) - petIncomePerSecond(a) || rb - ra || nameOrder || weightOrder;
    const direction = mode === 'rarity-asc' ? 1 : -1;
    return direction * (ra - rb) || nameOrder || weightOrder;
  });
}

/** Returns safe, individually styled tags for appearance and weather mutations. */
export function formatPetMutationTags(pet, PET_MUTATIONS = {}) {
  if (!pet || typeof pet !== 'object') return [];
  const tags = [];
  const seen = new Set();
  const add = (key, label, className) => {
    if (!label || seen.has(key)) return;
    seen.add(key);
    tags.push({ label, className });
  };
  const variantStyles = {
    golden: { label: '黃金', className: 'pet-mutation-golden' },
    diamond: { label: '鑽石', className: 'pet-mutation-diamond' },
    rainbow: { label: '彩虹', className: 'pet-mutation-rainbow' }
  };
  const variants = Array.isArray(pet.variants) ? pet.variants : (Array.isArray(pet.variant) ? pet.variant : [pet.variant]);
  for (const variant of variants) {
    const style = variantStyles[variant];
    if (style) add(`variant:${variant}`, style.label, style.className);
  }
  const mutations = Array.isArray(pet.mutations) ? pet.mutations : (Array.isArray(pet.mutation) ? pet.mutation : [pet.mutation]);
  for (const key of mutations) {
    const mutation = PET_MUTATIONS[key];
    const label = mutation?.name?.replace(/變異$/, '');
    if (label) add(`weather:${key}`, label, `pet-mutation-weather-${key}`);
  }
  return tags;
}

/** Plain-text compatibility helper for prompts and tests. */
export function formatPetMutationLabels(pet, PET_MUTATIONS = {}) {
  return formatPetMutationTags(pet, PET_MUTATIONS).map(tag => tag.label).join('、');
}

export function createPetSystem({
  getState,
  PETS,
  PET_RARITIES,
  PET_TIER_CONFIG,
  PET_TIER_RATES,
  PET_MUTATIONS,
  PET_IMAGE_ASSETS,
  D,
  petById,
  getDiceById,
  randomPet,
  petIncomePerSecond,
  rollPetVariant,
  renderPetIncome,
  format,
  escapeHTML,
  save,
  render,
  toast,
  getCurrentUser,
  openAuth,
  recordPetFusion,
  showPetAutoSellNotice,
  performPetAutoSell = null,
  documentRef,
  confirmAction,
  getFusionLuckBoost = () => null,
  performPetFusion = null,
  localStorageRef = globalThis.localStorage
}) {
  let petSortMode = 'rarity-desc';
  let petLockMode = false;
  let petFusionBusy = false;
  let eventEggBusy = false;
  let pendingPetFusionRequest = null;
  let petSkillProgressTimer = null;

  if (!lionKingFallbackListenerInstalled && documentRef?.addEventListener) {
    documentRef.addEventListener('error', event => {
      const image = event.target;
      if (image?.dataset?.petFallback !== 'lion-king' || image.dataset.fallbackApplied === 'true') return;
      image.dataset.fallbackApplied = 'true';
      image.src = LION_KING_FALLBACK;
    }, true);
    lionKingFallbackListenerInstalled = true;
  }

  function petRarity(id) {
    return PET_RARITIES.find(rarity => rarity.id === id) || PET_RARITIES[0];
  }

  function equippedPetHas(id) {
    const S = getState();
    const equipped = new Set(Array.isArray(S.equippedPetUids) ? S.equippedPetUids : []);
    return (S.pets || []).some(pet => pet.id === id && equipped.has(pet.uid));
  }

  function applyPetSkillDailyReset() {
    const S = getState();
    const today = taipeiDateKey();
    S.petSkillDaily = S.petSkillDaily || { date: today, s4: 0, s5: 0 };
    if (S.petSkillDaily.date !== today) S.petSkillDaily = { date: today, s4: 0, s5: 0 };
  }

  function petBonusTotals() {
    const S = getState();
    const rarityBonus = {
      common: { luck: 1, speed: 0 },
      rare: { luck: 1, speed: 1 },
      legendary: { luck: 2, speed: 1 },
      mythic: { luck: 3, speed: 3 },
      secret: { luck: 7, speed: 7 },
      eternal: { luck: 35, speed: 35 }
    };
    const mutationMultiplier = { rain: 1.2, snow: 1.3, thunder: 1.4, crystal: 1.7, hell: 2 };
    let luck = 0;
    let speed = 0;
    const owned = Array.isArray(S.pets) ? S.pets : [];
    const equipped = new Set(Array.isArray(S.equippedPetUids) ? S.equippedPetUids : []);
    for (const item of owned) {
      if (!equipped.has(item.uid)) continue;
      const pet = petById(item.id);
      const bonus = rarityBonus[pet?.rarity];
      if (bonus) {
        const multiplier = pet?.rarity === 'eternal' ? 1 : (mutationMultiplier[item.mutation] || 1) * petWeightSkillMultiplier(item.kg);
        luck += bonus.luck * multiplier;
        speed += bonus.speed * multiplier;
      }
    }
    return { luck, speed };
  }

  function applyPetRollSkills(dice) {
    const S = getState();
    const petLuckWasUsed = (Number(S.petSkillLuckCharges) || 0) > 0;
    if (petLuckWasUsed) {
      S.petSkillLuckCharges = Math.max(0, (Number(S.petSkillLuckCharges) || 0) - 1);
      if (!S.petSkillLuckCharges) S.petSkillLuckBonus = 0;
    }
    applyPetSkillDailyReset();
    const rollRewards = resolveSecretRollRewards({
      den: dice.den,
      daily: S.petSkillDaily,
      hasS4: equippedPetHas('s4'),
      hasS5: equippedPetHas('s5')
    });
    S.petSkillDaily = rollRewards.daily;
    const petSkillReward = rollRewards.reward;
    if (Number(S.rolls) % 1000 === 0) {
      if (equippedPetHas('s6')) { S.petSkillLuckCharges = 1; S.petSkillLuckBonus = 500; }
      else if (equippedPetHas('m1')) { S.petSkillLuckCharges = 1; S.petSkillLuckBonus = 100; }
    }
    updatePetSkillDialogProgress();
    return petSkillReward;
  }

  async function applyPetLoginSkill() {
    const userId = getCurrentUser()?.id;
    if (!userId) return 0;
    const locks = globalThis.navigator?.locks;
    if (!locks?.request) {
      toast('此瀏覽器不支援多分頁登入獎勵防重複，混沌祝福暫停發放');
      return 0;
    }
    return locks.request('diceRealmSecretPetS2Login:' + userId, { ifAvailable: true }, async lock => {
      if (!lock || !equippedPetHas('s2')) return 0;
      const S = getState();
      const today = taipeiDateKey();
      const markerKey = 'diceRealmSecretPetS2LoginDate:' + userId;
      try {
        if (localStorageRef?.getItem(markerKey) === today) return 0;
      } catch {}
      const result = resolveSecretLoginReward(S.petSkillLogin || {}, today);
      if (!result.claimed) return 0;
      S.petSkillLogin = result.state;
      S.coins = (Number(S.coins) || 0) + result.reward;
      S.quest = S.quest || {};
      S.quest.coinsEarned = (Number(S.quest.coinsEarned) || 0) + result.reward;
      try { localStorageRef?.setItem(markerKey, today); } catch {}
      save();
      toast('混沌祝福：連續登入第 ' + result.state.streak + ' 天，獲得 ' + format(result.reward) + '$');
      return result.reward;
    });
  }

  async function useSecretDailySkill(uid) {
    const userId = getCurrentUser()?.id;
    if (!userId) { openAuth(); toast('請先登入帳號才能領取寵物技能獎勵'); return false; }
    const lockName = 'diceRealmSecretPetS1DailySkill:' + userId;
    const locks = globalThis.navigator?.locks;
    if (!locks?.request) { toast('此瀏覽器不支援技能防重複鎖定，請使用單一分頁操作'); return false; }
    return locks.request(lockName, { ifAvailable: true }, async lock => {
      if (!lock) { toast('星界之狼技能正在其他分頁處理'); return false; }
      const current = getState();
      const pet = (current.pets || []).find(item => item.uid === uid && item.id === 's1');
      if (!pet || !equippedPetHas('s1')) { toast('請先裝備星界之狼'); return false; }
      const now = Date.now();
      const last = Math.max(0, Number(current.petSkillSecretDailyLastClaimAt) || 0);
      const cooldown = 24 * 60 * 60 * 1000;
      if (now - last < cooldown) {
        toast('星界之狼技能冷卻中，約 ' + Math.ceil((cooldown - (now - last)) / 3600000) + ' 小時後可再次領取');
        return false;
      }
      current.potions = current.potions || {};
      current.potions.inventory = current.potions.inventory || {};
      current.potions.inventory.luck3 = Math.max(0, Number(current.potions.inventory.luck3) || 0) + 1;
      current.petSkillSecretDailyLastClaimAt = now;
      save();
      render();
      renderPetsPage();
      toast('星界之狼帶來祝福：獲得幸運藥水 III ×1');
      return true;
    });
  }

  async function useEternalDailySkill(uid) {
    const userId = getCurrentUser()?.id;
    if (!userId) { openAuth(); toast('請先登入帳號才能領取寵物技能獎勵'); return false; }
    const S = getState();
    const pet = (S.pets || []).find(item => item.uid === uid && item.id === 'eternal_starwish_deer');
    if (!pet || !equippedPetHas('eternal_starwish_deer')) { toast('請先裝備星願靈鹿'); return false; }
    const lockName = 'diceRealmEternalDailySkill:' + userId;
    const locks = globalThis.navigator?.locks;
    if (!locks?.request) { toast('此瀏覽器不支援技能防重複鎖定，請使用單一分頁操作'); return false; }
    return locks.request(lockName, { ifAvailable: true }, async lock => {
      if (!lock) { toast('星願靈鹿技能正在其他分頁處理'); return false; }
      const current = getState();
      const currentPet = (current.pets || []).find(item => item.uid === uid && item.id === 'eternal_starwish_deer');
      if (!currentPet || !equippedPetHas('eternal_starwish_deer')) return false;
      const now = Date.now();
      const last = Math.max(0, Number(current.petSkillEternalLastClaimAt) || 0);
      const cooldown = 24 * 60 * 60 * 1000;
      if (now - last < cooldown) {
        const hours = Math.ceil((cooldown - (now - last)) / 3600000);
        toast('星願靈鹿技能冷卻中，約 ' + hours + ' 小時後可再次領取');
        return false;
      }
      const rewardId = Math.random() < 0.4 ? 'angel1' : 'luck3';
      const rewardName = rewardId === 'angel1' ? '天堂藥水 I' : '幸運藥水 III';
      current.potions = current.potions || {};
      current.potions.inventory = current.potions.inventory || {};
      current.potions.inventory[rewardId] = Math.max(0, Number(current.potions.inventory[rewardId]) || 0) + 1;
      current.petSkillEternalLastClaimAt = now;
      save();
      render();
      renderPetsPage();
      toast('星願靈鹿帶來祝福：獲得 ' + rewardName);
      return true;
    });
  }

  async function usePetSkillS3(uid) {
    const S = getState();
    const pet = (S.pets || []).find(item => item.uid === uid && item.id === 's3');
    if (!pet || !equippedPetHas('s3')) return false;
    const now = Date.now();
    const userId = getCurrentUser()?.id || 'guest';
    const markerKey = 'diceRealmSecretPetS3:' + userId;
    const locks = globalThis.navigator?.locks;
    if (!locks?.request) {
      toast('此瀏覽器不支援多分頁技能防重複，永寂恩賜暫停使用');
      return false;
    }
    return locks.request(markerKey, { ifAvailable: true }, async lock => {
      if (!lock) {
        toast('永寂恩賜正在其他分頁處理');
        return false;
      }
      const current = getState();
      const currentPet = (current.pets || []).find(item => item.uid === uid && item.id === 's3');
      if (!currentPet || !equippedPetHas('s3')) return false;
      let localLastUse = 0;
      try { localLastUse = Number(localStorageRef?.getItem(markerKey)) || 0; } catch {}
      const result = resolveSecretSpeedSkill(current.petSkillSpeed || {}, now, localLastUse);
      if (!result.activated) {
        toast('永寂恩賜冷卻中，約 ' + Math.ceil((result.cooldownUntil - now) / 60000) + ' 分鐘後可再次使用');
        return false;
      }
      current.petSkillSpeed = result.state;
      try { localStorageRef?.setItem(markerKey, String(now)); } catch {}
      save();
      render();
      renderPetsPage();
      toast('永寂恩賜已啟動：速度 +100%，持續 10 分鐘');
      return true;
    });
  }

  function populateAdminPetSelects() {
    const options = PETS.filter(pet => !pet.unobtainable).map(pet => `<option value="${pet.id}">${pet.name}（${petRarity(pet.rarity).name}）</option>`).join('');
    for (const id of ['adminSinglePetId', 'adminAllPetId']) {
      const element = documentRef.getElementById(id);
      if (element && !element.options.length) element.innerHTML = options;
    }
  }

  function petArt(pet, small = false) {
    if (!pet) return '◈';
    const rarity = petRarity(pet.rarity);
    const isLionKing = pet.id === 'lion_king_mythic';
    const special = isLionKing ? '0 0 18px #f7c45b99'
      : pet.rarity === 'secret' ? '0 0 20px #ffffff88'
        : pet.rarity === 'mythic' ? '0 0 16px #ff334f88'
          : pet.rarity === 'legendary' ? '0 0 13px #ffc53377'
            : '0 0 9px ' + rarity.a + '66';
    const imageFit = isLionKing ? 'cover' : 'contain';
    const imagePosition = isLionKing ? '50% 40%' : 'center';
    const fallbackAttribute = isLionKing ? ' data-pet-fallback="lion-king"' : '';
    const src = pet.id === 'eternal_dawn_guardian' ? './assets/pets/eternal-dawn-guardian.svg'
      : pet.id === 'eternal_starwish_deer' ? './assets/pets/eternal-starwish-deer.svg'
        : PET_IMAGE_ASSETS[pet.id];
    if (!src) return `<span role="img" aria-label="${pet.name}" title="${pet.name}" style="display:flex;align-items:center;justify-content:center;width:100%;height:100%;min-height:${small ? '72px' : '100px'};font-size:${small ? '42px' : '64px'};filter:drop-shadow(${special})">${pet.icon || '◈'}</span>`;
    return `<span role="img" aria-label="${pet.name}" title="${pet.name}" style="display:flex;align-items:center;justify-content:center;width:100%;height:100%;min-height:${small ? '72px' : '100px'};overflow:hidden;filter:drop-shadow(${special});user-select:none"><img src="${src}" alt="${pet.name}" loading="lazy"${fallbackAttribute} style="display:block;width:100%;height:${small ? '82px' : '120px'};object-fit:${imageFit};object-position:${imagePosition};border-radius:8px;background:transparent"></span>`;
  }

  function petTierFromDen(den) {
    const value = Number(den) || 0;
    for (const tier of Object.keys(PET_TIER_CONFIG).map(Number).sort((a, b) => a - b)) {
      const range = PET_TIER_CONFIG[tier];
      if (value >= Number(range.min_den) && (range.max_den == null || value <= Number(range.max_den))) return tier;
    }
    return 0;
  }

  function fusionAdjustedTierRates(tier) {
    const baseRates = PET_TIER_RATES[tier] || PET_TIER_RATES[1];
    const boost = getFusionLuckBoost();
    const active = boost && Number(new Date(boost.ends_at).getTime()) > Date.now() && Number(boost.percent) > 0;
    return applyFusionLuckToRates(baseRates, active ? boost.percent : 0);
  }

  function weightedPetRarity(tier) {
    const rates = fusionAdjustedTierRates(tier).rates;
    const roll = Math.random() * 100;
    let cumulative = 0;
    for (const rarity of PET_RARITIES) {
      cumulative += rates[rarity.id] || 0;
      if (roll < cumulative) return rarity.id;
    }
    return 'common';
  }

  function ensurePetData(pets) {
    if (!Array.isArray(pets)) return;
    for (const pet of pets) {
      if (!pet || typeof pet !== 'object') continue;
      if (!Number.isFinite(Number(pet.kg)) || Number(pet.kg) <= 0) pet.kg = rollPetWeightKg();
      if (!Object.prototype.hasOwnProperty.call(pet, 'mutation')) pet.mutation = null;
    }
  }

  function petMutationForDice(da, db) {
    const wa = da?.weather && PET_MUTATIONS[da.weather] ? da.weather : null;
    const wb = db?.weather && PET_MUTATIONS[db.weather] ? db.weather : null;
    if (wa && wb && wa === wb) return Math.random() < 0.8 ? wa : null;
    if (wa && wb && wa !== wb) {
      const roll = Math.random();
      if (roll < 0.4) return wa;
      if (roll < 0.8) return wb;
      return null;
    }
    const weather = wa || wb;
    return weather && Math.random() < 0.4 ? weather : null;
  }

  function petMutationLabel(pet) {
    return formatPetMutationLabels(pet, PET_MUTATIONS);
  }

  function rollPetWeightKg() {
    // 重量越高越稀有；1 AU 約為 149,597,870,700 kg，僅作極端彩蛋重量。
    const roll = Math.random() * 100;
    let lo;
    let hi;
    if (roll < 70) { lo = 1; hi = 50; }
    else if (roll < 90) { lo = 51; hi = 99; }
    else if (roll < 98) { lo = 100; hi = 200; }
    else if (roll < 99.5) { lo = 201; hi = 500; }
    else if (roll < 99.75) { lo = 501; hi = 1000; }
    else if (roll < 99.87) { lo = 1001; hi = 2000; }
    else if (roll < 99.93) { lo = 2001; hi = 5000; }
    else if (roll < 99.955) { lo = 5001; hi = 10000; }
    else if (roll < 99.975) { lo = 10001; hi = 40000; }
    else if (roll < 99.985) { lo = 40001; hi = 100000; }
    else if (roll < 99.990) { lo = 100001; hi = 500000; }
    else if (roll < 99.993) { lo = 500001; hi = 3000000; }
    else if (roll < 99.995) { lo = 3000001; hi = 8000000; }
    else if (roll < 99.996) { lo = 8000001; hi = 10000000; }
    else if (roll < 99.999) { lo = 10000001; hi = 1000000000; }
    else if (roll < 99.9999) { lo = 1000000001; hi = 149597870699; }
    else if (roll < 99.999999) return 149597870700;
    else { lo = 1; hi = 50; }
    return Math.floor(lo + Math.random() * (hi - lo + 1));
  }

  function addPet(rarity, tier) {
    const S = getState();
    S.pets = Array.isArray(S.pets) ? S.pets : [];
    if (S.pets.length >= 20) return null;
    S.petDiscovered = S.petDiscovered || {};
    const definition = randomPet(rarity);
    const pet = {
      uid: 'pet-' + Date.now().toString(36) + '-' + Math.random().toString(36).slice(2, 8),
      id: definition.id,
      sourceTier: tier,
      createdAt: new Date().toISOString(),
      kg: rollPetWeightKg()
    };
    S.pets.push(pet);
    S.petDiscovered[definition.id] = true;
    return pet;
  }

  function applyPetAutoSell(pet) {
    const S = getState();
    const rarity = petRarity(petById(pet.id)?.rarity).id;
    const selected = S.petAutoSellRarities || {};
    if (!selected[rarity] || rarity === 'secret' || rarity === 'eternal') return false;
    const values = { common: 100, rare: 1000, legendary: 10000, mythic: 50000 };
    S.pets = (S.pets || []).filter(item => item.uid !== pet.uid);
    S.equippedPetUids = (S.equippedPetUids || []).filter(uid => uid !== pet.uid);
    S.coins = (Number(S.coins) || 0) + (values[rarity] || 0);
    showPetAutoSellNotice(petRarity(rarity).name, petById(pet.id)?.name || '寵物');
    return true;
  }

  function ownedPetName(item) {
    const pet = petById(item?.id);
    return pet ? pet.name : '未知寵物';
  }

  function updatePetSkillDialogProgress() {
    const dialog = documentRef.getElementById('petSkillDialog');
    if (!dialog) return;
    const progressBox = dialog.querySelector('[data-pet-skill-progress]');
    if (!progressBox) return;
    const uid = dialog.dataset.petUid;
    const ownedPet = (Array.isArray(getState().pets) ? getState().pets : []).find(item => String(item.uid) === String(uid));
    if (!ownedPet) { progressBox.hidden = true; return; }
    let localLastUse = 0;
    if (ownedPet.id === 's3') {
      const userId = getCurrentUser()?.id || 'guest';
      try { localLastUse = Number(localStorageRef?.getItem('diceRealmSecretPetS3:' + userId)) || 0; } catch {}
    }
    const progress = getPetSkillProgress(ownedPet.id, getState(), Date.now(), localLastUse);
    if (!progress) { progressBox.hidden = true; return; }
    const equipped = (getState().equippedPetUids || []).includes(ownedPet.uid);
    let status = progress.status;
    let detail = progress.detail;
    if (!equipped && (ownedPet.id === 's1' || ownedPet.id === 'eternal_starwish_deer' || ownedPet.id === 's3')) {
      status = progress.ready ? '已就緒' : '冷卻中';
      detail += '；裝備後即可領取或啟動';
    } else if (!equipped && (ownedPet.id === 's6' || ownedPet.id === 'm1')) {
      detail += '；需在千抽節點裝備才能獲得加成';
    } else if (!equipped && (ownedPet.id === 's4' || ownedPet.id === 's5')) {
      detail += '；裝備後才會累積技能收益';
    }
    progressBox.hidden = false;
    progressBox.querySelector('[data-pet-skill-progress-title]').textContent = progress.title;
    progressBox.querySelector('[data-pet-skill-progress-status]').textContent = status;
    progressBox.querySelector('[data-pet-skill-progress-detail]').textContent = detail;
    const percent = Math.max(0, Math.min(100, Number(progress.percent) || 0));
    const track = progressBox.querySelector('[data-pet-skill-progress-track]');
    track.setAttribute('aria-valuenow', String(Math.round(percent)));
    track.setAttribute('aria-valuetext', detail);
    progressBox.querySelector('[data-pet-skill-progress-fill]').style.width = percent + '%';
  }

  function startPetSkillProgressTicker() {
    if (petSkillProgressTimer !== null || typeof globalThis.setInterval !== 'function') return;
    petSkillProgressTimer = globalThis.setInterval(() => {
      const dialog = documentRef.getElementById('petSkillDialog');
      if (dialog?.open || dialog?.hasAttribute?.('open')) updatePetSkillDialogProgress();
    }, 60_000);
    petSkillProgressTimer?.unref?.();
  }

  function showPetSkillDetails(uid) {
    const S = getState();
    const ownedPet = (Array.isArray(S.pets) ? S.pets : []).find(item => String(item.uid) === String(uid));
    if (!ownedPet) return;
    const definition = petById(ownedPet.id);
    const description = String(definition?.skill || '').trim();
    if (!description) return;

    let dialog = documentRef.getElementById('petSkillDialog');
    if (!dialog) {
      dialog = documentRef.createElement('dialog');
      dialog.id = 'petSkillDialog';
      dialog.className = 'pet-skill-dialog';
      dialog.setAttribute('aria-labelledby', 'petSkillDialogTitle');
      dialog.setAttribute('aria-describedby', 'petSkillDialogDescription');
      dialog.innerHTML = '<div class="pet-skill-dialog-panel"><div class="pet-skill-dialog-head"><div><span class="pet-skill-dialog-kicker">PET SKILL</span><h3 id="petSkillDialogTitle" data-pet-skill-title></h3><p data-pet-skill-pet></p></div><button type="button" class="quiet pet-skill-dialog-close" data-pet-skill-close>關閉</button></div><p class="pet-skill-dialog-description" id="petSkillDialogDescription" data-pet-skill-description></p><section class="pet-skill-progress" data-pet-skill-progress hidden><div class="pet-skill-progress-head"><b data-pet-skill-progress-title></b><strong data-pet-skill-progress-status></strong></div><div class="pet-skill-progress-track" data-pet-skill-progress-track role="progressbar" aria-label="技能進度" aria-valuemin="0" aria-valuemax="100" aria-valuenow="0"><span data-pet-skill-progress-fill></span></div><p data-pet-skill-progress-detail></p></section></div>';
      documentRef.body.appendChild(dialog);
      dialog.addEventListener('click', event => {
        if (event.target === dialog || event.target.closest('[data-pet-skill-close]')) {
          if (typeof dialog.close === 'function' && dialog.open) dialog.close();
          else dialog.removeAttribute('open');
        }
      });
    }

    dialog.querySelector('[data-pet-skill-title]').textContent = definition.skillName || '寵物技能';
    dialog.querySelector('[data-pet-skill-pet]').textContent = definition.name || '未知寵物';
    dialog.querySelector('[data-pet-skill-description]').textContent = description;
    dialog.dataset.petUid = String(uid);
    updatePetSkillDialogProgress();
    if (!dialog.open) {
      if (typeof dialog.showModal === 'function') dialog.showModal();
      else dialog.setAttribute('open', '');
    }
  }
  function renderPetsPage() {
    const S = getState();
    const pets = Array.isArray(S.pets) ? S.pets : [];
    const eventEggs = Math.max(0, Math.floor(Number(S.eventEggs) || 0)) + Math.max(0, Math.floor(Number(S.purchasedEventEggs) || 0));
    const giftBalance = documentRef.getElementById('giftCoinBalance');
    if (giftBalance) giftBalance.textContent = String(Math.max(0, Number(S.giftCoins) || 0));
    const buyButton = documentRef.getElementById('buyEventEggBtn');
    if (buyButton) buyButton.disabled = !getCurrentUser() || (Number(S.giftCoins) || 0) < 10 || pets.length + eventEggs >= 20;
    const grid = documentRef.getElementById('petInventoryGrid');
    const count = documentRef.getElementById('petInventoryCount');
    const owned = documentRef.getElementById('petOwnedCount');
    if (count) count.textContent = pets.length + ' 隻';
    if (owned) owned.textContent = '持有 ' + pets.length + ' 隻寵物';
    const sortSelect = documentRef.getElementById('petSortMode');
    if (sortSelect && sortSelect.value !== petSortMode) sortSelect.value = petSortMode;
    if (grid) {
      if (!pets.length && !eventEggs) {
        grid.innerHTML = '<div class="empty">尚未擁有寵物，先使用兩顆骰子合成。</div>';
      } else {
        const rarityOrder = PET_RARITIES.map(rarity => rarity.id);
        const sorted = sortOwnedPets(pets, {
          mode: petSortMode, petById, petIncomePerSecond, rarityOrder
        });
        grid.innerHTML = sorted.map(pet => {
          const definition = petById(pet.id) || { id: pet.id, name: '未知寵物', icon: '❔', rarity: 'common' };
          const rarity = petRarity(definition.rarity);
          const equipped = (S.equippedPetUids || []).includes(pet.uid);
          const locked = pet.locked === true;
          const income = petIncomePerSecond(pet);
          const hasSkill = typeof definition.skill === 'string' && definition.skill.trim().length > 0;
          const petArtControl = hasSkill
            ? `<button type="button" class="pet-art pet-skill-trigger" data-pet-skill-open="${escapeHTML(pet.uid)}" aria-label="查看${escapeHTML(definition.name)}技能" aria-haspopup="dialog">${petArt(definition, true)}<span class="pet-skill-hint" aria-hidden="true">技能</span></button>`
            : `<div class="pet-art">${petArt(definition, true)}</div>`;
          const mutationTags = formatPetMutationTags(pet, PET_MUTATIONS);
          const skillState = S.petSkillSpeed || {};
          const skillActive = Number(skillState.expiresAt) > Date.now();
          const skillCooling = Number(skillState.cooldownUntil) > Date.now();
          const eternalLast = Number(S.petSkillEternalLastClaimAt) || 0;
          const eternalReady = Date.now() - eternalLast >= 24 * 60 * 60 * 1000;
          const eternalRemain = Math.max(0, 24 * 60 * 60 * 1000 - (Date.now() - eternalLast));
          const eternalWait = Math.ceil(eternalRemain / 3600000);
          const secretDailyLast = Number(S.petSkillSecretDailyLastClaimAt) || 0;
          const secretDailyReady = Date.now() - secretDailyLast >= 24 * 60 * 60 * 1000;
          const secretDailyRemain = Math.max(0, 24 * 60 * 60 * 1000 - (Date.now() - secretDailyLast));
          const secretDailyWait = Math.ceil(secretDailyRemain / 3600000);
          const skillButton = definition.id === 's3'
            ? `<button type="button" class="${equipped && !skillActive && !skillCooling ? 'primary' : 'quiet'}" data-pet-skill-use="${escapeHTML(pet.uid)}" ${!equipped || skillActive || skillCooling ? 'disabled' : ''}>${!equipped ? '裝備後可使用' : skillActive ? '技能生效中' : skillCooling ? '技能冷卻中' : '啟動速度 +100% 技能'}</button>`
            : definition.id === 's1'
              ? `<button type="button" class="${equipped && secretDailyReady ? 'primary' : 'quiet'}" data-pet-secret-daily-claim="${escapeHTML(pet.uid)}" ${!equipped || !secretDailyReady ? 'disabled' : ''}>${!equipped ? '裝備後可領取' : secretDailyReady ? '領取每日幸運藥水 III' : '技能冷卻中（約 ' + secretDailyWait + ' 小時）'}</button>`
              : definition.id === 'eternal_starwish_deer'
              ? `<button type="button" class="${equipped && eternalReady ? 'primary' : 'quiet'}" data-pet-daily-claim="${escapeHTML(pet.uid)}" ${!equipped || !eternalReady ? 'disabled' : ''}>${!equipped ? '裝備後可領取' : eternalReady ? '領取每日隨機藥水' : '技能冷卻中（約 ' + eternalWait + ' 小時）'}</button>`
              : '';
          const mutationColors = {
            'pet-mutation-golden': '#ffe69a',
            'pet-mutation-diamond': '#b9e8ff',
            'pet-mutation-rainbow': 'rainbow',
            'pet-mutation-weather-thunder': '#fff12d',
            'pet-mutation-weather-crystal': '#ff9bd5',
            'pet-mutation-weather-hell': '#ff5364',
            'pet-mutation-weather-snow': '#fff4e8',
            'pet-mutation-weather-rain': '#72baff'
          };
          return `<div class="pet-card ${locked ? 'pet-is-locked' : ''}">${locked ? `<button type="button" class="pet-lock-star is-locked" data-pet-lock-toggle="${escapeHTML(pet.uid)}" aria-label="解除寵物鎖定" aria-pressed="true">★</button>` : ''}${petArtControl}<div class="pet-name ${rarity.cls}">${escapeHTML(definition.name)}</div><div class="pet-meta">${rarity.name} · ${Math.round(Number(pet.kg) || 0)} kg · ${format(income)}$/秒</div>${mutationTags.length ? `<div class="pet-mutations">${mutationTags.map(tag => {
            const color = mutationColors[tag.className] || '#ffffff';
            const rainbowStyle = color === 'rainbow' ? 'color:transparent!important;background:linear-gradient(90deg,#ff6b6b,#ffd166,#7ee787,#70c7ff,#c69bff,#ff8bd1);background-clip:text;-webkit-background-clip:text;' : `color:${color}!important;`;
            return `<span class="pet-mutation-tag ${tag.className}" style="${rainbowStyle}border-color:${color === 'rainbow' ? '#c69bff' : color}!important;text-shadow:0 0 7px ${color === 'rainbow' ? '#c69bff88' : color + '88'}">${escapeHTML(tag.label)}</span>`;
          }).join('')}</div>` : ''}<div class="pet-card-actions"><button type="button" class="${equipped ? 'quiet' : 'primary'}" data-pet-equip="${escapeHTML(pet.uid)}">${equipped ? '卸下' : '裝備'}</button>${skillButton}</div></div>`;
        }).join('');
        const eggCards = Array.from({ length: eventEggs }, (_, index) =>
          `<button type="button" class="pet-card event-egg-slot" data-event-egg-open aria-label="孵化第 ${index + 1} 顆節日蛋"><div class="pet-art"><span class="event-egg-slot-art" aria-hidden="true">🎄🥚</span></div><div class="pet-name">節日蛋</div><div class="pet-meta">點擊孵化</div></button>`
        ).join('');
        grid.insertAdjacentHTML('beforeend', eggCards);
      }
    }
    renderPetIncome();
    refreshPetDiceSelects();
    updatePetDicePreview();
  }

  function renderPetCodex() {
    const S = getState();
    const owned = new Set([
      ...Object.keys(S.petDiscovered || {}),
      ...(Array.isArray(S.pets) ? S.pets.map(pet => pet?.id).filter(Boolean) : [])
    ]);
    const all = getPetCodexEntries([...PETS, ...EVENT_PETS], [...owned]);
    const count = all.filter(pet => pet.discovered).length;
    const percentage = all.length ? Math.round(count / all.length * 100) : 0;
    documentRef.getElementById('codexPct').textContent = percentage + '% · 已發現 ' + count + '/' + all.length;
    documentRef.getElementById('codexBar').style.width = percentage + '%';
    documentRef.querySelectorAll('[data-codex-category]').forEach(button => button.classList.toggle('active', button.dataset.codexCategory === 'pets'));
    documentRef.querySelector('#page-codex .hero .eyebrow').textContent = 'PET ARCHIVE DATABASE';
    documentRef.querySelector('#page-codex .hero h1').textContent = '記錄每一個生命。';
    documentRef.querySelector('#page-codex .hero .muted').textContent = '已退場寵物已從圖鑑永久下架。';
    const grid = documentRef.getElementById('codexGrid');
    grid.className = 'pet-catalog-grid';
    grid.innerHTML = all.map(pet => {
      const discovered = pet.discovered;
      const rarity = petRarity(pet.rarity);
      return `<div class="pet-card ${discovered ? '' : 'undiscovered'}" style="--rarity-color:${rarity.a}"><div class="pet-art">${discovered ? petArt(pet, true) : '<span style="font-size:42px;color:#50566e">?</span>'}</div><div class="pet-name ${rarity.cls}">${discovered ? pet.name : '???'}</div><div class="pet-meta ${rarity.cls}">${discovered ? rarity.name : '尚未發現'}</div>${discovered && pet.skill ? `<div class="pet-skill-description">${escapeHTML(pet.skill)}</div>` : ''}</div>`;
    }).join('');
  }

  function renderPetChance(tier) {
    const rows = documentRef.getElementById('petChanceRows');
    const bar = documentRef.getElementById('petChanceBar');
    if (bar) bar.innerHTML = '';
    if (!tier) {
      rows.innerHTML = '<div class="empty">放入兩顆骰子後顯示機率。</div>';
      return;
    }
    const { rates, appliedPercent, requestedPercent, donorKey } = fusionAdjustedTierRates(tier);
    const note = requestedPercent > 0 ? `<div class="mini" style="margin:4px 0 8px;color:#d7a2ff">融合運氣 +${Number(appliedPercent.toFixed(2))}%｜神話、秘密提高，${donorKey || '其他品質'}扣除機率</div>` : '';
    rows.innerHTML = note + PET_RARITIES.map(rarity => {
      const value = rates[rarity.id] || 0;
      return `<div class="pet-prob-row" style="display:grid;grid-template-columns:64px minmax(0,1fr) 48px;align-items:center;gap:10px;padding:8px 2px;border-bottom:1px solid #ffffff12"><b class="${rarity.cls}" style="background:linear-gradient(90deg,${rarity.a},${rarity.b});-webkit-background-clip:text;background-clip:text;color:transparent;text-shadow:0 0 10px ${rarity.a}33">${rarity.name}</b><div class="pet-prob-track" aria-label="${rarity.name} ${value}%" style="background:linear-gradient(90deg,#171c30,#252b43)"><span style="width:${Math.max(0, Math.min(100, value))}%;--prob-a:${rarity.a};--prob-b:${rarity.b};background:linear-gradient(90deg,${rarity.a},${rarity.b});box-shadow:0 0 8px ${rarity.a}66"></span></div><strong style="text-align:right">${value}%</strong></div>`;
    }).join('');
  }

  function dicePairAllowed(da, db) {
    if (!da || !db) return false;
    const x = Number(da.den) || 0;
    const y = Number(db.den) || 0;
    if (x <= 0 || y <= 0) return false;
    return Math.max(x, y) / Math.min(x, y) <= 1000;
  }

  function dicePairTier(da, db) {
    if (!dicePairAllowed(da, db)) return 0;
    return petTierFromDen((Number(da.den) || 0) + (Number(db.den) || 0));
  }

  function refreshPetDiceSelects() {
    const S = getState();
    const a = documentRef.getElementById('petDiceSlotA');
    const b = documentRef.getElementById('petDiceSlotB');
    if (!a || !b) return;
    const all = D.filter(die => unlockedDiceCount(S, die.id) >= 1).sort((x, y) => x.den - y.den);
    const oldA = a.value;
    const oldB = b.value;
    const optionsFor = otherId => all.filter(die => {
      if (!otherId) return true;
      if (die.id === otherId) return unlockedDiceCount(S, die.id) >= 2;
      return unlockedDiceCount(S, die.id) >= 1 && dicePairAllowed(die, getDiceById(otherId));
    });
    const make = (items, placeholder) => '<option value="">' + placeholder + '</option>' + items.map(die => `<option value="${die.id}">${die.name}（1/${die.den.toLocaleString('en-US')}）×${unlockedDiceCount(S, die.id)} 可用</option>`).join('');
    const listA = optionsFor(oldB);
    const listB = optionsFor(oldA);
    a.innerHTML = make(listA, '選擇骰子');
    b.innerHTML = make(listB, '選擇骰子');
    if (listA.some(die => die.id === oldA)) a.value = oldA;
    if (listB.some(die => die.id === oldB)) b.value = oldB;
  }

  function updatePetDicePreview() {
    const S = getState();
    const a = documentRef.getElementById('petDiceSlotA');
    const b = documentRef.getElementById('petDiceSlotB');
    const idA = a?.value;
    const idB = b?.value;
    const da = getDiceById(idA);
    const db = getDiceById(idB);
    const same = !!(da && db && idA === idB);
    const countA = unlockedDiceCount(S, idA);
    const countB = unlockedDiceCount(S, idB);
    const button = documentRef.getElementById('petDiceCraftBtn');
    for (const [die, artId, infoId] of [[da, 'petDiceArtA', 'petDiceInfoA'], [db, 'petDiceArtB', 'petDiceInfoB']]) {
      documentRef.getElementById(artId).textContent = die ? (die.icon || '🎲') : '🎲';
      documentRef.getElementById(infoId).textContent = die ? `${die.name} · 1/${Number(die.den).toLocaleString('en-US')} · 持有 ${Number(S.bag[die.id]) || 0} 顆` : '尚未選擇';
    }
    const ratioOK = dicePairAllowed(da, db);
    const enough = same ? countA >= 2 : (countA >= 1 && countB >= 1);
    const petFull = (Array.isArray(S.pets) ? S.pets.length : 0) >= 20;
    const valid = !!(da && db && ratioOK && enough && !petFull);
    // Keep invalid selections clickable so craftPetFromDice can explain the exact reason.
    // Disable only while a server transaction is in flight.
    button.disabled = petFusionBusy;
    button.setAttribute('aria-disabled', String(petFusionBusy));
    const tier = valid ? dicePairTier(da, db) : 0;
    renderPetChance(tier);
    const info = documentRef.getElementById('petDiceCraftInfo');
    const wa = da?.weather && PET_MUTATIONS[da.weather] ? da.weather : null;
    const wb = db?.weather && PET_MUTATIONS[db.weather] ? db.weather : null;
    const weatherInfo = !wa && !wb ? '天氣變異：0%'
      : (wa && wb && wa === wb ? `${PET_MUTATIONS[wa].name}：80%`
        : wa && wb && wa !== wb ? `${PET_MUTATIONS[wa].name}：40%、${PET_MUTATIONS[wb].name}：40%`
          : `${PET_MUTATIONS[wa || wb].name}：40%`);
    info.textContent = petFull ? '寵物背包已滿（20/20），請先出售寵物才能繼續合成。'
      : (da && db && !ratioOK ? '兩顆骰子的機率分母比例不可超過 1,000 倍。'
        : (valid ? `已放入「${da.name}」＋「${db.name}」。合成區間依兩顆骰子的分母相加計算（${(Number(da.den) + Number(db.den)).toLocaleString('en-US')}）。${same ? '合成會消耗同種骰子 2 顆。' : '合成會各消耗 1 顆骰子。'}｜${weatherInfo}；黃金、鑽石、彩虹等外觀變異仍會另外獨立判定。`
          : (da && db && ratioOK && !enough ? '未鎖定骰子數量不足，請先解除星號。' : '請選擇兩顆骰子，且確認持有數量足夠。')));
  }

  function onPetDiceSelectionChange(changed) {
    const a = documentRef.getElementById('petDiceSlotA');
    const b = documentRef.getElementById('petDiceSlotB');
    if (changed === 'a' && a.value && b.value && !dicePairAllowed(getDiceById(a.value), getDiceById(b.value))) b.value = '';
    if (changed === 'b' && a.value && b.value && !dicePairAllowed(getDiceById(a.value), getDiceById(b.value))) a.value = '';
    refreshPetDiceSelects();
    updatePetDicePreview();
  }

  async function craftPetFromDice() {
    const S = getState();
    if (petFusionBusy) return;
    const retryingPendingFusion = !!pendingPetFusionRequest;
    if (!getCurrentUser()) {
      openAuth();
      toast('請先登入帳號才能合成寵物');
      return;
    }
    if (!retryingPendingFusion && (S.pets || []).length >= 20) {
      toast('寵物背包已滿（20/20），請先出售寵物');
      return;
    }
    let idA = documentRef.getElementById('petDiceSlotA').value;
    let idB = documentRef.getElementById('petDiceSlotB').value;
    if (retryingPendingFusion) {
      idA = pendingPetFusionRequest.diceIdA;
      idB = pendingPetFusionRequest.diceIdB;
    }
    const da = getDiceById(idA);
    const db = getDiceById(idB);
    const same = idA === idB;
    const countA = unlockedDiceCount(S, idA);
    const countB = unlockedDiceCount(S, idB);
    if (!da || !db || !dicePairAllowed(da, db) || (!retryingPendingFusion && (same ? countA < 2 : (countA < 1 || countB < 1)))) {
      toast('骰子種類、未鎖定持有數量或 1,000 倍比例限制不符合');
      return;
    }
    const tier = dicePairTier(da, db);
    const { rates, appliedPercent, requestedPercent, donorKey } = fusionAdjustedTierRates(tier);
    const preview = PET_RARITIES.map(rarity => `${rarity.name} ${Number((rates[rarity.id] || 0).toFixed(4))}%`).join('、');
    const wa = da.weather && PET_MUTATIONS[da.weather] ? da.weather : null;
    const wb = db.weather && PET_MUTATIONS[db.weather] ? db.weather : null;
    const weatherInfo = !wa && !wb ? '天氣變異：0%'
      : (wa && wb && wa === wb ? `${PET_MUTATIONS[wa].name}：80%`
        : wa && wb && wa !== wb ? `${PET_MUTATIONS[wa].name}：40%、${PET_MUTATIONS[wb].name}：40%`
          : `${PET_MUTATIONS[wa || wb].name}：40%`);
    const denSum = Number(da.den) + Number(db.den);
    const fusionLuckInfo = requestedPercent > 0 ? `\n融合運氣：要求 +${requestedPercent}%、實際 +${Number(appliedPercent.toFixed(2))}%，由${donorKey || '其他品質'}扣除。` : '';
    if (!retryingPendingFusion && !confirmAction(`確定消耗「${da.name}」＋「${db.name}」合成寵物？\n兩顆骰子分母相加：${denSum.toLocaleString('en-US')}\n合成品質機率：${preview}${fusionLuckInfo}\n${weatherInfo}\n黃金、鑽石、彩虹等外觀變異另外獨立判定，可與天氣變異同時取得。\n此操作會消耗${same ? '同種骰子 2 顆' : '兩種骰子各 1 顆'}。`)) return;
    if (!retryingPendingFusion && (same ? unlockedDiceCount(S, idA) < 2 : (unlockedDiceCount(S, idA) < 1 || unlockedDiceCount(S, idB) < 1))) {
      toast('未鎖定骰子數量不足，請先解除星號');
      refreshPetDiceSelects();
      updatePetDicePreview();
      return;
    }
    if (typeof performPetFusion !== 'function') {
      toast('伺服器合成服務尚未設定，請稍後再試');
      return;
    }

    petFusionBusy = true;
    const craftButton = documentRef.getElementById('petDiceCraftBtn');
    const originalLabel = craftButton?.textContent || '合成寵物';
    if (craftButton) {
      craftButton.disabled = true;
      craftButton.textContent = '合成中…';
    }
    if (!pendingPetFusionRequest) {
      pendingPetFusionRequest = {
        requestId: globalThis.crypto?.randomUUID?.()
          || ('fusion-' + Date.now().toString(36) + '-' + Math.random().toString(36).slice(2)),
        diceIdA: idA,
        diceIdB: idB
      };
    }
    try {
      const result = await performPetFusion({
        diceIdA: idA,
        diceIdB: idB,
        requestId: pendingPetFusionRequest.requestId
      });
      if (!result?.success || !result.pet?.id) throw new Error('伺服器沒有回傳有效的合成結果');
      pendingPetFusionRequest = null;
      const pet = result.pet;
      const rarity = result.rarity;
      const definition = petById(pet.id);
      render();
      renderPetsPage();
      renderPetCodex();
      refreshPetDiceSelects();
      updatePetDicePreview();
      if (result.auto_sold === true || pet.autoSold === true) {
        showPetAutoSellNotice?.(petRarity(rarity).name, definition?.name || '寵物');
      }
      toast(result.auto_sold === true || pet.autoSold === true
        ? `合成成功：${definition?.name || '寵物'}（${petRarity(rarity).name}），已自動出售`
        : `合成成功：${definition?.name || '寵物'}（${petRarity(rarity).name}）`);
      // The confirmed result is shown immediately; authoritative inventory hydration
      // completes in the background and then refreshes the pet views.
      // Rare-result broadcasts are cosmetic; never hold the fusion lock open for network delivery.
      void Promise.resolve(recordPetFusion(
        { ...da, name: same ? da.name : da.name + ' + ' + db.name, den: denSum },
        pet,
        rarity
      )).catch(error => console.debug('Pet fusion announcement unavailable', error));
    } catch (error) {
      if (error?.code) pendingPetFusionRequest = null;
      toast(error?.message || '合成失敗，請重試；若交易已完成會自動沿用同一筆結果');
    } finally {
      petFusionBusy = false;
      if (craftButton) {
        craftButton.disabled = false;
        craftButton.textContent = originalLabel;
      }
      updatePetDicePreview();
    }
  }

  let petSystemUISetup = false;
  function setupPetSystemUI() {
    if (petSystemUISetup) return false;
    documentRef.getElementById('petLockModeBtn')?.addEventListener('click', () => {
      petLockMode = !petLockMode;
      const button = documentRef.getElementById('petLockModeBtn');
      if (button) {
        button.textContent = petLockMode ? '解除鎖定' : '鎖定';
        button.classList.toggle('active', petLockMode);
        button.setAttribute('aria-pressed', String(petLockMode));
      }
      toast(petLockMode ? '已開啟寵物鎖定模式，點擊寵物卡片切換鎖定' : '已關閉寵物鎖定模式');
    });
    documentRef.getElementById('buyEventEggBtn')?.addEventListener('click', () => {
      const S = getState();
      if (!getCurrentUser()) { openAuth(); toast('請先登入帳號'); return; }
      const pets = Array.isArray(S.pets) ? S.pets : [];
      const eggs = Math.max(0, Math.floor(Number(S.eventEggs) || 0)) + Math.max(0, Math.floor(Number(S.purchasedEventEggs) || 0));
      if (pets.length + eggs >= 20) { toast('寵物背包已滿，請先整理背包'); return; }
      if ((Number(S.giftCoins) || 0) < 10) { toast('禮物幣不足，需要 10 枚'); return; }
      S.giftCoins = Math.max(0, Number(S.giftCoins) || 0) - 10;
      S.purchasedEventEggs = Math.max(0, Number(S.purchasedEventEggs) || 0) + 1;
      save();
      renderPetsPage();
      toast('購買成功！獲得 1 顆節日蛋');
    });
    async function openEventEgg() {
      if (eventEggBusy) return;
      eventEggBusy = true;
      try {
        const S = getState();
        const ownedPets = Array.isArray(S.pets) ? S.pets : (S.pets = []);
        const grantedEggs = Math.max(0, Math.floor(Number(S.eventEggs) || 0));
        const purchasedEggs = Math.max(0, Math.floor(Number(S.purchasedEventEggs) || 0));
        const eggs = grantedEggs + purchasedEggs;
        if (!getCurrentUser()) { openAuth(); toast('請先登入帳號'); return; }
        if (eggs < 1) { toast('目前沒有節日蛋'); return; }
        if (ownedPets.length + eggs > 20) { toast('寵物背包容量異常，請先整理背包'); return; }
        const totalWeight = EVENT_PETS.reduce((sum, pet) => sum + Number(pet.odds || 0), 0);
        let roll = Math.random() * totalWeight;
        let definition = EVENT_PETS[EVENT_PETS.length - 1];
        for (const pet of EVENT_PETS) { roll -= Number(pet.odds || 0); if (roll < 0) { definition = pet; break; } }
        if (purchasedEggs > 0) S.purchasedEventEggs = purchasedEggs - 1;
        else {
          S.eventEggs = grantedEggs - 1;
          S.adminGrantApplied = S.adminGrantApplied || {};
          S.adminGrantApplied.event_egg = Math.max(0, Number(S.adminGrantApplied.event_egg) || 0) + 1;
        }
        const hatchedPet = {
          uid: 'pet-' + Date.now().toString(36) + '-' + Math.random().toString(36).slice(2, 8),
          id: definition.id,
          sourceTier: 'event_egg',
          source: 'event_egg',
          variant: rollPetVariant(),
          createdAt: new Date().toISOString(),
          kg: rollPetWeightKg()
        };
        ownedPets.push(hatchedPet);
        S.petDiscovered = S.petDiscovered || {};
        S.petDiscovered[definition.id] = true;
        save();

        let autoSale = null;
        let autoSaleError = null;
        const shouldAutoSell = !!S.petAutoSellRarities?.[definition.rarity]
          && definition.rarity !== 'secret' && definition.rarity !== 'eternal';
        if (shouldAutoSell && typeof performPetAutoSell === 'function') {
          try {
            autoSale = await performPetAutoSell(hatchedPet.uid);
            if (!autoSale?.success || Number(autoSale.sold_count) !== 1) {
              throw new Error('伺服器沒有確認自動出售結果');
            }
          } catch (error) {
            autoSaleError = error;
            console.error('Event egg auto-sale failed; keeping the hatched pet', error);
          }
        }

        render();
        renderPetsPage();
        renderPetCodex();
        const reveal = documentRef.createElement('div');
        reveal.className = 'event-egg-reveal';
        reveal.setAttribute('role', 'status');
        const revealCard = documentRef.createElement('div');
        revealCard.className = 'event-egg-reveal-card';
        const eggIcon = documentRef.createElement('div');
        eggIcon.className = 'event-egg-reveal-egg';
        eggIcon.textContent = '🥚';
        const title = documentRef.createElement('strong');
        title.textContent = '節日蛋孵化成功！';
        const petIcon = documentRef.createElement('div');
        petIcon.className = 'event-egg-reveal-pet';
        petIcon.textContent = definition.icon || '🐾';
        const petName = documentRef.createElement('b');
        petName.textContent = definition.name || '未知寵物';
        const rarity = documentRef.createElement('small');
        const rarityNames = {common:'普通',rare:'稀有',legendary:'傳奇',mythic:'神話',secret:'秘密'};
        rarity.textContent = (rarityNames[definition.rarity] || '限定寵物') + (autoSale ? ' · 已自動出售' : '');
        revealCard.append(eggIcon, title, petIcon, petName, rarity);
        reveal.appendChild(revealCard);
        documentRef.body.appendChild(reveal);
        setTimeout(() => reveal.remove(), 2600);
        if (autoSale) {
          toast('節日蛋孵化成功：' + definition.name + '，已自動出售並獲得 +' + Math.max(0, Number(autoSale.coins_added) || 0).toLocaleString('en-US') + '$');
        } else if (autoSaleError) {
          toast('自動出售未完成，寵物已保留在背包，請稍後再試');
        } else {
          toast('節日蛋孵化成功：' + definition.name);
        }
      } finally {
        eventEggBusy = false;
      }
    }
    documentRef.getElementById('petSortMode')?.addEventListener('change', event => {
      petSortMode = event.target.value;
      renderPetsPage();
    });
    documentRef.getElementById('petAutoEquipBestBtn')?.addEventListener('click', () => {
      const S = getState();
      const best = [...(Array.isArray(S.pets) ? S.pets : [])].sort((a, b) => {
        const incomeDiff = petIncomePerSecond(b) - petIncomePerSecond(a);
        if (incomeDiff) return incomeDiff;
        const weightDiff = (Number(b.kg) || 0) - (Number(a.kg) || 0);
        if (weightDiff) return weightDiff;
        return String(a.uid).localeCompare(String(b.uid));
      }).slice(0, 3);
      S.equippedPetUids = best.map(pet => pet.uid);
      save();
      renderPetsPage();
      toast(best.length ? `已自動裝備收益最高的 ${best.length} 隻寵物` : '目前沒有可裝備的寵物');
    });
    // The inventory grid is replaced on every pet render, so keep egg clicks on document.
    documentRef.addEventListener('click', event => {
      const eggSlot = event.target?.closest?.('#petInventoryGrid [data-event-egg-open]');
      if (!eggSlot) return;
      event.preventDefault();
      event.stopPropagation();
      void openEventEgg();
    });
    documentRef.getElementById('petInventoryGrid')?.addEventListener('click', event => {
      const skillTrigger = event.target.closest('[data-pet-skill-open]');
      if (skillTrigger) { event.preventDefault(); showPetSkillDetails(skillTrigger.dataset.petSkillOpen); return; }
      const lockButton = event.target.closest('[data-pet-lock-toggle]');
      if (lockButton) {
        event.preventDefault();
        event.stopPropagation();
        if (!petLockMode) { toast('請先開啟鎖定模式'); return; }
        const S = getState();
        const pet = (S.pets || []).find(item => String(item.uid) === String(lockButton.dataset.petLockToggle));
        if (!pet) return;
        pet.locked = pet.locked !== true;
        save();
        renderPetsPage();
        toast(pet.locked ? '寵物已鎖定，無法出售或交易' : '已解除寵物鎖定');
        return;
      }
      const petCard = event.target.closest('.pet-card');
      if (petLockMode && petCard && !event.target.closest('button')) {
        const S = getState();
        const uid = petCard.querySelector('[data-pet-equip]')?.dataset.petEquip;
        const pet = (S.pets || []).find(item => String(item.uid) === String(uid));
        if (!pet) return;
        pet.locked = pet.locked !== true;
        save();
        renderPetsPage();
        toast(pet.locked ? '寵物已鎖定，無法出售或交易' : '已解除寵物鎖定');
        return;
      }
      const secretDailyButton = event.target.closest('[data-pet-secret-daily-claim]');
      if (secretDailyButton) { useSecretDailySkill(secretDailyButton.dataset.petSecretDailyClaim); return; }
      const dailyClaimButton = event.target.closest('[data-pet-daily-claim]');
      if (dailyClaimButton) { useEternalDailySkill(dailyClaimButton.dataset.petDailyClaim); return; }
      const skillButton = event.target.closest('[data-pet-skill-use]');
      if (skillButton) {
        usePetSkillS3(skillButton.dataset.petSkillUse);
        return;
      }
      const button = event.target.closest('[data-pet-equip]');
      if (!button) return;
      const S = getState();
      const uid = button.dataset.petEquip;
      S.equippedPetUids = Array.isArray(S.equippedPetUids) ? S.equippedPetUids : [];
      if (S.equippedPetUids.includes(uid)) {
        S.equippedPetUids = S.equippedPetUids.filter(value => value !== uid);
        toast('已卸下寵物');
      } else {
        if (S.equippedPetUids.length >= 3) {
          toast('最多只能裝備 3 隻寵物');
          return;
        }
        if (!S.pets.some(pet => pet.uid === uid)) return;
        S.equippedPetUids.push(uid);
        toast('已裝備寵物');
      }
      save();
      renderPetsPage();
    });
    documentRef.getElementById('petDiceSlotA')?.addEventListener('change', () => onPetDiceSelectionChange('a'));
    documentRef.getElementById('petDiceSlotB')?.addEventListener('change', () => onPetDiceSelectionChange('b'));
    // Delegate from the stable document: the fusion view can recreate its button during renders.
    // A direct listener on the old button is lost when that DOM node is replaced.
    documentRef.addEventListener('click', event => {
      const craftButton = event.target?.closest?.('#petDiceCraftBtn');
      if (!craftButton || craftButton.disabled) return;
      event.preventDefault();
      void craftPetFromDice();
    });
    startPetSkillProgressTicker();
    petSystemUISetup = true;
    return true;
  }

  return {
    fusionAdjustedTierRates,
    equippedPetHas,
    applyPetSkillDailyReset,
    applyPetRollSkills,
    applyPetLoginSkill,
    usePetSkillS3,
    useSecretDailySkill,
    useEternalDailySkill,
    petBonusTotals,
    populateAdminPetSelects,
    petById,
    petRarity,
    petArt,
    petTierFromDen,
    weightedPetRarity,
    ensurePetData,
    petMutationForDice,
    petMutationLabel,
    formatPetMutationTags,
    rollPetWeightKg,
    petWeightSkillMultiplier,
    addPet,
    applyPetAutoSell,
    ownedPetName,
    renderPetsPage,
    renderPetCodex,
    renderPetChance,
    dicePairAllowed,
    dicePairTier,
    refreshPetDiceSelects,
    updatePetDicePreview,
    onPetDiceSelectionChange,
    craftPetFromDice,
    setupPetSystemUI
  };
}
