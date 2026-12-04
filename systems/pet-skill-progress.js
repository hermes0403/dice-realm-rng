import { taipeiDateKey } from './secret-pet-skills.js';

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

export { formatRemaining };
