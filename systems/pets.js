/** Pet gameplay, inventory, fusion preview, and pet-related skill calculations. */
import { resolveSecretLoginReward, resolveSecretRollRewards, resolveSecretSpeedSkill, taipeiDateKey } from './secret-pet-skills.js?v=20261122-secret-skill-swap-v1';

/** Build codex entries while excluding retired pets for every player, including previous owners. */
import { EVENT_PETS, PET_BASE_INCOME } from '../data/pets.js?v=20261206-t0218-fusion-30-zones';
import { getPetFusionPetOdds, rollPetFusionPet } from '../data/pet-fusion.js?v=20261206-t0218-fusion-30-zones';
/** Compare pet UIDs consistently across DOM strings and legacy saved values. */
export function isPetEquipped(state, uid) {
  const targetUid = String(uid ?? '');
  if (!targetUid) return false;
  return Array.isArray(state?.equippedPetUids)
    && state.equippedPetUids.some(value => String(value ?? '') === targetUid);
}

/** Toggle one owned pet while normalizing stale/legacy UID values and enforcing the slot cap. */
export function togglePetEquipment(state, uid, maxEquipped = 3) {
  const targetUid = String(uid ?? '');
  const pets = Array.isArray(state?.pets) ? state.pets : [];
  if (!targetUid || !pets.some(pet => String(pet?.uid ?? '') === targetUid)) {
    return { changed: false, equipped: false, reason: 'not_owned' };
  }
  const ownedUids = new Set(pets.map(pet => String(pet?.uid ?? '')).filter(Boolean));
  const equipped = [...new Set(
    (Array.isArray(state.equippedPetUids) ? state.equippedPetUids : [])
      .map(value => String(value ?? ''))
      .filter(value => value && ownedUids.has(value))
  )];
  const currentIndex = equipped.indexOf(targetUid);
  if (currentIndex >= 0) {
    equipped.splice(currentIndex, 1);
    state.equippedPetUids = equipped;
    return { changed: true, equipped: false, reason: null };
  }
  if (equipped.length >= Math.max(0, Math.floor(Number(maxEquipped) || 0))) {
    state.equippedPetUids = equipped;
    return { changed: false, equipped: false, reason: 'limit' };
  }
  equipped.push(targetUid);
  state.equippedPetUids = equipped;
  return { changed: true, equipped: true, reason: null };
}
export function getPetCodexEntries(petDefinitions = [], discoveredIds = []) {
  const discovered = new Set(Array.isArray(discoveredIds) ? discoveredIds : []);
  const emberDragonVariants = new Set(['guild_rarest_gold_a', 'guild_rarest_diamond_a']);
  if (['guild_rarest_a', ...emberDragonVariants].some(id => discovered.has(id))) discovered.add('guild_rarest_a');
  const definitions = Array.isArray(petDefinitions) ? petDefinitions : [];
  const knownIds = new Set(definitions.map(pet => pet?.id).filter(Boolean));
  const rarityOrder = ['common', 'rare', 'legendary', 'mythic', 'secret'];
  return [...definitions, ...EVENT_PETS.filter(pet => !knownIds.has(pet.id))]
    .filter(pet => pet && pet.unobtainable !== true && !emberDragonVariants.has(pet.id))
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
import { petWeightSkillMultiplier } from './pet-skills.js';
import { unlockedDiceCount, consumeUnlockedDice } from './dice-locks.js';

const PET_SKILL_DAY_MS = 24 * 60 * 60 * 1000;
const PET_SKILL_HALF_DAY_MS = 12 * 60 * 60 * 1000;
const PET_SKILL_TEN_MINUTES_MS = 10 * 60 * 1000;
const PET_SKILL_THOUSAND_ROLLS = 1000;
const PET_SKILL_DAILY_CAP = 100_000_000;

function clampPetSkillProgress(value, min, max) {
  return Math.min(max, Math.max(min, Number(value) || 0));
}

function formatPetSkillRemaining(milliseconds) {
  const seconds = Math.max(0, Math.ceil(milliseconds / 1000));
  const hours = Math.floor(seconds / 3600);
  const minutes = Math.floor((seconds % 3600) / 60);
  const remainingSeconds = seconds % 60;
  if (hours > 0) return hours + ' 小時 ' + minutes + ' 分';
  if (minutes > 0) return minutes + ' 分 ' + remainingSeconds + ' 秒';
  return remainingSeconds + ' 秒';
}

function petSkillCooldownProgress(lastUsedAt, duration, now) {
  const last = Math.max(0, Number(lastUsedAt) || 0);
  if (!last) return { percent: 100, ready: true, remaining: 0, detail: '已就緒，可使用' };
  const elapsed = clampPetSkillProgress(now - last, 0, duration);
  const remaining = Math.max(0, duration - elapsed);
  return {
    percent: elapsed / duration * 100,
    ready: remaining <= 0,
    remaining,
    detail: remaining > 0 ? '剩餘 ' + formatPetSkillRemaining(remaining) : '已就緒，可使用'
  };
}

/** Display-only progress for timed and roll-based pet skills. */
export function getPetSkillProgress(petId, state = {}, now = Date.now(), localLastUse = 0) {
  if (petId === 's1') {
    const progress = petSkillCooldownProgress(state.petSkillSecretDailyLastClaimAt, PET_SKILL_DAY_MS, now);
    return { title: '幸運藥水 III', status: progress.ready ? '可領取' : '冷卻中', ...progress };
  }
  if (petId === 'eternal_starwish_deer') {
    const progress = petSkillCooldownProgress(state.petSkillEternalLastClaimAt, PET_SKILL_DAY_MS, now);
    return { title: '每日隨機藥水', status: progress.ready ? '可領取' : '冷卻中', ...progress };
  }
  if (petId === 's3') {
    const skill = state.petSkillSpeed || {};
    const last = Math.max(Number(skill.activatedAt) || 0, Number(localLastUse) || 0);
    const cooldownUntil = Math.max(Number(skill.cooldownUntil) || 0, last + PET_SKILL_HALF_DAY_MS);
    const expiresAt = Number(skill.expiresAt) || 0;
    if (expiresAt > now) {
      const remaining = expiresAt - now;
      return {
        title: '速度 +100%',
        status: '技能生效中',
        percent: clampPetSkillProgress(remaining / PET_SKILL_TEN_MINUTES_MS * 100, 0, 100),
        ready: false,
        remaining,
        detail: '效果剩餘 ' + formatPetSkillRemaining(remaining)
      };
    }
    const progress = petSkillCooldownProgress(
      cooldownUntil > now ? cooldownUntil - PET_SKILL_HALF_DAY_MS : 0,
      PET_SKILL_HALF_DAY_MS,
      now
    );
    return { title: '速度 +100%', status: progress.ready ? '可啟動' : '冷卻中', ...progress };
  }
  if (petId === 's6' || petId === 'm1') {
    const requiredBonus = petId === 's6' ? 500 : 100;
    const chargeReady = Number(state.petSkillLuckCharges) > 0
      && (Number(state.petSkillLuckBonus) || 100) === requiredBonus;
    const currentRolls = Math.max(0, Math.floor(Number(state.rolls) || 0));
    const progressRolls = currentRolls % PET_SKILL_THOUSAND_ROLLS;
    const remainingRolls = chargeReady ? 0 : PET_SKILL_THOUSAND_ROLLS - progressRolls;
    return {
      title: '千抽幸運加成',
      status: chargeReady ? '已充能' : '累積中',
      percent: chargeReady ? 100 : progressRolls / PET_SKILL_THOUSAND_ROLLS * 100,
      ready: chargeReady,
      remaining: remainingRolls,
      detail: chargeReady
        ? '下一抽生效：幸運 +' + requiredBonus + '%'
        : '已累積 ' + progressRolls.toLocaleString('en-US') + ' / 1,000 抽，還差 ' + remainingRolls.toLocaleString('en-US') + ' 抽'
    };
  }
  if (petId === 's4' || petId === 's5') {
    const daily = state.petSkillDaily || {};
    const today = taipeiDateKey(new Date(now));
    const amount = daily.date === today
      ? clampPetSkillProgress(daily[petId], 0, PET_SKILL_DAILY_CAP)
      : 0;
    return {
      title: '每日金幣上限',
      status: amount >= PET_SKILL_DAILY_CAP ? '今日已達上限' : '今日累積',
      percent: amount / PET_SKILL_DAILY_CAP * 100,
      ready: amount >= PET_SKILL_DAILY_CAP,
      current: amount,
      target: PET_SKILL_DAILY_CAP,
      detail: '今日已獲得 ' + amount.toLocaleString('en-US') + ' / 100,000,000 元'
    };
  }
  if (petId === 's2') {
    const streak = clampPetSkillProgress(state.petSkillLogin?.streak, 0, 30);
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
/** Relative weight uplift per rarity at a +100% fusion-luck setting. */
export const FUSION_LUCK_RARITY_WEIGHTS = Object.freeze({
  common: 0.01,
  rare: 0.05,
  legendary: 0.10,
  mythic: 0.20,
  secret: 0.50,
  eternal: 2.00
});

/** Apply rarity-weighted fusion luck, then normalize all rarity odds to 100%. */
export function applyFusionLuckToRates(rates, bonusPercent = 0) {
  const rawPercent = Number(bonusPercent);
  const requestedPercent = Number.isFinite(rawPercent)
    ? Math.min(100, Math.max(0, rawPercent))
    : 0;
  const baseRates = Object.fromEntries(Object.entries(rates || {}).map(([key, value]) => {
    const rawRate = Number(value);
    return [key, Number.isFinite(rawRate) ? Math.max(0, rawRate) : 0];
  }));
  if (requestedPercent === 0) {
    return { rates: baseRates, appliedPercent: 0, requestedPercent: 0, donorKey: null, deductedPercent: 0 };
  }
  const weighted = Object.fromEntries(Object.entries(baseRates).map(([key, baseRate]) => {
    const rarityWeight = FUSION_LUCK_RARITY_WEIGHTS[key] || 0;
    return [key, baseRate * (1 + requestedPercent / 100 * rarityWeight)];
  }));
  const totalWeight = Object.values(weighted).reduce((sum, value) => sum + value, 0);
  const adjusted = totalWeight > 0
    ? Object.fromEntries(Object.entries(weighted).map(([key, value]) => [key, value / totalWeight * 100]))
    : weighted;
  return {
    rates: adjusted,
    appliedPercent: requestedPercent,
    requestedPercent,
    donorKey: null,
    deductedPercent: 0
  };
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
  const fallbackVariant = pet.id === 'guild_rarest_gold_a' ? 'golden' : pet.id === 'guild_rarest_diamond_a' ? 'diamond' : null;
  const variants = Array.isArray(pet.variants) ? pet.variants : (Array.isArray(pet.variant) ? pet.variant : [pet.variant || fallbackVariant]);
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
  supabaseClient,
  flushCloudSave = async () => true,
  adoptServerRoll = () => false,
  recordPetFusion,
  showPetAutoSellNotice,
  performPetAutoSell = null,
  documentRef,
  confirmAction,
  getFusionLuckBoost = () => null,
  performPetFusion = null,
  loadPetFusionHistory = null,
  localStorageRef = globalThis.localStorage
}) {
  let petSortMode = 'rarity-desc';
  let petLockMode = false;
  let petFusionBusy = false;
  let eventEggBusy = false;
  let pendingPetFusionRequest = null;

  function pendingPetFusionStorageKey(userId) {
    return 'dice-realm:pending-pet-fusion:' + userId;
  }
  function makePetFusionRequestId() {
    return globalThis.crypto?.randomUUID?.()
      || 'xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx'.replace(/[xy]/g, char => {
        const value = Math.floor(Math.random() * 16);
        return (char === 'x' ? value : (value & 3) | 8).toString(16);
      });
  }
  function readPendingPetFusionRequest(userId) {
    try {
      const raw = localStorageRef?.getItem(pendingPetFusionStorageKey(userId));
      const value = raw ? JSON.parse(raw) : null;
      if (value?.userId === userId
        && /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(value.requestId || '')
        && typeof value.diceIdA === 'string' && typeof value.diceIdB === 'string') return value;
    } catch {}
    return null;
  }
  function persistPendingPetFusionRequest(request) {
    if (!request?.userId || !request?.requestId) return;
    try { localStorageRef?.setItem(pendingPetFusionStorageKey(request.userId), JSON.stringify(request)); } catch {}
  }
  function clearPendingPetFusionRequest(userId, requestId) {
    const key = pendingPetFusionStorageKey(userId);
    try {
      const stored = readPendingPetFusionRequest(userId);
      if (!requestId || stored?.requestId === requestId) localStorageRef?.removeItem(key);
    } catch {}
  }

  function eventEggRequestStorageKey(action, userId) {
    return 'dice-realm:pending-event-egg:' + action + ':' + userId;
  }
  function getPendingEventEggRequestId(action, userId) {
    const key = eventEggRequestStorageKey(action, userId);
    try {
      const existing = localStorageRef?.getItem(key);
      if (typeof existing === 'string' && /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(existing)) return existing;
    } catch {}
    const requestId = globalThis.crypto?.randomUUID?.()
      || 'xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx'.replace(/[xy]/g, char => {
        const value = Math.floor(Math.random() * 16);
        return (char === 'x' ? value : (value & 3) | 8).toString(16);
      });
    try { localStorageRef?.setItem(key, requestId); } catch {}
    return requestId;
  }
  function clearPendingEventEggRequestId(action, userId, requestId) {
    const key = eventEggRequestStorageKey(action, userId);
    try {
      if (localStorageRef?.getItem(key) === requestId) localStorageRef.removeItem(key);
    } catch {}
  }
  let petSkillProgressTimer = null;
  let petFusionHistoryCache = null;
  let petFusionHistoryUserId = null;
  let petFusionHistoryRequest = null;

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
    return (S.pets || []).some(pet => pet.id === id && isPetEquipped(S, pet.uid));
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
    for (const item of owned) {
      if (!isPetEquipped(S, item.uid)) continue;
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

  async function togglePetLock(uid) {
    const S = getState();
    const pet = (S.pets || []).find(item => String(item.uid) === String(uid));
    if (!pet) return false;
    const nextLocked = pet.locked !== true;
    const user = getCurrentUser?.();
    try {
      if (user) {
        if (!supabaseClient) throw new Error('雲端寵物服務暫時無法使用');
        const flushed = await flushCloudSave();
        if (flushed !== true) throw new Error('雲端存檔尚未同步完成，寵物沒有變更，請稍後重試');
        if (getCurrentUser?.()?.id !== user.id) throw new Error('登入帳號已切換，請重新操作');
        const { data, error } = await supabaseClient.rpc('set_owned_pet_locked', {
          p_pet_uid: String(uid),
          p_locked: nextLocked
        });
        if (error) throw error;
        if (!data?.ok || !data.save_data || !data.updated_at
          || await adoptServerRoll(data.save_data, data.updated_at) !== true) {
          throw new Error('伺服器未確認寵物鎖定結果');
        }
      } else {
        if (nextLocked) pet.locked = true;
        else delete pet.locked;
        save();
      }
      renderPetsPage();
      toast(nextLocked ? '寵物已鎖定，無法出售或交易' : '已解除寵物鎖定');
      return true;
    } catch (error) {
      console.error('Pet lock update failed', error);
      toast('寵物鎖定失敗：' + (error?.message || '請稍後重試'));
      return false;
    }
  }

  function populateAdminPetSelects() {
    const options = [...PETS, ...EVENT_PETS].filter(pet => !pet.unobtainable).map(pet => `<option value="${pet.id}">${pet.name}（${petRarity(pet.rarity).name}${pet.eventOnly ? '・聖誕限定' : ''}）</option>`).join('');
    for (const id of ['adminSinglePetId', 'adminAllPetId']) {
      const element = documentRef.getElementById(id);
      if (element && !element.options.length) element.innerHTML = options;
    }
  }

  function petArt(pet, small = false) {
    if (!pet) return '◈';
    const rarity = petRarity(pet.rarity);
    const isLionKing = pet.id === 'lion_king_mythic';
    const emberDragonIds = ['guild_rarest_a', 'guild_rarest_gold_a', 'guild_rarest_diamond_a'];
    const isEmberDragon = emberDragonIds.includes(pet.id);
    const emberDragonFilter = pet.id === 'guild_rarest_gold_a'
      ? 'sepia(1) saturate(1.8) hue-rotate(350deg) brightness(1.12) contrast(1.06)'
      : pet.id === 'guild_rarest_diamond_a'
        ? 'hue-rotate(165deg) saturate(1.5) brightness(1.16) contrast(1.08)'
        : 'none';
    const special = isEmberDragon ? '0 0 22px #ff7a32aa' : isLionKing ? '0 0 18px #f7c45b99'
      : pet.rarity === 'secret' ? '0 0 20px #ffffff88'
        : pet.rarity === 'mythic' ? '0 0 16px #ff334f88'
          : pet.rarity === 'legendary' ? '0 0 13px #ffc53377'
            : '0 0 9px ' + rarity.a + '66';
    const imageFit = isLionKing || isEmberDragon ? 'cover' : 'contain';
    const imagePosition = isLionKing ? '50% 40%' : 'center';
    const fallbackAttribute = isLionKing ? ' data-pet-fallback="lion-king"' : '';
    const src = isEmberDragon ? './assets/pets/ember-dragon.webp?v=20261208-ember-dragon-art-v2'
      : pet.id === 'eternal_dawn_guardian' ? './assets/pets/eternal-dawn-guardian.svg'
        : pet.id === 'eternal_starwish_deer' ? './assets/pets/eternal-starwish-deer.svg'
          : PET_IMAGE_ASSETS[pet.id];
    if (!src) return `<span role="img" aria-label="${pet.name}" title="${pet.name}" style="display:flex;align-items:center;justify-content:center;width:100%;height:100%;min-height:${small ? '72px' : '100px'};font-size:${small ? '42px' : '64px'};filter:drop-shadow(${special})">${pet.icon || '◈'}</span>`;
    return `<span role="img" aria-label="${pet.name}" title="${pet.name}" style="display:flex;align-items:center;justify-content:center;width:100%;height:100%;min-height:${small ? '72px' : '100px'};overflow:hidden;filter:drop-shadow(${special});user-select:none"><img src="${src}" alt="${pet.name}" loading="lazy"${fallbackAttribute} style="display:block;width:100%;height:${small ? '82px' : '120px'};object-fit:${imageFit};object-position:${imagePosition};filter:${emberDragonFilter};border-radius:8px;background:transparent"></span>`;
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
    const definition = rollPetFusionPet(tier, rarity) || randomPet(rarity);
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
    const state = getState();
    const ownedPet = (Array.isArray(state.pets) ? state.pets : []).find(item => String(item.uid) === String(uid));
    if (!ownedPet) { progressBox.hidden = true; return; }
    let localLastUse = 0;
    if (ownedPet.id === 's3') {
      const userId = getCurrentUser()?.id || 'guest';
      try { localLastUse = Number(localStorageRef?.getItem('diceRealmSecretPetS3:' + userId)) || 0; } catch {}
    }
    const progress = getPetSkillProgress(ownedPet.id, state, Date.now(), localLastUse);
    if (!progress) { progressBox.hidden = true; return; }
    const equipped = isPetEquipped(state, ownedPet.uid);
    let status = progress.status;
    let detail = progress.detail;
    if (!equipped && (ownedPet.id === 's1' || ownedPet.id === 'eternal_starwish_deer' || ownedPet.id === 's3')) {
      status = progress.ready ? '已就緒' : '冷卻中';
      detail += '；裝備後即可領取或啟動';
    } else if (!equipped && (ownedPet.id === 's6' || ownedPet.id === 'm1') && !progress.ready) {
      detail += '；需在下一個千抽節點前裝備，才能累積並觸發此技能加成';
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
  function renderPetFusionHistoryRows(rows) {
    const box = documentRef.getElementById('petFusionHistoryList');
    if (!box) return;
    if (!Array.isArray(rows) || !rows.length) {
      box.innerHTML = '<div class="empty">目前還沒有合成紀錄。</div>';
      return;
    }
    const rarityClasses = { common: 'rarity-common', rare: 'rarity-rare', legendary: 'rarity-legendary', mythic: 'rarity-mythic', secret: 'rarity-secret', eternal: 'rarity-eternal' };
    box.innerHTML = '<div class="pet-fusion-history-list">' + rows.slice(0, 10).map(row => {
      const rarity = petRarity(row.rarity);
      const rarityClass = rarityClasses[row.rarity] || 'rarity-common';
      const time = row.created_at ? new Date(row.created_at).toLocaleString('zh-TW', { hour12: false }) : '時間未知';
      const material = String(row.dice_name || '未知骰子');
      const weight = Math.max(0, Number(row.pet_kg) || 0);
      const autoSold = row.auto_sold === true ? ' · 已自動出售' : '';
      const variantNames = { golden: '黃金', diamond: '鑽石', rainbow: '彩虹' };
      const variant = variantNames[row.pet_variant] || '';
      const mutation = String(row.pet_mutation || '').replace(/[<>]/g, '');
      const extras = [variant, mutation].filter(Boolean).join(' · ');
      return '<article class="pet-fusion-history-item ' + rarityClass + '"><div class="fusion-history-heading"><span class="fusion-history-name ' + rarity.cls + '">' + escapeHTML(rarity.name) + ' · ' + escapeHTML(row.pet_name || '未知寵物') + '</span><time class="fusion-history-time">' + escapeHTML(time) + '</time></div><div class="fusion-history-meta">材料：' + escapeHTML(material) + ' · 寵物重量：' + format(weight) + ' kg' + (extras ? ' · ' + escapeHTML(extras) : '') + autoSold + '</div></article>';
    }).join('') + '</div>';
  }

  async function renderPetFusionHistory(force = false) {
    const box = documentRef.getElementById('petFusionHistoryList');
    if (!box) return;
    const user = getCurrentUser();
    if (!user?.id) {
      petFusionHistoryCache = null;
      petFusionHistoryUserId = null;
      box.innerHTML = '<div class="empty">登入後即可查看最近合成紀錄。</div>';
      return;
    }
    if (!force && petFusionHistoryCache && petFusionHistoryUserId === user.id) {
      renderPetFusionHistoryRows(petFusionHistoryCache);
      return;
    }
    if (petFusionHistoryRequest && petFusionHistoryUserId === user.id) return force ? petFusionHistoryRequest.then(() => renderPetFusionHistory(true)) : petFusionHistoryRequest;
    petFusionHistoryUserId = user.id;
    box.innerHTML = '<div class="empty">正在載入最近合成紀錄…</div>';
    petFusionHistoryRequest = (async () => {
      try {
        if (typeof loadPetFusionHistory !== 'function') throw new Error('合成紀錄服務尚未設定');
        const rows = await loadPetFusionHistory();
        if (getCurrentUser()?.id !== user.id) return;
        petFusionHistoryCache = Array.isArray(rows) ? rows.slice(0, 10) : [];
        renderPetFusionHistoryRows(petFusionHistoryCache);
      } catch (error) {
        console.warn('Pet fusion history unavailable', error);
        if (getCurrentUser()?.id === user.id) box.innerHTML = '<div class="empty">合成紀錄暫時無法載入，請稍後再試。</div>';
      } finally {
        petFusionHistoryRequest = null;
      }
    })();
    return petFusionHistoryRequest;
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
          const equipped = isPetEquipped(S, pet.uid);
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
    updatePetSkillDialogProgress();
    void renderPetFusionHistory();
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
      const codexArtPet = pet.id === 'guild_rarest_a' && owned.has('guild_rarest_diamond_a')
        ? { ...pet, id: 'guild_rarest_diamond_a' }
        : pet.id === 'guild_rarest_a' && owned.has('guild_rarest_gold_a')
          ? { ...pet, id: 'guild_rarest_gold_a' }
          : pet;
      return `<div class="pet-card ${discovered ? '' : 'undiscovered'}" style="--rarity-color:${rarity.a}"><div class="pet-art">${discovered ? petArt(codexArtPet, true) : '<span style="font-size:42px;color:#50566e">?</span>'}</div><div class="pet-name ${rarity.cls}">${discovered ? pet.name : '???'}</div><div class="pet-meta ${rarity.cls}">${discovered ? rarity.name : '尚未發現'}</div>${discovered && pet.skill ? `<div class="pet-skill-description">${escapeHTML(pet.skill)}</div>` : ''}</div>`;
    }).join('');
  }

  function renderPetChance(tier) {
    const rows = documentRef.getElementById('petChanceRows');
    const bar = documentRef.getElementById('petChanceBar');
    if (bar) bar.innerHTML = '';
    if (!rows) return;
    rows.className = 'pet-fusion-outcomes-shell';
    if (!tier) {
      rows.innerHTML = '<div class="empty">放入兩顆骰子後顯示可能融合結果。</div>';
      return;
    }
    const S = getState();
    const { rates, appliedPercent, requestedPercent } = fusionAdjustedTierRates(tier);
    const discovered = new Set([
      ...Object.entries(S.petDiscovered || {}).filter(([, value]) => Boolean(value)).map(([id]) => id),
      ...(Array.isArray(S.pets) ? S.pets.map(pet => pet?.id).filter(Boolean) : [])
    ]);
    const formatChance = value => {
      if (value >= 1) return Number(value.toFixed(2)).toString() + '%';
      if (value >= 0.01) return Number(value.toFixed(4)).toString() + '%';
      return Number(value.toPrecision(3)).toString() + '%';
    };
    const outcomes = getPetFusionPetOdds(tier, rates);
    const note = requestedPercent > 0
      ? `<div class="mini pet-fusion-luck-note">融合運氣 +${Number(appliedPercent.toFixed(2))}%</div>`
      : '';
    const outcomeMarkup = outcomes.map(pet => {
      const known = discovered.has(pet.id);
      const rarity = petRarity(pet.rarity);
      let art = petArt(pet, true);
      if (!known) {
        art = art
          .replace(/aria-label="[^"]*"/g, 'aria-label="尚未發現的寵物"')
          .replace(/title="[^"]*"/g, 'title="尚未發現的寵物"')
          .replace(/alt="[^"]*"/g, 'alt="尚未發現的寵物"');
      }
      const chance = formatChance(pet.probability);
      return `<div class="pet-fusion-outcome" data-rarity="${pet.rarity}" aria-label="${known ? escapeHTML(pet.name) : '尚未發現的寵物'}，${rarity.name}，${chance}">
        <div class="pet-fusion-outcome-art pet-fusion-aura-${pet.rarity} ${known ? '' : 'pet-fusion-outcome-silhouette'}">${art}</div>
        <div class="pet-fusion-outcome-name">${known ? escapeHTML(pet.name) : '???'}</div>
        <div class="pet-fusion-outcome-rarity">${rarity.name}</div>
        <div class="pet-fusion-outcome-probability">${chance}</div>
      </div>`;
    }).join('');
    rows.innerHTML = note + `<div class="pet-fusion-outcomes-track">${outcomeMarkup}</div>`;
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

  function showPetFusionConfirmation({ diceA, diceB, denSum, preview, fusionLuckInfo, weatherInfo, same }) {
    documentRef.getElementById('petFusionConfirmModal')?.remove();
    const safe = value => String(value ?? '').replace(/[&<>"']/g, char => ({
      '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;'
    }[char]));
    const previousFocus = documentRef.activeElement;
    const S = getState();
    const countA = unlockedDiceCount(S, diceA?.id);
    const countB = same ? countA : unlockedDiceCount(S, diceB?.id);
    const modal = documentRef.createElement('div');
    modal.id = 'petFusionConfirmModal';
    modal.className = 'pet-fusion-confirm-backdrop';
    modal.setAttribute('role', 'presentation');
    modal.style.cssText = 'position:fixed;inset:0;z-index:2147483000;display:grid;place-items:center;padding:16px;background:rgba(3,7,18,.88);backdrop-filter:blur(12px);-webkit-backdrop-filter:blur(12px);box-sizing:border-box';
    modal.innerHTML = `
      <style>
        #petFusionConfirmModal,#petFusionConfirmModal *{box-sizing:border-box!important}
        #petFusionConfirmModal .pfc-card{position:relative;isolation:isolate;overflow-y:auto;width:min(100%,470px);max-height:90dvh;padding:25px 22px 20px;border:1px solid #8d8cf16b;border-radius:25px;color:#f5f3ff!important;color-scheme:dark;background:radial-gradient(ellipse at 50% 0%,#8067ff35,transparent 48%),linear-gradient(155deg,#1b2445,#111a31 56%,#211b3b)!important;box-shadow:0 28px 100px #000b,inset 0 1px #ffffff20;text-align:center;font-family:inherit;animation:pfcCardIn .24s cubic-bezier(.2,.8,.2,1)}
        #petFusionConfirmModal .pfc-card:before{content:"";position:absolute;inset:9px;z-index:-1;border:1px solid #c5b8ff1c;border-radius:18px;pointer-events:none}
        #petFusionConfirmModal .pfc-topline{color:#c6baff!important;font-size:10px;font-weight:900;letter-spacing:.2em}
        #petFusionConfirmModal .pfc-title{margin:11px 0 5px;color:#fff!important;font-size:clamp(21px,5vw,27px);font-weight:950;line-height:1.25}
        #petFusionConfirmModal .pfc-subtitle{margin:0 auto;color:#bdc5e2!important;font-size:12px;line-height:1.55}
        #petFusionConfirmModal .pfc-pair{display:grid;grid-template-columns:minmax(0,1fr) 34px minmax(0,1fr);align-items:center;gap:8px;margin:20px 0 15px}
        #petFusionConfirmModal .pfc-die{min-width:0;padding:13px 8px 11px;border:1px solid #9c91e35c;border-radius:17px;background:linear-gradient(145deg,#29375b,#1a2542)!important;box-shadow:inset 0 1px #ffffff12}
        #petFusionConfirmModal .pfc-die-icon{display:grid;place-items:center;width:58px;height:58px;margin:0 auto 8px;border:1px solid #b6aaff59;border-radius:16px;background:radial-gradient(circle at 50% 30%,#9884ff45,#202d50)!important;font-size:34px;line-height:1}
        #petFusionConfirmModal .pfc-die-name{display:block;color:#fff!important;font-size:13px;font-weight:900;line-height:1.35;overflow-wrap:anywhere}
        #petFusionConfirmModal .pfc-die-den{display:block;margin-top:5px;color:#c6cbea!important;font-size:11px;font-weight:750}
        #petFusionConfirmModal .pfc-die-count{display:block;margin-top:3px;color:#98a7ce!important;font-size:10px}
        #petFusionConfirmModal .pfc-plus{color:#c4b5fd!important;font-size:25px;font-weight:950;text-shadow:0 0 18px #9885ff88}
        #petFusionConfirmModal .pfc-cost{margin:0 0 14px;padding:10px 12px;border:1px solid #b49aff42;border-radius:13px;color:#eeeaff!important;background:#6e59b51c!important;font-size:12px;font-weight:850;line-height:1.5}
        #petFusionConfirmModal .pfc-details{display:grid;gap:9px;margin:0;padding:13px;border:1px solid #ffffff20;border-radius:15px;background:#080f2180!important;text-align:left}
        #petFusionConfirmModal .pfc-detail-label{display:block;margin-bottom:4px;color:#9eabd0!important;font-size:10px;font-weight:850;letter-spacing:.06em}
        #petFusionConfirmModal .pfc-detail-value{display:block;color:#f0efff!important;font-size:11px;font-weight:750;line-height:1.55;overflow-wrap:anywhere}
        #petFusionConfirmModal .pfc-warning{margin:13px 0 0;color:#f2d7a0!important;font-size:11px;font-weight:750;line-height:1.5}
        #petFusionConfirmModal .pfc-actions{display:grid;grid-template-columns:1fr 1.25fr;gap:10px;margin-top:18px}
        #petFusionConfirmModal .pfc-button{min-height:48px;padding:10px 12px;border-radius:13px;font:inherit;font-size:13px;font-weight:900;cursor:pointer}
        #petFusionConfirmModal .pfc-cancel{border:1px solid #8290b966;color:#d8def5!important;background:#263451!important}
        #petFusionConfirmModal .pfc-confirm{border:1px solid #a99aff;color:#fff!important;background:linear-gradient(105deg,#6250c9,#8a65e8)!important;box-shadow:0 7px 22px #6e59d34a}
        #petFusionConfirmModal .pfc-button:focus-visible{outline:3px solid #e1d9ff;outline-offset:3px}
        @keyframes pfcCardIn{from{opacity:0;transform:translateY(13px) scale(.97)}to{opacity:1;transform:translateY(0) scale(1)}}
        @media(max-width:420px){#petFusionConfirmModal{padding:10px!important}#petFusionConfirmModal .pfc-card{padding:21px 15px 16px;border-radius:21px}#petFusionConfirmModal .pfc-pair{grid-template-columns:minmax(0,1fr) 24px minmax(0,1fr);gap:5px;margin:16px 0 13px}#petFusionConfirmModal .pfc-die{padding:11px 5px 9px}#petFusionConfirmModal .pfc-die-icon{width:50px;height:50px;font-size:29px}#petFusionConfirmModal .pfc-die-name{font-size:12px}#petFusionConfirmModal .pfc-actions{gap:8px}}
        @media(prefers-reduced-motion:reduce){#petFusionConfirmModal .pfc-card{animation:none}}
      </style>
      <section class="pfc-card" role="dialog" aria-modal="true" aria-labelledby="petFusionConfirmTitle" aria-describedby="petFusionConfirmSubtitle" tabindex="-1">
        <div class="pfc-topline">✦ DICE REALM / FUSION LAB ✦</div>
        <h2 class="pfc-title" id="petFusionConfirmTitle">確認合成</h2>
        <p class="pfc-subtitle" id="petFusionConfirmSubtitle">請再次確認投入的骰子與消耗內容</p>
        <div class="pfc-pair">
          <article class="pfc-die">
            <div class="pfc-die-icon" aria-hidden="true">${safe(diceA?.icon || '🎲')}</div>
            <strong class="pfc-die-name">${safe(diceA?.name || '未知骰子')}</strong>
            <span class="pfc-die-den">1/${Number(diceA?.den || 0).toLocaleString('en-US')}</span>
            <span class="pfc-die-count">未鎖定持有 ${countA.toLocaleString('en-US')} 顆</span>
          </article>
          <div class="pfc-plus" aria-hidden="true">＋</div>
          <article class="pfc-die">
            <div class="pfc-die-icon" aria-hidden="true">${safe(diceB?.icon || '🎲')}</div>
            <strong class="pfc-die-name">${safe(diceB?.name || '未知骰子')}</strong>
            <span class="pfc-die-den">1/${Number(diceB?.den || 0).toLocaleString('en-US')}</span>
            <span class="pfc-die-count">未鎖定持有 ${countB.toLocaleString('en-US')} 顆</span>
          </article>
        </div>
        <div class="pfc-cost">合成區間：${Number(denSum || 0).toLocaleString('en-US')}<br>消耗：${same ? '同種骰子 2 顆' : '兩種骰子各 1 顆'}</div>
        <div class="pfc-details">
          <div><span class="pfc-detail-label">合成品質機率</span><span class="pfc-detail-value">${safe(preview)}</span></div>
          ${fusionLuckInfo ? `<div><span class="pfc-detail-label">融合運氣</span><span class="pfc-detail-value">${safe(String(fusionLuckInfo).trim())}</span></div>` : ''}
          <div><span class="pfc-detail-label">天氣變異</span><span class="pfc-detail-value">${safe(weatherInfo)}</span></div>
        </div>
        <p class="pfc-warning">黃金、鑽石、彩虹等外觀變異會另外獨立判定，可與天氣變異同時取得。確認後將立即消耗骰子。</p>
        <div class="pfc-actions">
          <button type="button" id="petFusionConfirmCancelBtn" class="pfc-button pfc-cancel">取消</button>
          <button type="button" id="petFusionConfirmAcceptBtn" class="pfc-button pfc-confirm">確認合成</button>
        </div>
      </section>`;

    return new Promise(resolve => {
      let settled = false;
      const finish = confirmed => {
        if (settled) return;
        settled = true;
        modal.remove();
        documentRef.removeEventListener('keydown', onKey);
        if (previousFocus?.isConnected) previousFocus.focus();
        resolve(confirmed);
      };
      const onKey = event => {
        if (event.key === 'Escape' && documentRef.getElementById('petFusionConfirmModal') === modal) {
          event.preventDefault();
          finish(false);
        }
      };
      modal.addEventListener('click', event => {
        if (event.target === modal) finish(false);
      });
      modal.querySelector('#petFusionConfirmCancelBtn')?.addEventListener('click', () => finish(false));
      modal.querySelector('#petFusionConfirmAcceptBtn')?.addEventListener('click', () => finish(true));
      documentRef.addEventListener('keydown', onKey);
      documentRef.body.appendChild(modal);
      modal.querySelector('#petFusionConfirmCancelBtn')?.focus();
    });
  }

  function showPetFusionResult({ pet, rarity, definition, diceA, diceB, denSum }) {
    const existing = documentRef.getElementById('petFusionResultModal');
    existing?.remove();
    const rarityInfo = petRarity(rarity);
    const rarityName = rarityInfo?.name || String(rarity || '普通');
    const rarityClass = rarityInfo?.cls || 'pet-rarity-common';
    const petName = definition?.name || '未知寵物';
    const safe = value => String(value ?? '').replace(/[&<>"']/g, char => ({
      '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;'
    }[char]));
    const previousFocus = documentRef.activeElement;
    const modal = documentRef.createElement('div');
    modal.id = 'petFusionResultModal';
    modal.className = 'pet-fusion-result-backdrop';
    modal.setAttribute('role', 'presentation');
    modal.style.cssText = 'position:fixed;inset:0;z-index:2147483000;display:grid;place-items:center;padding:16px;background:rgba(3,7,18,.88);backdrop-filter:blur(12px);-webkit-backdrop-filter:blur(12px);box-sizing:border-box';
    modal.innerHTML = `
      <style>
        #petFusionResultModal,#petFusionResultModal *{box-sizing:border-box!important}
        #petFusionResultModal .pfr-card{position:relative;isolation:isolate;overflow-y:auto;width:min(100%,410px);max-height:90dvh;padding:24px 21px 19px;border:1px solid #7decc75e;border-radius:25px;color:#f4fff9!important;color-scheme:dark;background:radial-gradient(ellipse at 50% 18%,#2cd2a038,transparent 42%),linear-gradient(155deg,#142d35,#101a2b 58%,#19172d)!important;box-shadow:0 28px 100px #000b,inset 0 1px #ffffff1f;text-align:center;font-family:inherit;animation:pfrCardIn .28s cubic-bezier(.2,.8,.2,1)}
        #petFusionResultModal .pfr-card:before{content:"";position:absolute;inset:9px;z-index:-1;border:1px solid #a0f5db1c;border-radius:18px;pointer-events:none}
        #petFusionResultModal .pfr-topline{color:#9cebd1!important;font-size:10px;font-weight:900;letter-spacing:.2em}
        #petFusionResultModal .pfr-status{display:inline-flex;margin:13px auto 3px;padding:5px 11px;border:1px solid #6fe8be55;border-radius:99px;color:#a9f5d9!important;background:#1b775e33;font-size:10px;font-weight:850;letter-spacing:.08em}
        #petFusionResultModal .pfr-orbit{position:relative;display:grid;place-items:center;width:144px;height:144px;margin:9px auto 5px;border:1px solid #6fe8be55;border-radius:50%;background:radial-gradient(circle,#3ed6a938,#1c716222 52%,transparent 72%);box-shadow:0 0 42px #3bd9a529,inset 0 0 28px #7fffd51a}
        #petFusionResultModal .pfr-orbit:before,#petFusionResultModal .pfr-orbit:after{content:"";position:absolute;inset:10px;border:1px dashed #8ce7c561;border-radius:50%;animation:pfrOrbit 18s linear infinite}
        #petFusionResultModal .pfr-orbit:after{inset:23px;border-style:solid;border-color:#8ce7c52b;animation-direction:reverse}
        #petFusionResultModal .pfr-icon{position:relative;z-index:1;display:grid;place-items:center;width:92px;height:92px;border:1px solid #a0f1d477;border-radius:26px;color:#fff!important;background:linear-gradient(145deg,#315a53,#172638)!important;font-size:55px;line-height:1;filter:drop-shadow(0 5px 13px #7cebc755);box-shadow:0 0 28px #6be5ba35}
        #petFusionResultModal .pfr-rarity{display:inline-flex;margin-top:7px;padding:6px 16px;border:1px solid #5a947d;border-radius:99px;color:#b9f8d3!important;background:#153c32!important;font-size:12px;font-weight:900;letter-spacing:.1em}
        #petFusionResultModal .pfr-rarity.pet-rarity-rare{border-color:#548fc7;color:#a7dcff!important;background:#142f4c!important}
        #petFusionResultModal .pfr-rarity.pet-rarity-legendary{border-color:#b58a3a;color:#ffe09a!important;background:#403015!important}
        #petFusionResultModal .pfr-rarity.pet-rarity-mythic{border-color:#b74a68;color:#ffb1c1!important;background:#451d2c!important}
        #petFusionResultModal .pfr-rarity.pet-rarity-secret{border-color:#a9a0c7;color:#eee5ff!important;background:#302b40!important}
        #petFusionResultModal .pfr-rarity.pet-rarity-eternal{border-color:#75cde5;color:#b9f1ff!important;background:#173849!important}
        #petFusionResultModal .pfr-name{margin:9px 0 5px;color:#f3fff9!important;font-size:clamp(23px,6vw,29px);line-height:1.2;font-weight:950;overflow-wrap:anywhere}
        #petFusionResultModal .pfr-caption{margin:0 auto;max-width:290px;color:#b8d2ca!important;font-size:12px;line-height:1.55}
        #petFusionResultModal .pfr-details{display:grid;margin:18px 0 15px;padding:5px 13px;border:1px solid #ffffff20;border-radius:15px;background:#040f187a!important;text-align:left}
        #petFusionResultModal .pfr-row{display:grid;grid-template-columns:minmax(76px,.7fr) minmax(0,1.3fr);gap:12px;padding:11px 1px;border-bottom:1px solid #ffffff17}
        #petFusionResultModal .pfr-row:last-child{border-bottom:0}
        #petFusionResultModal .pfr-label{color:#91ada6!important;font-size:11px}
        #petFusionResultModal .pfr-value{color:#eafff6!important;font-size:12px;font-weight:850;text-align:right;overflow-wrap:anywhere}
        #petFusionResultModal .pfr-close{width:100%;min-height:48px;border:1px solid #72e2bc;border-radius:13px;color:#f4fff9!important;background:linear-gradient(100deg,#14775f,#209b79)!important;font-size:14px;font-weight:900;cursor:pointer;box-shadow:0 7px 22px #0d9d713d}
        #petFusionResultModal .pfr-close:focus-visible{outline:3px solid #c5ffe9;outline-offset:3px}
        @keyframes pfrCardIn{from{opacity:0;transform:translateY(14px) scale(.96)}to{opacity:1;transform:translateY(0) scale(1)}}
        @keyframes pfrOrbit{to{transform:rotate(360deg)}}
        @media(max-width:420px){#petFusionResultModal{padding:12px!important}#petFusionResultModal .pfr-card{padding:20px 16px 16px;border-radius:22px}#petFusionResultModal .pfr-orbit{width:126px;height:126px}#petFusionResultModal .pfr-icon{width:80px;height:80px;font-size:48px}}
        @media(prefers-reduced-motion:reduce){#petFusionResultModal .pfr-card,#petFusionResultModal .pfr-orbit:before,#petFusionResultModal .pfr-orbit:after{animation:none}}
      </style>
      <section class="pfr-card" role="dialog" aria-modal="true" aria-labelledby="petFusionResultTitle" aria-describedby="petFusionResultCaption" tabindex="-1">
        <div class="pfr-topline">✦ DICE REALM / FUSION LAB ✦</div>
        <div class="pfr-status">✓ SYNTHESIS COMPLETE</div>
        <div class="pfr-orbit"><div class="pfr-icon" aria-hidden="true">${safe(definition?.icon || '🐾')}</div></div>
        <div class="pfr-rarity ${safe(rarityClass)}">${safe(rarityName)}</div>
        <h2 class="pfr-name" id="petFusionResultTitle">${safe(petName)}</h2>
        <p class="pfr-caption" id="petFusionResultCaption">融合成功，新寵物已加入收藏</p>
        <div class="pfr-details">
          <div class="pfr-row"><span class="pfr-label">投入材料</span><b class="pfr-value">${safe(diceA?.name || '未知骰子')} ＋ ${safe(diceB?.name || '未知骰子')}</b></div>
          <div class="pfr-row"><span class="pfr-label">合成區間</span><b class="pfr-value">${Number(denSum || 0).toLocaleString('en-US')}</b></div>
          <div class="pfr-row"><span class="pfr-label">處理結果</span><b class="pfr-value">已存入寵物背包</b></div>
        </div>
        <button type="button" id="petFusionResultCloseBtn" class="pfr-close" aria-label="關閉合成結果">確定</button>
      </section>`;

    let closed = false;
    const onKey = event => {
      if (event.key === 'Escape' && documentRef.getElementById('petFusionResultModal') === modal) {
        event.preventDefault();
        close();
      }
    };
    const close = () => {
      if (closed) return;
      closed = true;
      modal.remove();
      documentRef.removeEventListener('keydown', onKey);
      if (previousFocus?.isConnected) previousFocus.focus();
    };
    modal.addEventListener('click', event => { if (event.target === modal) close(); });
    modal.querySelector('.pfr-close')?.addEventListener('click', close);
    documentRef.addEventListener('keydown', onKey);
    documentRef.body.appendChild(modal);
    modal.querySelector('.pfr-close')?.focus();
  }

  async function craftPetFromDice() {
    const S = getState();
    if (petFusionBusy) return;
    const user = getCurrentUser();
    if (!user) {
      openAuth();
      toast('請先登入帳號才能合成寵物');
      return;
    }
    if (!pendingPetFusionRequest || pendingPetFusionRequest.userId !== user.id) {
      pendingPetFusionRequest = readPendingPetFusionRequest(user.id);
    }
    const retryingPendingFusion = !!pendingPetFusionRequest;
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
    if (!retryingPendingFusion && !(await showPetFusionConfirmation({ diceA: da, diceB: db, denSum, preview, fusionLuckInfo, weatherInfo, same }))) return;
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
        requestId: makePetFusionRequestId(),
        diceIdA: idA,
        diceIdB: idB,
        userId: user.id
      };
      persistPendingPetFusionRequest(pendingPetFusionRequest);
    }
    try {
      const result = await performPetFusion({
        diceIdA: idA,
        diceIdB: idB,
        requestId: pendingPetFusionRequest.requestId
      });
      if (!result?.success || !result.pet?.id) throw new Error('伺服器沒有回傳有效的合成結果');
      clearPendingPetFusionRequest(user.id, pendingPetFusionRequest?.requestId);
      pendingPetFusionRequest = null;
      petFusionHistoryCache = null;
      const pet = result.pet;
      const rarity = result.rarity;
      const definition = petById(pet.id);
      render();
      renderPetsPage();
      void renderPetFusionHistory(true);
      renderPetCodex();
      refreshPetDiceSelects();
      updatePetDicePreview();
      const autoSold = result.auto_sold === true || pet.autoSold === true;
      // Auto-sold pets only use the transient notice; never open a fusion result modal.
      if (autoSold) {
        showPetAutoSellNotice?.(petRarity(rarity).name, definition?.name || '寵物');
      } else {
        showPetFusionResult({ pet, rarity, definition, diceA: da, diceB: db, denSum });
      }
      // The confirmed result is shown immediately; authoritative inventory hydration
      // completes in the background and then refreshes the pet views.
      // Rare-result broadcasts are cosmetic; never hold the fusion lock open for network delivery.
      void Promise.resolve(recordPetFusion(
        { ...da, name: same ? da.name : da.name + ' + ' + db.name, den: denSum },
        pet,
        rarity
      )).catch(error => console.debug('Pet fusion announcement unavailable', error));
    } catch (error) {
      if (error?.code) {
        clearPendingPetFusionRequest(user.id, pendingPetFusionRequest?.requestId);
        pendingPetFusionRequest = null;
      }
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

    documentRef.getElementById('buyEventEggBtn')?.addEventListener('click', async () => {
      if (eventEggBusy) return;
      const user = getCurrentUser();
      if (!user) { openAuth(); toast('請先登入帳號'); return; }
      if (!supabaseClient) { toast('伺服器寵物服務暫時無法使用'); return; }
      eventEggBusy = true;
      const button = documentRef.getElementById('buyEventEggBtn');
      if (button) button.disabled = true;
      try {
        const flushed = await flushCloudSave();
        if (flushed !== true) throw new Error('雲端存檔尚未同步完成，請稍後重試');
        if (getCurrentUser()?.id !== user.id) throw new Error('登入帳號已切換，請重新操作');
        const requestId = getPendingEventEggRequestId('purchase', user.id);
        const { data, error } = await supabaseClient.rpc('purchase_event_egg', { p_request_id: requestId });
        if (error) throw error;
        if (getCurrentUser()?.id !== user.id) throw new Error('登入帳號已切換，請重新操作');
        if (!data?.ok || !data.save_data || !data.updated_at
          || await adoptServerRoll(data.save_data, data.updated_at) !== true) {
          throw new Error('伺服器未確認節日蛋購買結果；請重試以核對同一筆交易');
        }
        clearPendingEventEggRequestId('purchase', user.id, requestId);
        render();
        renderPetsPage();
        toast('購買成功！獲得 1 顆節日蛋');
      } catch (error) {
        console.error('Event egg purchase failed', error);
        toast(error?.message || '節日蛋購買失敗，請稍後重試');
      } finally {
        eventEggBusy = false;
        renderPetsPage();
      }
    });
    async function openEventEgg() {
      if (eventEggBusy) return;
      const user = getCurrentUser();
      if (!user) { openAuth(); toast('請先登入帳號'); return; }
      if (!supabaseClient) { toast('伺服器寵物服務暫時無法使用'); return; }
      eventEggBusy = true;
      try {
        const flushed = await flushCloudSave();
        if (flushed !== true) throw new Error('雲端存檔尚未同步完成，請稍後重試');
        if (getCurrentUser()?.id !== user.id) throw new Error('登入帳號已切換，請重新操作');
        const requestId = getPendingEventEggRequestId('hatch', user.id);
        const { data, error } = await supabaseClient.rpc('hatch_event_egg', { p_request_id: requestId });
        if (error) throw error;
        if (getCurrentUser()?.id !== user.id) throw new Error('登入帳號已切換，請重新操作');
        if (!data?.ok || !data.pet?.uid || !data.pet?.id || !data.save_data || !data.updated_at
          || await adoptServerRoll(data.save_data, data.updated_at) !== true) {
          throw new Error('伺服器未確認節日蛋孵化結果；請重試以核對同一筆交易');
        }
        clearPendingEventEggRequestId('hatch', user.id, requestId);
        const S = getState();
        S.eventEggs = Math.max(0, Math.floor(Number(data.event_eggs_remaining) || 0));
        const hatchedPet = data.pet;
        const definition = EVENT_PETS.find(pet => pet.id === hatchedPet.id)
          || { id: hatchedPet.id, name: '限定寵物', icon: '🐾', rarity: 'common' };
        let autoSale = null;
        let autoSaleError = null;
        const shouldAutoSell = !!S.petAutoSellRarities?.[definition.rarity]
          && definition.rarity !== 'secret' && definition.rarity !== 'eternal';
        const petStillOwned = (Array.isArray(S.pets) ? S.pets : []).some(pet => String(pet?.uid) === String(hatchedPet.uid));
        if (data.duplicate && !petStillOwned) {
          autoSale = { success: true, sold_count: 1, coins_added: null, already_sold: true };
        } else if (shouldAutoSell && typeof performPetAutoSell === 'function') {
          try {
            autoSale = await performPetAutoSell(hatchedPet.uid);
            if (!autoSale?.success || Number(autoSale.sold_count) !== 1) throw new Error('伺服器沒有確認自動出售結果');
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
        if (autoSale?.already_sold) toast('節日蛋孵化成功：' + definition.name + '，已自動出售');
        else if (autoSale) toast('節日蛋孵化成功：' + definition.name + '，已自動出售並獲得 +' + Math.max(0, Number(autoSale.coins_added) || 0).toLocaleString('en-US') + '$');
        else if (autoSaleError) toast('自動出售未完成，寵物已保留在背包，請稍後再試');
        else toast('節日蛋孵化成功：' + definition.name);
      } catch (error) {
        console.error('Event egg hatch failed', error);
        toast(error?.message || '節日蛋孵化失敗，請稍後重試');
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
    }, true);
    documentRef.getElementById('petInventoryGrid')?.addEventListener('click', event => {
      const skillTrigger = event.target.closest('[data-pet-skill-open]');
      if (skillTrigger) { event.preventDefault(); showPetSkillDetails(skillTrigger.dataset.petSkillOpen); return; }
      const lockButton = event.target.closest('[data-pet-lock-toggle]');
      if (lockButton) {
        event.preventDefault();
        event.stopPropagation();
        if (!petLockMode) { toast('請先開啟鎖定模式'); return; }
        void togglePetLock(lockButton.dataset.petLockToggle);
        return;
      }
      const petCard = event.target.closest('.pet-card');
      if (petLockMode && petCard && !event.target.closest('button')) {
        const uid = petCard.querySelector('[data-pet-equip]')?.dataset.petEquip;
        if (!uid) return;
        void togglePetLock(uid);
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
      const result = togglePetEquipment(S, button.dataset.petEquip, 3);
      if (!result.changed) {
        if (result.reason === 'limit') toast('最多只能裝備 3 隻寵物');
        return;
      }
      toast(result.equipped ? '已裝備寵物' : '已卸下寵物');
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
