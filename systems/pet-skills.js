/** Shared pet-weight multiplier used by passive income and equipped-pet bonuses. */
export function petWeightSkillMultiplier(kg) {
  const weight = Number(kg) || 1;
  if (weight < 100) return 1;
  if (weight <= 200) return 1.2;
  if (weight <= 500) return 1.5;
  if (weight <= 1000) return 1.8;
  if (weight <= 2000) return 2;
  if (weight <= 5000) return 2.5;
  if (weight <= 10000) return 2.8;
  if (weight <= 40000) return 3;
  if (weight <= 100000) return 3.5;
  if (weight <= 500000) return 3.8;
  if (weight <= 3000000) return 4;
  return 4.5;
}


const PET_SKILL_DAY_MS = 24 * 60 * 60 * 1000;
const PET_SKILL_COOLDOWN_MS = 12 * 60 * 60 * 1000;
const PET_SKILL_ROLL_TARGET = 1000;

function formatPetSkillDuration(milliseconds) {
  const seconds = Math.max(0, Math.ceil(Number(milliseconds || 0) / 1000));
  const hours = Math.floor(seconds / 3600);
  const minutes = Math.floor((seconds % 3600) / 60);
  const remainingSeconds = seconds % 60;
  if (hours > 0) return hours + ' 小時 ' + minutes + ' 分';
  if (minutes > 0) return minutes + ' 分 ' + remainingSeconds + ' 秒';
  return remainingSeconds + ' 秒';
}

/** Read-only progress for pet skills with a deterministic cooldown or roll threshold. */
export function getPetSkillProgress(petId, state = {}, now = Date.now()) {
  const currentTime = Number(now) || 0;
  if (petId === 's1' || petId === 'eternal_starwish_deer') {
    const lastClaimAt = Math.max(0, Number(petId === 's1'
      ? state.petSkillSecretDailyLastClaimAt
      : state.petSkillEternalLastClaimAt) || 0);
    const elapsed = lastClaimAt ? Math.max(0, currentTime - lastClaimAt) : PET_SKILL_DAY_MS;
    const remaining = Math.min(PET_SKILL_DAY_MS, Math.max(0, PET_SKILL_DAY_MS - elapsed));
    const ready = remaining === 0;
    const progress = Math.min(100, Math.max(0, elapsed / PET_SKILL_DAY_MS * 100));
    return {
      kind: 'cooldown',
      progress,
      value: Math.min(PET_SKILL_DAY_MS, elapsed),
      max: PET_SKILL_DAY_MS,
      status: ready ? '可領取' : '冷卻中',
      detail: ready
        ? (petId === 's1' ? '幸運藥水 III 已可領取' : '每日隨機藥水已可領取')
        : '距離下次領取還有 ' + formatPetSkillDuration(remaining),
      ready
    };
  }

  if (petId === 's3') {
    const skill = state.petSkillSpeed || {};
    const expiresAt = Math.max(0, Number(skill.expiresAt) || 0);
    const cooldownUntil = Math.max(0, Number(skill.cooldownUntil) || 0);
    const activatedAt = Math.max(0, Number(skill.activatedAt) || (cooldownUntil ? cooldownUntil - PET_SKILL_COOLDOWN_MS : 0));
    const remainingCooldown = Math.min(PET_SKILL_COOLDOWN_MS, Math.max(0, cooldownUntil - currentTime));
    const active = expiresAt > currentTime;
    const elapsed = PET_SKILL_COOLDOWN_MS - remainingCooldown;
    const progress = Math.min(100, Math.max(0, elapsed / PET_SKILL_COOLDOWN_MS * 100));
    return {
      kind: 'cooldown',
      progress,
      value: elapsed,
      max: PET_SKILL_COOLDOWN_MS,
      status: active ? '技能生效中' : remainingCooldown > 0 ? '冷卻中' : '可使用',
      detail: active
        ? '效果剩餘 ' + formatPetSkillDuration(expiresAt - currentTime) + ' · 冷卻剩餘 ' + formatPetSkillDuration(remainingCooldown)
        : remainingCooldown > 0
          ? '距離再次使用還有 ' + formatPetSkillDuration(remainingCooldown)
          : '技能已就緒，可再次使用',
      ready: remainingCooldown === 0,
      active
    };
  }

  if (petId === 's2') {
    const login = state.petSkillLogin || {};
    const streak = Math.min(30, Math.max(0, Math.floor(Number(login.streak) || 0)));
    const parts = new Intl.DateTimeFormat('en-CA', {
      timeZone: 'Asia/Taipei', year: 'numeric', month: '2-digit', day: '2-digit'
    }).formatToParts(new Date(currentTime));
    const dateParts = Object.fromEntries(parts.map(part => [part.type, part.value]));
    const today = dateParts.year + '-' + dateParts.month + '-' + dateParts.day;
    const claimedToday = login.lastDate === today;
    return {
      kind: 'streak',
      progress: streak / 30 * 100,
      value: streak,
      max: 30,
      status: streak >= 30 ? '已達最高獎勵' : claimedToday ? '今日獎勵已領取' : '連續登入累積中',
      detail: '連續登入 ' + streak + ' / 30 天' + (streak >= 30 ? ' · 每日獎勵已達 100M$ 上限' : ' · 再連續登入 ' + (30 - streak) + ' 天可達最高獎勵'),
      ready: claimedToday
    };
  }

  if (petId === 's4' || petId === 's5') {
    const daily = state.petSkillDaily || {};
    const today = new Intl.DateTimeFormat('en-CA', {
      timeZone: 'Asia/Taipei', year: 'numeric', month: '2-digit', day: '2-digit'
    }).format(new Date(currentTime));
    const key = petId === 's4' ? 's4' : 's5';
    const amount = daily.date === today ? Math.min(100_000_000, Math.max(0, Number(daily[key]) || 0)) : 0;
    return {
      kind: 'daily-cap',
      progress: amount / 100_000_000 * 100,
      value: amount,
      max: 100_000_000,
      status: amount >= 100_000_000 ? '已達每日上限' : '今日累積中',
      detail: '今日已累積 ' + amount.toLocaleString('en-US') + ' / 100,000,000
    const expectedBonus = petId === 's6' ? 500 : 100;
    const pending = Number(state.petSkillLuckCharges) > 0
      && Number(state.petSkillLuckBonus || 0) === expectedBonus;
    const rolls = Math.max(0, Math.floor(Number(state.rolls) || 0));
    const progressRolls = rolls % PET_SKILL_ROLL_TARGET;
    const remainingRolls = progressRolls === 0 ? PET_SKILL_ROLL_TARGET : PET_SKILL_ROLL_TARGET - progressRolls;
    return {
      kind: 'rolls',
      progress: pending ? 100 : progressRolls / PET_SKILL_ROLL_TARGET * 100,
      value: pending ? PET_SKILL_ROLL_TARGET : progressRolls,
      max: PET_SKILL_ROLL_TARGET,
      status: pending ? '加成已備妥' : '累積中',
      detail: pending
        ? '下一抽已備妥 +' + expectedBonus + '% 幸運'
        : '目前 ' + progressRolls.toLocaleString('en-US') + ' / 1,000 抽，還差 ' + remainingRolls.toLocaleString('en-US') + ' 抽',
      ready: pending,
      remaining: pending ? 0 : remainingRolls,
      bonus: expectedBonus
    };
  }

  return null;
}
,
      ready: amount >= 100_000_000
    };
  }

  if (petId === 's6' || petId === 'm1') {
    const expectedBonus = petId === 's6' ? 500 : 100;
    const pending = Number(state.petSkillLuckCharges) > 0
      && Number(state.petSkillLuckBonus || 0) === expectedBonus;
    const rolls = Math.max(0, Math.floor(Number(state.rolls) || 0));
    const progressRolls = rolls % PET_SKILL_ROLL_TARGET;
    const remainingRolls = progressRolls === 0 ? PET_SKILL_ROLL_TARGET : PET_SKILL_ROLL_TARGET - progressRolls;
    return {
      kind: 'rolls',
      progress: pending ? 100 : progressRolls / PET_SKILL_ROLL_TARGET * 100,
      value: pending ? PET_SKILL_ROLL_TARGET : progressRolls,
      max: PET_SKILL_ROLL_TARGET,
      status: pending ? '加成已備妥' : '累積中',
      detail: pending
        ? '下一抽已備妥 +' + expectedBonus + '% 幸運'
        : '目前 ' + progressRolls.toLocaleString('en-US') + ' / 1,000 抽，還差 ' + remainingRolls.toLocaleString('en-US') + ' 抽',
      ready: pending,
      remaining: pending ? 0 : remainingRolls,
      bonus: expectedBonus
    };
  }

  return null;
}
