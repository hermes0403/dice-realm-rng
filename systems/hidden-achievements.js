const HIDDEN_REWARDS = {
  nightObserver: {
    id: 'hidden_night_observer',
    name: '夜間觀測者',
    desc: '在凌晨 3:33 成功抽中分母大於 512 的骰子。',
    reward: { type: 'coins', amount: 33300000 }
  },
  glitchSummoner: {
    id: 'hidden_glitch_summoner',
    name: '故障召喚者',
    desc: '成功召喚故障天氣累計 3 次。',
    reward: { type: 'potion', id: 'angel1', amount: 1 }
  },
  glitchErrorCode: {
    id: 'hidden_glitch_error_code',
    name: '系統錯誤？',
    desc: '在故障天氣期間成功抽中「錯誤代碼」。',
    reward: { type: 'potion', id: 'luck3', amount: 1 }
  },
  noAngel1m: {
    id: 'challenge_no_angel_1m',
    name: '純粹的運氣 I',
    desc: '未使用天堂藥水，成功獲得 1/1,000,000 或更稀有的骰子。',
    reward: { type: 'potion', id: 'luck2', amount: 1 }
  },
  noAngel10m: {
    id: 'challenge_no_angel_10m',
    name: '純粹的運氣 II',
    desc: '未使用天堂藥水，成功獲得 1/10,000,000 或更稀有的骰子。',
    reward: { type: 'potion', id: 'luck3', amount: 1 }
  },
  noAngel50m: {
    id: 'challenge_no_angel_50m',
    name: '純粹的運氣 III',
    desc: '未使用天堂藥水，成功獲得 1/50,000,000 或更稀有的骰子。',
    reward: { type: 'potion', id: 'angel1', amount: 1 }
  }
};

export function createHiddenAchievementSystem(dependencies) {
  const {
    getState,
    grantAchievementReward,
    showAchievementPopup,
    rewardText,
    format,
    save,
    now = () => new Date()
  } = dependencies;

  function unlock(key, unlockedAt = now()) {
    const definition = HIDDEN_REWARDS[key];
    if (!definition) return false;
    const state = getState();
    state.achievements = state.achievements && typeof state.achievements === 'object'
      ? state.achievements
      : {};
    const existing = state.achievements[definition.id];
    if (existing) {
      if (!existing.rewardGiven) {
        grantAchievementReward(definition.reward);
        existing.rewardGiven = true;
        save();
      }
      return false;
    }

    const reward = definition.reward.type === 'coins'
      ? format(definition.reward.amount) + '$'
      : rewardText(definition.reward);
    const record = {
      name: definition.name,
      desc: definition.desc,
      reward,
      rewardGiven: false,
      unlockedAt: new Date(unlockedAt).toISOString()
    };
    state.achievements[definition.id] = record;
    grantAchievementReward(definition.reward);
    record.rewardGiven = true;
    showAchievementPopup?.({ ...record });
    save();
    return true;
  }

  function recordSuccessfulRoll(dice, rolledAt = now()) {
    const time = rolledAt instanceof Date ? rolledAt : new Date(rolledAt);
    if (!Number.isFinite(time.getTime()) || time.getHours() !== 3 || time.getMinutes() !== 33) return false;
    if (!(Number(dice?.den) > 512)) return false;
    return unlock('nightObserver', time);
  }

  function recordChallengeRoll(dice, rolledAt = now(), context = {}) {
    const time = rolledAt instanceof Date ? rolledAt : new Date(rolledAt);
    if (!Number.isFinite(time.getTime())) return false;
    let changed = false;
    if (!context.angelUsed) {
      const denominator = Number(dice?.den) || 0;
      if (denominator >= 1000000) changed = unlock('noAngel1m', time) || changed;
      if (denominator >= 10000000) changed = unlock('noAngel10m', time) || changed;
      if (denominator >= 50000000) changed = unlock('noAngel50m', time) || changed;
    }
    const weatherTypes = Array.isArray(context.weatherTypes) ? context.weatherTypes : [context.weatherTypes];
    if (dice?.id === 'd64' && weatherTypes.includes('glitch')) changed = unlock('glitchErrorCode', time) || changed;
    return changed;
  }

  function recordSuccessfulWeatherSummon(eventId) {
    const key = String(eventId || '').trim();
    if (!key) return false;
    const state = getState();
    state.hiddenAchievementProgress = state.hiddenAchievementProgress
      && typeof state.hiddenAchievementProgress === 'object'
      ? state.hiddenAchievementProgress
      : {};
    const progress = state.hiddenAchievementProgress;
    const eventIds = Array.isArray(progress.glitchWeatherSummonEventIds)
      ? [...new Set(progress.glitchWeatherSummonEventIds.map(String).filter(Boolean))].slice(-3)
      : (progress.lastGlitchWeatherSummonEventId ? [String(progress.lastGlitchWeatherSummonEventId)] : []);
    if (eventIds.includes(key)) return false;

    const currentCount = Math.min(3, Math.max(0, Math.floor(Number(progress.glitchWeatherSummons) || 0)));
    if (currentCount >= 3) return unlock('glitchSummoner');
    if (state.achievements?.hidden_glitch_summoner?.rewardGiven) return false;

    eventIds.push(key);
    progress.glitchWeatherSummonEventIds = eventIds.slice(-3);
    progress.lastGlitchWeatherSummonEventId = key;
    progress.glitchWeatherSummons = Math.min(3, Math.max(currentCount, eventIds.length - 1) + 1);
    if (progress.glitchWeatherSummons >= 3) return unlock('glitchSummoner');
    save();
    return true;
  }

  return { recordSuccessfulRoll, recordChallengeRoll, recordSuccessfulWeatherSummon };
}
