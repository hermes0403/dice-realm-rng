export function addWeatherDiceOdds(entries, pool, weatherTypes, minimumDenominator = 2049) {
  const activeWeatherTypes = new Set(Array.isArray(weatherTypes) ? weatherTypes : [weatherTypes]);
  const baseTotal = entries.reduce((sum, entry) => sum + entry.weight, 0);
  if (baseTotal > 0) entries.forEach(entry => { entry.weight = entry.weight / baseTotal * 100; });
  const weatherDice = pool.filter(dice => activeWeatherTypes.has(dice.weather) && Number(dice.den) >= minimumDenominator);
  if (!weatherDice.length) return entries;
  const donors = entries.filter(entry => entry.weight > 10);
  const donorTotal = donors.reduce((sum, entry) => sum + entry.weight, 0);
  const reserve = weatherDice.length;
  if (donorTotal <= reserve) return entries;
  donors.forEach(entry => { entry.weight -= reserve * (entry.weight / donorTotal); });
  weatherDice.forEach(dice => entries.push({ dice, weight: 1 }));
  return entries;
}

import { applyGlitchWeight } from './glitch-dice.js?v=20261114-t0087-heaven-probability';
import { addDiceToBag } from './dice-locks.js';
import { isAutoSellDiceEligible } from './auto-sell-dice.js?v=20261203-t0200-christmas-auto-sell';
import { buildHeavenBaseEntries, applyHeavenPotionWeights, heavenWeatherBonus, applyHeavenWeatherWeights, consumeHeavenPotionCharge } from './heaven-potion-odds.js?v=20261130-t0175-heaven-potion-iii-701';
/**
 * Dice rolling, reveal effects and automatic-roll controls.
 * The composition root owns shared game state and supplies all game services.
 */
export function createDiceSystem(deps) {
  const {
    D,
    POTIONS,
    KEY,
    timerManager,
    supabaseClient,
    getState,
    getCurrentUser,
    getWeather,
    luck,
    speed,
    byId,
    format,
    chanceText,
    totalDice,
    go,
    toast,
    isLockHeld,
    isHeartbeatActive,
    getDeviceLockId = () => '',
    adoptServerRoll = () => false,
    scheduleUnlock,
    applyPetRollSkills,
    potionMaterialTotal,
    coinEarningMultiplier = () => 1,
    checkAchievements,
    checkDailyReward,
    save,
    autoDepositRolledWeatherDice,
    broadcastRareRoll,
    render,
    recordWeeklyRoll = () => {},
    recordSuccessfulRoll = () => false,
    recordChallengeRoll = () => false,
    documentRef
  } = deps;

  let autoTimer = null;
  let autoWatchdog = null;
  let rolling = false;
  let rollingStartedAt = 0;
  let revealAwaitingDismiss = false;
  let autoRevealSequence = 0;
  let rollSequence = 0;
  let pendingCloudRollRequestId = null;

  function withTimeout(promise, timeoutMs, label) {
    let timeoutHandle = null;
    const timeout = new Promise((_, reject) => {
      timeoutHandle = timerManager.setTimeout(
        () => reject(new Error(label + '逾時')),
        timeoutMs,
        'dice-roll-timeout'
      );
    });
    return Promise.race([Promise.resolve(promise), timeout])
      .finally(() => {
        if (timeoutHandle !== null) timerManager.clearTimeout(timeoutHandle);
      });
  }

  function releaseRoll(sequence = rollSequence) {
    if (sequence !== rollSequence) return false;
    rolling = false;
    rollingStartedAt = 0;
    documentRef.getElementById('rollBtn')?.classList.remove('roll-progress');
    documentRef.getElementById('autoBtn')?.classList.remove('roll-progress');
    documentRef.getElementById('rollBtn')?.removeAttribute('disabled');
    documentRef.getElementById('diceFace')?.classList.remove('rolling');
    return true;
  }

  function startAutoWatchdog() {
    if (autoWatchdog) timerManager.clearInterval(autoWatchdog);
    autoWatchdog = timerManager.setInterval(() => {
      if (!autoTimer || !rolling || !rollingStartedAt || revealAwaitingDismiss) return;
      if (Date.now() - rollingStartedAt < 45000) return;
      console.warn('自動擲骰流程逾時，已解除卡住狀態');
      rollSequence++;
      releaseRoll(rollSequence);
      if (totalDice() < (Number(getState().bagCapacity) || 35)) doRoll();
    }, 10000, 'auto-roll-watchdog');
  }

  function stopAutoWatchdog() {
    if (autoWatchdog) timerManager.clearInterval(autoWatchdog);
    autoWatchdog = null;
  }

  const addWeatherOdds = addWeatherDiceOdds;

  function isHalloweenDice(dice) {
    return ['d33', 'd34', 'd35', 'd36'].includes(dice?.id);
  }

  function halloweenDiceUnavailable() {
    const now = new Date();
    return now.getFullYear() > 2026
      || (now.getFullYear() === 2026
        && (now.getMonth() > 10 || (now.getMonth() === 10 && now.getDate() >= 1)));
  }


  function weightedRoll() {
    const state = getState();
    const angel = (Number(state.potions?.angelCharges) || 0) > 0;
    const angelMode = state.potions?.angelMode || 'angel1';
    const heaven2 = angelMode === 'angel2' || angelMode === 'angel3';
    const weatherState = getWeather();
    const weather = weatherState.type || 'sunny';
    const weatherTypes = weatherState.types || [weather];
    const isGlitchWeather = weatherTypes.includes('glitch');
    const pool = D.filter(dice => (!dice.weather || weatherTypes.includes(dice.weather))
      && (!isHalloweenDice(dice) || !halloweenDiceUnavailable()));
    const boostLuck = Math.max(0, Number(luck()) || 0);


    if (angel) {
      const entries = applyHeavenWeatherWeights(
        applyHeavenPotionWeights(buildHeavenBaseEntries(byId, heaven2, boostLuck > 100), angelMode),
        weatherTypes,
        heaven2,
        angel
      );
      const withWeatherDice = addWeatherOdds(entries, pool, weatherTypes, heaven2 ? 16384 : 2049);
      const total = withWeatherDice.reduce((sum, entry) => sum + entry.weight, 0);
      let roll = Math.random() * total;
      for (const entry of withWeatherDice) {
        roll -= entry.weight;
        if (roll < 0) return entry.dice;
      }
      return withWeatherDice[withWeatherDice.length - 1]?.dice || byId(heaven2 ? 'd14' : 'd12');
    }

    // 一般擲骰沿用原本的分級運氣權重。
    const tenthRoll = (Number(state.rolls) || 0) % 10 === 0;
    const currentLuck = Math.max(0, Number(luck()) || 0);
    const effective = Math.max(0, Math.min(500, currentLuck + (tenthRoll ? 100 : 0)));
    const weights = pool.map(dice => {
      const weatherBonus = heavenWeatherBonus(dice, weatherTypes, false, false);
      const rollDen = Number(dice.den) / (1 + weatherBonus / 100);
      // 每 100% 運氣，稀有骰子的相對權重增加 100%；不把加成截斷在 200%。
      const factor = dice.den > 1024 ? 1 + effective / 100 : 1;
      return applyGlitchWeight(dice, (1 / Math.max(2, rollDen)) * factor, isGlitchWeather);
    });
    const total = weights.reduce((sum, weight) => sum + weight, 0);
    let roll = Math.random() * total;
    for (let i = 0; i < pool.length; i++) {
      roll -= weights[i];
      if (roll <= 0) return pool[i];
    }
    return pool[0];
  }

  function wait(ms) {
    return new Promise(resolve => timerManager.setTimeout(resolve, ms, 'dice-reveal-delay'));
  }

  function playRevealSound(tier, glitch = false) {
    let context;
    try {
      const AudioContextClass = documentRef.defaultView?.AudioContext || documentRef.defaultView?.webkitAudioContext;
      if (!AudioContextClass) return;
      context = new AudioContextClass();
      const now = context.currentTime;
      const master = context.createGain();
      master.gain.setValueAtTime(0.0001, now);
      master.gain.exponentialRampToValueAtTime(0.12, now + 0.08);
      master.gain.exponentialRampToValueAtTime(0.0001, now + 1.9);
      master.connect(context.destination);
      const patterns = {
        comet: [523.25, 783.99, 1046.5],
        rare: [392, 523.25, 659.25],
        anomaly: [220, 277.18, 440, 554.37],
        mythic: [196, 392, 587.33, 783.99],
        cosmic: [130.81, 196, 261.63, 392, 587.33, 880],
        halloween: [392, 311.13, 466.16],
        glitch: [110, 880, 165, 660]
      };
      const notes = patterns[glitch ? 'glitch' : tier] || patterns.rare;
      notes.forEach((frequency, index) => {
        const start = now + index * (tier === 'cosmic' ? 0.22 : 0.2);
        const oscillator = context.createOscillator();
        const envelope = context.createGain();
        oscillator.type = glitch ? 'square' : 'sine';
        oscillator.frequency.setValueAtTime(frequency, start);
        oscillator.frequency.exponentialRampToValueAtTime(Math.max(65, frequency * 1.22), start + 0.24);
        envelope.gain.setValueAtTime(0.0001, start);
        envelope.gain.exponentialRampToValueAtTime(0.42, start + 0.035);
        envelope.gain.exponentialRampToValueAtTime(0.0001, start + 0.62);
        oscillator.connect(envelope);
        envelope.connect(master);
        oscillator.start(start);
        oscillator.stop(start + 0.64);
      });
      const resumed = context.resume?.();
      if (resumed && typeof resumed.catch === 'function') resumed.catch(() => {});
      timerManager.setTimeout(() => {
        try { context.close(); } catch {}
      }, 2400, 'rarity-reveal-audio-cleanup');
    } catch (error) {
      try { context?.close(); } catch {}
    }
  }

  function waitForRevealDismiss(overlay) {
    const button = documentRef.getElementById('rarityRevealContinue');
    if (!button) return Promise.resolve();
    button.disabled = false;
    button.textContent = '確認並繼續';
    revealAwaitingDismiss = true;
    return new Promise(resolve => {
      const finish = () => {
        button.removeEventListener('click', finish);
        documentRef.removeEventListener('keydown', onKeyDown);
        revealAwaitingDismiss = false;
        resolve();
      };
      const onKeyDown = event => {
        if (event.key !== 'Enter' && event.key !== 'Escape') return;
        event.preventDefault();
        finish();
      };
      button.addEventListener('click', finish, { once: true });
      documentRef.addEventListener('keydown', onKeyDown);
      button.focus?.();
    });
  }

  async function playRarityReveal(dice) {
    const overlay = documentRef.getElementById('rarityOverlay');
    if (!overlay) return;
    if (documentRef.hidden) {
      overlay.className = 'rarity-overlay';
      return;
    }
    const isGlitchDice = !!dice.glitchBonus;
    const den = Number(dice.den) || 0;
    const tier = den === 4096 ? 'comet'
      : den < 100000 ? 'rare'
      : den < 1000000 ? 'anomaly'
      : den < 10000000 ? 'mythic'
      : 'cosmic';
    const staged = tier !== 'rare';
    const continueButton = documentRef.getElementById('rarityRevealContinue');
    if (continueButton) { continueButton.disabled = true; continueButton.textContent = '揭示中…'; }
    overlay.className = 'rarity-overlay show tier-' + tier + (staged ? ' blackout' : '') + (isGlitchDice ? ' glitch-reveal' : '');
    const revealColor = den >= 10000 && den < 100000 ? '#a98aff' : den >= 1000000 ? '#e9d5ff' : dice.color;
    overlay.style.setProperty('--reveal-color', revealColor);
    overlay.classList.toggle('star-reveal', den >= 1000000);
    const titles = {
      comet: '✦ COMET AWAKENING ✦',
      rare: '✧ RARE DISCOVERY ✧',
      anomaly: '⚠ SPATIAL ANOMALY ⚠',
      mythic: '✦ MYTHIC MANIFESTATION ✦',
      cosmic: '✧ COSMIC TRANSCENDENCE ✧'
    };
    documentRef.getElementById('rarityRevealTitle').textContent = isGlitchDice ? '⚠ SYSTEM BREACH DETECTED ⚠' : titles[tier];
    const icon = documentRef.getElementById('rarityRevealIcon');
    icon.textContent = dice.icon;
    icon.classList.toggle('halloween-compact', ['d33', 'd34', 'd35', 'd36'].includes(dice.id));
    icon.classList.toggle('silent-dice-icon', dice.id === 'd78');
    icon.classList.toggle('sealed-archive-icon', dice.id === 'd79');
    documentRef.getElementById('rarityRevealName').textContent = dice.name;
    documentRef.getElementById('rarityRevealOdds').textContent = chanceText(dice);
    playRevealSound(tier, isGlitchDice);
    // 自動擲骰時，稀有揭示只播放短暫展示，不等待玩家按鈕，也不阻塞下一抽。
    if (autoTimer) {
      overlay.className = 'rarity-overlay show tier-' + tier + (isGlitchDice ? ' glitch-reveal' : '');
      const revealSequence = ++autoRevealSequence;
      timerManager.setTimeout(() => {
        if (revealSequence !== autoRevealSequence) return;
        overlay.className = 'rarity-overlay';
        icon.classList.remove('halloween-compact', 'silent-dice-icon', 'sealed-archive-icon');
      }, 1500, 'auto-rarity-reveal-cleanup');
      return;
    }
    if (staged) {
      await wait(den >= 10000000 ? 1350 : den >= 1000000 ? 1150 : tier === 'comet' ? 720 : 750);
      overlay.classList.remove('blackout');
      overlay.classList.add('show');
      await wait(tier === 'cosmic' ? 4200 : tier === 'mythic' ? 3400 : tier === 'anomaly' ? 2600 : 2080);
    } else {
      await wait(1500);
    }
    await waitForRevealDismiss(overlay);
    overlay.className = 'rarity-overlay';
    icon.classList.remove('halloween-compact', 'silent-dice-icon', 'sealed-archive-icon');
  }

  async function playSmallReveal(dice, label = 'SPECIAL DISCOVERY') {
    const overlay = documentRef.getElementById('rarityOverlay');
    if (!overlay) return;
    if (documentRef.hidden) {
      overlay.classList.remove('show', 'blackout', 'common');
      return;
    }
    const card = overlay.querySelector('.rarity-reveal-card');
    const continueButton = documentRef.getElementById('rarityRevealContinue');
    if (continueButton) { continueButton.disabled = true; continueButton.textContent = '揭示中…'; }
    overlay.className = 'rarity-overlay show common';
    card.classList.add('small-reveal-card');
    overlay.style.setProperty('--reveal-color', dice.color);
    documentRef.getElementById('rarityRevealTitle').textContent = label;
    const icon = documentRef.getElementById('rarityRevealIcon');
    icon.textContent = dice.icon;
    icon.classList.toggle('halloween-compact', ['d33', 'd34', 'd35', 'd36'].includes(dice.id));
    documentRef.getElementById('rarityRevealName').textContent = dice.name;
    documentRef.getElementById('rarityRevealOdds').textContent = chanceText(dice);
    playRevealSound('halloween');
    if (autoTimer) {
      const revealSequence = ++autoRevealSequence;
      timerManager.setTimeout(() => {
        if (revealSequence !== autoRevealSequence) return;
        overlay.classList.remove('show', 'blackout', 'common');
        card.classList.remove('small-reveal-card');
        icon.classList.remove('halloween-compact');
      }, 900, 'auto-small-reveal-cleanup');
      return;
    }
    await wait(720);
    await waitForRevealDismiss(overlay);
    overlay.classList.remove('show', 'blackout', 'common');
    card.classList.remove('small-reveal-card');
  }

  async function processCloudRoll(currentRollSequence) {
    const requestId = pendingCloudRollRequestId || crypto.randomUUID();
    pendingCloudRollRequestId = requestId;
    let response;
    try {
      response = await withTimeout(supabaseClient.rpc('roll_dice', { p_request_id: requestId, p_device_id: getDeviceLockId() }), 30000, '伺服器擲骰');
    } catch (error) { if (error?.code) pendingCloudRollRequestId = null; throw error; }
    const { data, error } = response || {};
    if (error) { if (error.code) pendingCloudRollRequestId = null; throw error; }
    if (!data?.ok || !data?.save_data || !data?.dice_id) { pendingCloudRollRequestId = null; throw new Error('伺服器沒有回傳完整擲骰結果'); }
    if (!adoptServerRoll(data.save_data, data.updated_at)) throw new Error('伺服器已完成擲骰，但本機雲端存檔尚未同步；請重新嘗試同步同一筆結果');
    pendingCloudRollRequestId = null;
    if (currentRollSequence !== rollSequence) return;
    const dice = byId(data.dice_id);
    if (!dice) throw new Error('伺服器骰子目錄與前端圖鑑不同步：' + data.dice_id);
    const currentState = getState();
    const weatherTypes = Array.isArray(data.weather_types) && data.weather_types.length ? data.weather_types : ['sunny'];
    const weather = { type: weatherTypes[0], types: weatherTypes };
    const angelUsed = !!data.heaven_potion_mode;
    const tenthRoll = Number(currentState.rolls) % 10 === 0;
    const isNew = !!data.is_new, sold = !!data.auto_sold, autoCollected = !!data.auto_collected, autoWeatherDeposit = !!data.auto_weather_deposit;
    const giftCoinWon = !!data.gift_coin_won, petSkillReward = Math.max(0, Number(data.pet_skill_reward) || 0);
    const now = data.updated_at || new Date().toISOString();
    const halloweenVariant = ['d33','d34','d35','d36'].includes(dice.id);
    const face = documentRef.getElementById('diceFace');
    face.classList.remove('rolling');
    face.style.color = dice.color;
    face.style.borderColor = dice.color;
    face.style.boxShadow = dice.id === 'd78' ? 'none' : dice.id === 'd79' ? ('0 0 24px ' + dice.color + '88,inset 0 0 16px ' + dice.color + '35') : ('0 0 35px ' + dice.color + '55,inset 0 0 24px ' + dice.color + '20');
    face.classList.toggle('silent-dice', dice.id === 'd78');
    face.classList.toggle('sealed-archive', dice.id === 'd79');
    face.textContent = dice.icon;
    face.classList.toggle('halloween-compact', halloweenVariant);
    documentRef.getElementById('resultName').textContent = dice.name;
    documentRef.getElementById('resultRarity').textContent = chanceText(dice);
    const resultDetail = (sold || autoCollected) ? '' : (isNew ? '✦ 首次發現！' : '獲得 ×' + (Number(currentState.bag?.[dice.id]) || 0));
    documentRef.getElementById('resultSub').textContent = [resultDetail, new Date(now).toLocaleTimeString()].filter(Boolean).join(' · ');
    recordWeeklyRoll();
    recordSuccessfulRoll(dice, new Date(now));
    recordChallengeRoll(dice, new Date(now), { angelUsed, weatherTypes });
    save();
    if (autoCollected) toast('已自動保留藥水材料：' + dice.name);
    else if (sold) toast('已出售 ' + dice.name);
    else if (autoWeatherDeposit) toast('抽到符合門檻的天氣骰子，正在自動添加…');
    else if (isNew) toast('新發現：' + dice.name + '！');
    else if (dice.den >= 2048) toast('稀有發現：' + dice.name);
    if (tenthRoll) toast('第 10 抽觸發雙倍運氣！本抽運氣 ×2');
    if (petSkillReward > 0) toast('寵物技能觸發：額外獲得 +' + format(petSkillReward) + '
    const user = getCurrentUser();
    if (rolling) return;
    if (user && isLockHeld()) scheduleUnlock(user);
    if (user && !isHeartbeatActive()) {
      toast('帳號裝置鎖定尚未確認，請重新登入');
      return;
    }
    if (totalDice() >= (Number(state.bagCapacity) || 35)) {
      go('inventory');
      toast('背包已滿，請先出售骰子或擴充容量');
      return;
    }

    rolling = true;
    rollingStartedAt = Date.now();
    const currentRollSequence = ++rollSequence;
    // Offline mode keeps the local roll path. Cloud counters advance only inside roll_dice.
    const cloudRoll = !!(user && supabaseClient);
    if (!cloudRoll) {
      state.rolls = Math.max(0, Number(state.rolls) || 0) + 1;
      recordWeeklyRoll();
      save();
    }
    const face = documentRef.getElementById('diceFace');
    face.classList.remove('silent-dice', 'sealed-archive');
    face.classList.add('rolling');
    const rollButton = documentRef.getElementById('rollBtn');
    const autoButton = documentRef.getElementById('autoBtn');
    const rollDuration = Math.max(50, 950 / (1 + speed() / 100));
    rollButton.style.setProperty('--roll-duration', rollDuration + 'ms');
    autoButton.style.setProperty('--roll-duration', rollDuration + 'ms');
    rollButton.classList.remove('roll-progress');
    autoButton.classList.remove('roll-progress');
    void rollButton.offsetWidth;
    rollButton.classList.add('roll-progress');
    rollButton.disabled = true;

    timerManager.setTimeout(async () => {
      if (currentRollSequence !== rollSequence) return;
      try {
        if (cloudRoll) { await processCloudRoll(currentRollSequence); return; }
        const currentState = getState();
        const angelUsed = (Number(currentState.potions?.angelCharges) || 0) > 0;
        const tenthRoll = (Number(currentState.rolls) || 0) % 10 === 0;

        // 先以本抽開始前的寵物幸運 charge 計算權重，再於本抽套用技能並扣除 charge。
        const dice = weightedRoll();
        const petSkillReward = Math.floor((Number(applyPetRollSkills(dice)) || 0) * coinEarningMultiplier());

        const weather = getWeather();
        if (weather.type === 'dumpling' && Number(dice.den) === 32000 && !currentState.dumplingWeatherRewardClaimed) {
          currentState.dumplingWeatherRewardClaimed = true;
          save();
          toast('🥟 水餃天氣限定獎勵！你抽中了 1/32,000 一般骰子，每位玩家限領一次！');
          const note = documentRef.createElement('div');
          note.textContent = '🥟 恭喜！你在水餃天氣中抽中 1/32,000 一般骰子，限定獎勵已領取！';
          note.style.cssText = 'position:fixed;z-index:100000;top:18%;left:50%;transform:translateX(-50%);width:min(92vw,560px);padding:16px;border:1px solid #f5c66b;border-radius:14px;background:linear-gradient(135deg,#3a2110,#15101a);color:#fff;text-align:center;font-weight:900;box-shadow:0 0 28px #f5b84a66';
          documentRef.body.appendChild(note);
          timerManager.setTimeout(() => note.remove(), 6500, 'dice-special-note');
        }

        const halloweenVariant = ['d33', 'd34', 'd35', 'd36'].includes(dice.id);
        const now = new Date().toISOString();
        const isNew = !currentState.first[dice.id] && !currentState.bag[dice.id];
        if (angelUsed) consumeHeavenPotionCharge(currentState.potions);
        if (petSkillReward > 0) {
          currentState.coins = (Number(currentState.coins) || 0) + petSkillReward;
          currentState.quest.coinsEarned = (Number(currentState.quest.coinsEarned) || 0) + petSkillReward;
        }

        currentState.quest.rolls++;
        currentState.rollCounts = currentState.rollCounts || {};
        currentState.rollCounts[dice.id] = (Number(currentState.rollCounts[dice.id]) || 0) + 1;
        let giftCoinWon = false;
        if (Math.random() < 0.02) {
          currentState.giftCoins = Math.max(0, Number(currentState.giftCoins) || 0) + 1;
          giftCoinWon = true;
          const balance = documentRef.getElementById('giftCoinBalance');
          if (balance) balance.textContent = String(currentState.giftCoins);
          const buyButton = documentRef.getElementById('buyEventEggBtn');
          if (buyButton) buyButton.disabled = !getCurrentUser() || currentState.giftCoins < 10;
          const reward = documentRef.createElement('div');
          reward.className = 'gift-coin-reward';
          reward.setAttribute('role', 'status');
          reward.innerHTML = '<span class="gift-coin-reward-icon">🎁</span><strong>+1 禮物幣</strong><small>幸運獎勵 · 2%</small>';
          documentRef.body.appendChild(reward);
          timerManager.setTimeout(() => reward.remove(), 2300, 'gift-coin-reward');
        }
        if (!currentState.first[dice.id]) currentState.first[dice.id] = now;

        let sold = false;
        const autoWeatherDeposit = !!(dice.weather && currentState.autoDepositWeatherEnabled
          && (currentState.autoDepositDice || []).includes(dice.id) && getCurrentUser() && supabaseClient);
        const autoCollected = !!(!dice.weather && currentState.potions?.autoAdd
          && (currentState.potions.autoAddPotions || []).some(potionId => {
            const potion = POTIONS.find(item => item.id === potionId);
            return potion && potion.recipe.some(([materialId]) => materialId === dice.id);
          }) && potionMaterialTotal() < 4);

        if (autoCollected) {
          currentState.potions.materials = currentState.potions.materials || {};
          currentState.potions.materials[dice.id] = (Number(currentState.potions.materials[dice.id]) || 0) + 1;
        }
        if (autoCollected) {
          sold = false;
        } else if (!autoWeatherDeposit && isAutoSellDiceEligible(dice, currentState.autoDeleteDice)) {
          const saleTotal = Math.max(1, Number(coinEarningMultiplier()) || 1) + (Number(currentState.moneyPotionRemainder) || 0);
          const saleIncome = Math.floor(saleTotal);
          currentState.moneyPotionRemainder = saleTotal - saleIncome;
          currentState.coins = (Number(currentState.coins) || 0) + saleIncome;
          currentState.quest.coinsEarned = (Number(currentState.quest.coinsEarned) || 0) + saleIncome;
          currentState.autoSold = (Number(currentState.autoSold) || 0) + 1;
          sold = true;
        } else {
          addDiceToBag(currentState, dice.id, 1);
        }

        currentState.rollHistory = Array.isArray(currentState.rollHistory) ? currentState.rollHistory : [];
        currentState.rollHistory.unshift({
          diceId: dice.id,
          name: dice.name,
          icon: dice.icon,
          den: Number(dice.den) || 0,
          color: dice.color || '',
          time: now,
          disposition: autoCollected ? 'material' : sold ? 'sold' : autoWeatherDeposit ? 'weather' : 'bag'
        });
        currentState.rollHistory = currentState.rollHistory.slice(0, 10);

        if (!currentState.best || dice.den > currentState.best.den) {
          currentState.best = { id: dice.id, den: dice.den, time: now };
        }
        if (dice.den >= 2048) currentState.quest.rare++;

        face.classList.remove('rolling');
        face.style.color = dice.color;
        face.style.borderColor = dice.color;
        face.style.boxShadow = dice.id === 'd78' ? 'none' : dice.id === 'd79' ? `0 0 24px ${dice.color}88,inset 0 0 16px ${dice.color}35` : `0 0 35px ${dice.color}55,inset 0 0 24px ${dice.color}20`;
        face.classList.toggle('silent-dice', dice.id === 'd78');
        face.classList.toggle('sealed-archive', dice.id === 'd79');
        face.textContent = dice.icon;
        face.classList.toggle('halloween-compact', ['d33', 'd34', 'd35', 'd36'].includes(dice.id));
        documentRef.getElementById('resultName').textContent = dice.name;
        documentRef.getElementById('resultRarity').textContent = chanceText(dice);
        const resultDetail = (sold || autoCollected) ? '' : (isNew ? '✦ 首次發現！' : '獲得 ×' + (Number(currentState.bag[dice.id]) || 0));
        documentRef.getElementById('resultSub').textContent = [resultDetail, new Date(now).toLocaleTimeString()].filter(Boolean).join(' · ');

        // Hidden achievements only inspect a completed, successful roll result.
        recordSuccessfulRoll(dice, new Date(now));
        recordChallengeRoll(dice, new Date(now), { angelUsed, weatherTypes: weather.types || [weather.type] });
        // Persist the completed result and inventory changes before announcements or reveal delays.
        save();

        if (autoCollected) toast('已自動保留藥水材料：' + dice.name);
        else if (sold) toast('已出售 ' + dice.name);
        else if (autoWeatherDeposit) toast('抽到符合門檻的天氣骰子，正在自動添加…');
        else if (isNew) toast('新發現：' + dice.name + '！');
        else if (dice.den >= 2048) toast('稀有發現：' + dice.name);
        if (tenthRoll) toast('第 10 抽觸發雙倍運氣！本抽運氣 ×2');
        if (petSkillReward > 0) toast('寵物技能觸發：額外獲得 +' + format(petSkillReward) + '$');
        if (giftCoinWon) toast('🎁 擲骰獎勵：獲得 1 枚禮物幣！');
        Promise.resolve().then(() => broadcastRareRoll(dice, weather.type)).catch(error => {
          console.warn('稀有擲骰公告送出失敗', error);
        });
        checkAchievements();
        checkDailyReward();
        if (autoWeatherDeposit) {
          save();
          try {
            await withTimeout(
              autoDepositRolledWeatherDice(dice),
              30000,
              '天氣骰子自動投入'
            );
          } catch (error) {
            console.warn('天氣骰子自動投入未能及時完成', error);
          }
        }
        if (halloweenVariant) await playSmallReveal(dice, 'HALLOWEEN VARIANT');
        else if (dice.den === 4096) await playRarityReveal(dice);
        else if (dice.den >= 10000) await playRarityReveal(dice);
        if (currentRollSequence !== rollSequence) return;

        timerManager.setTimeout(() => {
          if (!releaseRoll(currentRollSequence)) return;
          save();
          render();
          if (autoTimer && totalDice() < (Number(getState().bagCapacity) || 35)) {
            requestAnimationFrame(() => {
              if (autoTimer && !rolling) doRoll();
            });
          }
        }, 250, 'dice-roll-settle');
      } catch (error) {
        console.error('擲骰流程發生錯誤', error);
        releaseRoll(currentRollSequence);
        toast('擲骰失敗，請重新嘗試；詳細錯誤已記錄。');
      }
    }, Math.max(50, 650 / (1 + speed() / 100)), 'dice-roll-processing');
  }

  function stopAuto() {
    if (autoTimer) timerManager.clearInterval(autoTimer);
    autoTimer = null;
    stopAutoWatchdog();
    documentRef.getElementById('autoBtn').classList.remove('roll-progress');
    documentRef.getElementById('autoBtn').disabled = false;
    documentRef.getElementById('stopBtn').disabled = true;
  }

  function restartAutoInterval() {
    if (!autoTimer) return;
    timerManager.clearInterval(autoTimer);
    autoTimer = timerManager.setInterval(() => {
      if (totalDice() >= (Number(getState().bagCapacity) || 35)) {
        stopAuto();
        go('inventory');
        toast('背包已滿，自動擲骰停止');
        return;
      }
      if (!rolling) doRoll();
    }, Math.max(50, 950 / (1 + speed() / 100)), 'auto-roll');
    startAutoWatchdog();
  }

  let autoRollUISetup = false;
  function setupAutoRollUI() {
    if (autoRollUISetup) return false;
    autoRollUISetup = true;
    documentRef.getElementById('autoBtn').onclick = () => {
      if (autoTimer || totalDice() >= (Number(getState().bagCapacity) || 35)) {
        if (totalDice() >= (Number(getState().bagCapacity) || 35)) go('inventory');
        return;
      }
      documentRef.getElementById('autoBtn').disabled = true;
      documentRef.getElementById('stopBtn').disabled = false;
      autoTimer = timerManager.setInterval(() => {
        if (totalDice() >= (Number(getState().bagCapacity) || 35)) {
          stopAuto();
          go('inventory');
          toast('背包已滿，自動擲骰停止');
          return;
        }
        if (!rolling) doRoll();
      }, Math.max(50, 950 / (1 + speed() / 100)), 'auto-roll');
      startAutoWatchdog();
      toast('自動擲骰已開始');
    };
    documentRef.getElementById('stopBtn').onclick = stopAuto;

    // 切換瀏覽器分頁不停止自動擲骰；回到可見狀態後立即恢復擲骰。
    documentRef.addEventListener('visibilitychange', () => {
      if (documentRef.hidden) {
        const overlay = documentRef.getElementById('rarityOverlay');
        overlay?.classList.remove('show', 'blackout', 'common', 'tier-rare', 'tier-mythic', 'tier-cosmic');
      } else if (autoTimer && totalDice() < (Number(getState().bagCapacity) || 35)) {
        if (rolling && rollingStartedAt && Date.now() - rollingStartedAt >= 15000) {
          console.warn('頁面恢復後偵測到擲骰卡住，正在恢復自動擲骰');
          rollSequence++;
          releaseRoll(rollSequence);
        }
        if (!rolling) doRoll();
      }
    });
    const resumeAutoRoll = () => {
      if (!autoTimer || totalDice() >= (Number(getState().bagCapacity) || 35)) return;
      if (rolling && rollingStartedAt && Date.now() - rollingStartedAt >= 15000) {
        console.warn('頁面重新取得焦點後偵測到擲骰卡住，正在恢復自動擲骰');
        rollSequence++;
        releaseRoll(rollSequence);
      }
      if (!rolling) doRoll();
    };
    documentRef.addEventListener('pageshow', resumeAutoRoll);
    documentRef.addEventListener('focus', resumeAutoRoll);
    return true;
  }

  return {
    doRoll,
    stopAuto,
    restartAutoInterval,
    isRolling: () => rolling,
    isAutoRolling: () => !!autoTimer,
    setupAutoRollUI
  };
}
);
    if (giftCoinWon) {
      const balance = documentRef.getElementById('giftCoinBalance'); if (balance) balance.textContent = String(currentState.giftCoins || 0);
      const buyButton = documentRef.getElementById('buyEventEggBtn'); if (buyButton) buyButton.disabled = !getCurrentUser() || currentState.giftCoins < 10;
      const reward = documentRef.createElement('div'); reward.className = 'gift-coin-reward'; reward.setAttribute('role','status');
      reward.innerHTML = '<span class="gift-coin-reward-icon">🎁</span><strong>+1 禮物幣</strong><small>幸運獎勵 · 2%</small>';
      documentRef.body.appendChild(reward); timerManager.setTimeout(() => reward.remove(),2300,'gift-coin-reward'); toast('🎁 擲骰獎勵：獲得 1 枚禮物幣！');
    }
    if (data.dumpling_weather_reward) {
      toast('🥟 水餃天氣限定獎勵已由伺服器確認領取！');
      const note = documentRef.createElement('div'); note.textContent = '🥟 恭喜！你在水餃天氣中抽中限定骰子，獎勵已領取！';
      note.style.cssText = 'position:fixed;z-index:100000;top:18%;left:50%;transform:translateX(-50%);width:min(92vw,560px);padding:16px;border:1px solid #f5c66b;border-radius:14px;background:linear-gradient(135deg,#3a2110,#15101a);color:#fff;text-align:center;font-weight:900;box-shadow:0 0 28px #f5b84a66';
      documentRef.body.appendChild(note); timerManager.setTimeout(() => note.remove(),6500,'dice-special-note');
    }
    Promise.resolve().then(() => broadcastRareRoll(dice,weather.type)).catch(error => console.warn('稀有擲骰公告送出失敗',error));
    checkAchievements(); checkDailyReward();
    if (autoWeatherDeposit) { try { await withTimeout(autoDepositRolledWeatherDice(dice),30000,'天氣骰子自動投入'); } catch (error) { console.warn('天氣骰子自動投入未能及時完成',error); } }
    if (halloweenVariant) await playSmallReveal(dice,'HALLOWEEN VARIANT'); else if (dice.den === 4096 || dice.den >= 10000) await playRarityReveal(dice);
    if (currentRollSequence !== rollSequence) return;
    timerManager.setTimeout(() => {
      if (!releaseRoll(currentRollSequence)) return; save(); render();
      if (autoTimer && totalDice() < (Number(getState().bagCapacity) || 35)) requestAnimationFrame(() => { if (autoTimer && !rolling) doRoll(); });
    },250,'dice-roll-settle');
  }
  function doRoll() {
    const state = getState();
    const user = getCurrentUser();
    if (rolling) return;
    if (user && isLockHeld()) scheduleUnlock(user);
    if (user && !isHeartbeatActive()) {
      toast('帳號裝置鎖定尚未確認，請重新登入');
      return;
    }
    if (totalDice() >= (Number(state.bagCapacity) || 35)) {
      go('inventory');
      toast('背包已滿，請先出售骰子或擴充容量');
      return;
    }

    rolling = true;
    rollingStartedAt = Date.now();
    const currentRollSequence = ++rollSequence;
    // 先立即消耗本次擲骰序號並寫入本機，避免動畫期間重新整理重複取得第 10 抽雙倍。
    state.rolls = Math.max(0, Number(state.rolls) || 0) + 1;
    recordWeeklyRoll();
    // Persist the roll counter to both local save scopes immediately.
    save();
    const face = documentRef.getElementById('diceFace');
    face.classList.remove('silent-dice', 'sealed-archive');
    face.classList.add('rolling');
    const rollButton = documentRef.getElementById('rollBtn');
    const autoButton = documentRef.getElementById('autoBtn');
    const rollDuration = Math.max(50, 950 / (1 + speed() / 100));
    rollButton.style.setProperty('--roll-duration', rollDuration + 'ms');
    autoButton.style.setProperty('--roll-duration', rollDuration + 'ms');
    rollButton.classList.remove('roll-progress');
    autoButton.classList.remove('roll-progress');
    void rollButton.offsetWidth;
    rollButton.classList.add('roll-progress');
    rollButton.disabled = true;

    timerManager.setTimeout(async () => {
      if (currentRollSequence !== rollSequence) return;
      try {
        const currentState = getState();
        const angelUsed = (Number(currentState.potions?.angelCharges) || 0) > 0;
        const tenthRoll = (Number(currentState.rolls) || 0) % 10 === 0;

        // 先以本抽開始前的寵物幸運 charge 計算權重，再於本抽套用技能並扣除 charge。
        const dice = weightedRoll();
        const petSkillReward = Math.floor((Number(applyPetRollSkills(dice)) || 0) * coinEarningMultiplier());

        const weather = getWeather();
        if (weather.type === 'dumpling' && Number(dice.den) === 32000 && !currentState.dumplingWeatherRewardClaimed) {
          currentState.dumplingWeatherRewardClaimed = true;
          save();
          toast('🥟 水餃天氣限定獎勵！你抽中了 1/32,000 一般骰子，每位玩家限領一次！');
          const note = documentRef.createElement('div');
          note.textContent = '🥟 恭喜！你在水餃天氣中抽中 1/32,000 一般骰子，限定獎勵已領取！';
          note.style.cssText = 'position:fixed;z-index:100000;top:18%;left:50%;transform:translateX(-50%);width:min(92vw,560px);padding:16px;border:1px solid #f5c66b;border-radius:14px;background:linear-gradient(135deg,#3a2110,#15101a);color:#fff;text-align:center;font-weight:900;box-shadow:0 0 28px #f5b84a66';
          documentRef.body.appendChild(note);
          timerManager.setTimeout(() => note.remove(), 6500, 'dice-special-note');
        }

        const halloweenVariant = ['d33', 'd34', 'd35', 'd36'].includes(dice.id);
        const now = new Date().toISOString();
        const isNew = !currentState.first[dice.id] && !currentState.bag[dice.id];
        if (angelUsed) consumeHeavenPotionCharge(currentState.potions);
        if (petSkillReward > 0) {
          currentState.coins = (Number(currentState.coins) || 0) + petSkillReward;
          currentState.quest.coinsEarned = (Number(currentState.quest.coinsEarned) || 0) + petSkillReward;
        }

        currentState.quest.rolls++;
        currentState.rollCounts = currentState.rollCounts || {};
        currentState.rollCounts[dice.id] = (Number(currentState.rollCounts[dice.id]) || 0) + 1;
        let giftCoinWon = false;
        if (Math.random() < 0.02) {
          currentState.giftCoins = Math.max(0, Number(currentState.giftCoins) || 0) + 1;
          giftCoinWon = true;
          const balance = documentRef.getElementById('giftCoinBalance');
          if (balance) balance.textContent = String(currentState.giftCoins);
          const buyButton = documentRef.getElementById('buyEventEggBtn');
          if (buyButton) buyButton.disabled = !getCurrentUser() || currentState.giftCoins < 10;
          const reward = documentRef.createElement('div');
          reward.className = 'gift-coin-reward';
          reward.setAttribute('role', 'status');
          reward.innerHTML = '<span class="gift-coin-reward-icon">🎁</span><strong>+1 禮物幣</strong><small>幸運獎勵 · 2%</small>';
          documentRef.body.appendChild(reward);
          timerManager.setTimeout(() => reward.remove(), 2300, 'gift-coin-reward');
        }
        if (!currentState.first[dice.id]) currentState.first[dice.id] = now;

        let sold = false;
        const autoWeatherDeposit = !!(dice.weather && currentState.autoDepositWeatherEnabled
          && (currentState.autoDepositDice || []).includes(dice.id) && getCurrentUser() && supabaseClient);
        const autoCollected = !!(!dice.weather && currentState.potions?.autoAdd
          && (currentState.potions.autoAddPotions || []).some(potionId => {
            const potion = POTIONS.find(item => item.id === potionId);
            return potion && potion.recipe.some(([materialId]) => materialId === dice.id);
          }) && potionMaterialTotal() < 4);

        if (autoCollected) {
          currentState.potions.materials = currentState.potions.materials || {};
          currentState.potions.materials[dice.id] = (Number(currentState.potions.materials[dice.id]) || 0) + 1;
        }
        if (autoCollected) {
          sold = false;
        } else if (!autoWeatherDeposit && isAutoSellDiceEligible(dice, currentState.autoDeleteDice)) {
          const saleTotal = Math.max(1, Number(coinEarningMultiplier()) || 1) + (Number(currentState.moneyPotionRemainder) || 0);
          const saleIncome = Math.floor(saleTotal);
          currentState.moneyPotionRemainder = saleTotal - saleIncome;
          currentState.coins = (Number(currentState.coins) || 0) + saleIncome;
          currentState.quest.coinsEarned = (Number(currentState.quest.coinsEarned) || 0) + saleIncome;
          currentState.autoSold = (Number(currentState.autoSold) || 0) + 1;
          sold = true;
        } else {
          addDiceToBag(currentState, dice.id, 1);
        }

        currentState.rollHistory = Array.isArray(currentState.rollHistory) ? currentState.rollHistory : [];
        currentState.rollHistory.unshift({
          diceId: dice.id,
          name: dice.name,
          icon: dice.icon,
          den: Number(dice.den) || 0,
          color: dice.color || '',
          time: now,
          disposition: autoCollected ? 'material' : sold ? 'sold' : autoWeatherDeposit ? 'weather' : 'bag'
        });
        currentState.rollHistory = currentState.rollHistory.slice(0, 10);

        if (!currentState.best || dice.den > currentState.best.den) {
          currentState.best = { id: dice.id, den: dice.den, time: now };
        }
        if (dice.den >= 2048) currentState.quest.rare++;

        face.classList.remove('rolling');
        face.style.color = dice.color;
        face.style.borderColor = dice.color;
        face.style.boxShadow = dice.id === 'd78' ? 'none' : dice.id === 'd79' ? `0 0 24px ${dice.color}88,inset 0 0 16px ${dice.color}35` : `0 0 35px ${dice.color}55,inset 0 0 24px ${dice.color}20`;
        face.classList.toggle('silent-dice', dice.id === 'd78');
        face.classList.toggle('sealed-archive', dice.id === 'd79');
        face.textContent = dice.icon;
        face.classList.toggle('halloween-compact', ['d33', 'd34', 'd35', 'd36'].includes(dice.id));
        documentRef.getElementById('resultName').textContent = dice.name;
        documentRef.getElementById('resultRarity').textContent = chanceText(dice);
        const resultDetail = (sold || autoCollected) ? '' : (isNew ? '✦ 首次發現！' : '獲得 ×' + (Number(currentState.bag[dice.id]) || 0));
        documentRef.getElementById('resultSub').textContent = [resultDetail, new Date(now).toLocaleTimeString()].filter(Boolean).join(' · ');

        // Hidden achievements only inspect a completed, successful roll result.
        recordSuccessfulRoll(dice, new Date(now));
        recordChallengeRoll(dice, new Date(now), { angelUsed, weatherTypes: weather.types || [weather.type] });
        // Persist the completed result and inventory changes before announcements or reveal delays.
        save();

        if (autoCollected) toast('已自動保留藥水材料：' + dice.name);
        else if (sold) toast('已出售 ' + dice.name);
        else if (autoWeatherDeposit) toast('抽到符合門檻的天氣骰子，正在自動添加…');
        else if (isNew) toast('新發現：' + dice.name + '！');
        else if (dice.den >= 2048) toast('稀有發現：' + dice.name);
        if (tenthRoll) toast('第 10 抽觸發雙倍運氣！本抽運氣 ×2');
        if (petSkillReward > 0) toast('寵物技能觸發：額外獲得 +' + format(petSkillReward) + '$');
        if (giftCoinWon) toast('🎁 擲骰獎勵：獲得 1 枚禮物幣！');
        Promise.resolve().then(() => broadcastRareRoll(dice, weather.type)).catch(error => {
          console.warn('稀有擲骰公告送出失敗', error);
        });
        checkAchievements();
        checkDailyReward();
        if (autoWeatherDeposit) {
          save();
          try {
            await withTimeout(
              autoDepositRolledWeatherDice(dice),
              30000,
              '天氣骰子自動投入'
            );
          } catch (error) {
            console.warn('天氣骰子自動投入未能及時完成', error);
          }
        }
        if (halloweenVariant) await playSmallReveal(dice, 'HALLOWEEN VARIANT');
        else if (dice.den === 4096) await playRarityReveal(dice);
        else if (dice.den >= 10000) await playRarityReveal(dice);
        if (currentRollSequence !== rollSequence) return;

        timerManager.setTimeout(() => {
          if (!releaseRoll(currentRollSequence)) return;
          save();
          render();
          if (autoTimer && totalDice() < (Number(getState().bagCapacity) || 35)) {
            requestAnimationFrame(() => {
              if (autoTimer && !rolling) doRoll();
            });
          }
        }, 250, 'dice-roll-settle');
      } catch (error) {
        console.error('擲骰流程發生錯誤', error);
        releaseRoll(currentRollSequence);
        toast('擲骰失敗，請重新嘗試；詳細錯誤已記錄。');
      }
    }, Math.max(50, 650 / (1 + speed() / 100)), 'dice-roll-processing');
  }

  function stopAuto() {
    if (autoTimer) timerManager.clearInterval(autoTimer);
    autoTimer = null;
    stopAutoWatchdog();
    documentRef.getElementById('autoBtn').classList.remove('roll-progress');
    documentRef.getElementById('autoBtn').disabled = false;
    documentRef.getElementById('stopBtn').disabled = true;
  }

  function restartAutoInterval() {
    if (!autoTimer) return;
    timerManager.clearInterval(autoTimer);
    autoTimer = timerManager.setInterval(() => {
      if (totalDice() >= (Number(getState().bagCapacity) || 35)) {
        stopAuto();
        go('inventory');
        toast('背包已滿，自動擲骰停止');
        return;
      }
      if (!rolling) doRoll();
    }, Math.max(50, 950 / (1 + speed() / 100)), 'auto-roll');
    startAutoWatchdog();
  }

  let autoRollUISetup = false;
  function setupAutoRollUI() {
    if (autoRollUISetup) return false;
    autoRollUISetup = true;
    documentRef.getElementById('autoBtn').onclick = () => {
      if (autoTimer || totalDice() >= (Number(getState().bagCapacity) || 35)) {
        if (totalDice() >= (Number(getState().bagCapacity) || 35)) go('inventory');
        return;
      }
      documentRef.getElementById('autoBtn').disabled = true;
      documentRef.getElementById('stopBtn').disabled = false;
      autoTimer = timerManager.setInterval(() => {
        if (totalDice() >= (Number(getState().bagCapacity) || 35)) {
          stopAuto();
          go('inventory');
          toast('背包已滿，自動擲骰停止');
          return;
        }
        if (!rolling) doRoll();
      }, Math.max(50, 950 / (1 + speed() / 100)), 'auto-roll');
      startAutoWatchdog();
      toast('自動擲骰已開始');
    };
    documentRef.getElementById('stopBtn').onclick = stopAuto;

    // 切換瀏覽器分頁不停止自動擲骰；回到可見狀態後立即恢復擲骰。
    documentRef.addEventListener('visibilitychange', () => {
      if (documentRef.hidden) {
        const overlay = documentRef.getElementById('rarityOverlay');
        overlay?.classList.remove('show', 'blackout', 'common', 'tier-rare', 'tier-mythic', 'tier-cosmic');
      } else if (autoTimer && totalDice() < (Number(getState().bagCapacity) || 35)) {
        if (rolling && rollingStartedAt && Date.now() - rollingStartedAt >= 15000) {
          console.warn('頁面恢復後偵測到擲骰卡住，正在恢復自動擲骰');
          rollSequence++;
          releaseRoll(rollSequence);
        }
        if (!rolling) doRoll();
      }
    });
    const resumeAutoRoll = () => {
      if (!autoTimer || totalDice() >= (Number(getState().bagCapacity) || 35)) return;
      if (rolling && rollingStartedAt && Date.now() - rollingStartedAt >= 15000) {
        console.warn('頁面重新取得焦點後偵測到擲骰卡住，正在恢復自動擲骰');
        rollSequence++;
        releaseRoll(rollSequence);
      }
      if (!rolling) doRoll();
    };
    documentRef.addEventListener('pageshow', resumeAutoRoll);
    documentRef.addEventListener('focus', resumeAutoRoll);
    return true;
  }

  return {
    doRoll,
    stopAuto,
    restartAutoInterval,
    isRolling: () => rolling,
    isAutoRolling: () => !!autoTimer,
    setupAutoRollUI
  };
}
);
  }

  async function roll() {
    const state = getState();
    const user = getCurrentUser();
    if (rolling) return;
    if (user && isLockHeld()) scheduleUnlock(user);
    if (user && !isHeartbeatActive()) {
      toast('帳號裝置鎖定尚未確認，請重新登入');
      return;
    }
    if (totalDice() >= (Number(state.bagCapacity) || 35)) {
      go('inventory');
      toast('背包已滿，請先出售骰子或擴充容量');
      return;
    }

    rolling = true;
    rollingStartedAt = Date.now();
    const currentRollSequence = ++rollSequence;
    // Offline mode keeps the local roll path. Cloud counters advance only inside roll_dice.
    const cloudRoll = !!(user && supabaseClient);
    if (!cloudRoll) {
      state.rolls = Math.max(0, Number(state.rolls) || 0) + 1;
      recordWeeklyRoll();
      save();
    }
    const face = documentRef.getElementById('diceFace');
    face.classList.remove('silent-dice', 'sealed-archive');
    face.classList.add('rolling');
    const rollButton = documentRef.getElementById('rollBtn');
    const autoButton = documentRef.getElementById('autoBtn');
    const rollDuration = Math.max(50, 950 / (1 + speed() / 100));
    rollButton.style.setProperty('--roll-duration', rollDuration + 'ms');
    autoButton.style.setProperty('--roll-duration', rollDuration + 'ms');
    rollButton.classList.remove('roll-progress');
    autoButton.classList.remove('roll-progress');
    void rollButton.offsetWidth;
    rollButton.classList.add('roll-progress');
    rollButton.disabled = true;

    timerManager.setTimeout(async () => {
      if (currentRollSequence !== rollSequence) return;
      try {
        if (cloudRoll) { await processCloudRoll(currentRollSequence); return; }
        const currentState = getState();
        const angelUsed = (Number(currentState.potions?.angelCharges) || 0) > 0;
        const tenthRoll = (Number(currentState.rolls) || 0) % 10 === 0;

        // 先以本抽開始前的寵物幸運 charge 計算權重，再於本抽套用技能並扣除 charge。
        const dice = weightedRoll();
        const petSkillReward = Math.floor((Number(applyPetRollSkills(dice)) || 0) * coinEarningMultiplier());

        const weather = getWeather();
        if (weather.type === 'dumpling' && Number(dice.den) === 32000 && !currentState.dumplingWeatherRewardClaimed) {
          currentState.dumplingWeatherRewardClaimed = true;
          save();
          toast('🥟 水餃天氣限定獎勵！你抽中了 1/32,000 一般骰子，每位玩家限領一次！');
          const note = documentRef.createElement('div');
          note.textContent = '🥟 恭喜！你在水餃天氣中抽中 1/32,000 一般骰子，限定獎勵已領取！';
          note.style.cssText = 'position:fixed;z-index:100000;top:18%;left:50%;transform:translateX(-50%);width:min(92vw,560px);padding:16px;border:1px solid #f5c66b;border-radius:14px;background:linear-gradient(135deg,#3a2110,#15101a);color:#fff;text-align:center;font-weight:900;box-shadow:0 0 28px #f5b84a66';
          documentRef.body.appendChild(note);
          timerManager.setTimeout(() => note.remove(), 6500, 'dice-special-note');
        }

        const halloweenVariant = ['d33', 'd34', 'd35', 'd36'].includes(dice.id);
        const now = new Date().toISOString();
        const isNew = !currentState.first[dice.id] && !currentState.bag[dice.id];
        if (angelUsed) consumeHeavenPotionCharge(currentState.potions);
        if (petSkillReward > 0) {
          currentState.coins = (Number(currentState.coins) || 0) + petSkillReward;
          currentState.quest.coinsEarned = (Number(currentState.quest.coinsEarned) || 0) + petSkillReward;
        }

        currentState.quest.rolls++;
        currentState.rollCounts = currentState.rollCounts || {};
        currentState.rollCounts[dice.id] = (Number(currentState.rollCounts[dice.id]) || 0) + 1;
        let giftCoinWon = false;
        if (Math.random() < 0.02) {
          currentState.giftCoins = Math.max(0, Number(currentState.giftCoins) || 0) + 1;
          giftCoinWon = true;
          const balance = documentRef.getElementById('giftCoinBalance');
          if (balance) balance.textContent = String(currentState.giftCoins);
          const buyButton = documentRef.getElementById('buyEventEggBtn');
          if (buyButton) buyButton.disabled = !getCurrentUser() || currentState.giftCoins < 10;
          const reward = documentRef.createElement('div');
          reward.className = 'gift-coin-reward';
          reward.setAttribute('role', 'status');
          reward.innerHTML = '<span class="gift-coin-reward-icon">🎁</span><strong>+1 禮物幣</strong><small>幸運獎勵 · 2%</small>';
          documentRef.body.appendChild(reward);
          timerManager.setTimeout(() => reward.remove(), 2300, 'gift-coin-reward');
        }
        if (!currentState.first[dice.id]) currentState.first[dice.id] = now;

        let sold = false;
        const autoWeatherDeposit = !!(dice.weather && currentState.autoDepositWeatherEnabled
          && (currentState.autoDepositDice || []).includes(dice.id) && getCurrentUser() && supabaseClient);
        const autoCollected = !!(!dice.weather && currentState.potions?.autoAdd
          && (currentState.potions.autoAddPotions || []).some(potionId => {
            const potion = POTIONS.find(item => item.id === potionId);
            return potion && potion.recipe.some(([materialId]) => materialId === dice.id);
          }) && potionMaterialTotal() < 4);

        if (autoCollected) {
          currentState.potions.materials = currentState.potions.materials || {};
          currentState.potions.materials[dice.id] = (Number(currentState.potions.materials[dice.id]) || 0) + 1;
        }
        if (autoCollected) {
          sold = false;
        } else if (!autoWeatherDeposit && isAutoSellDiceEligible(dice, currentState.autoDeleteDice)) {
          const saleTotal = Math.max(1, Number(coinEarningMultiplier()) || 1) + (Number(currentState.moneyPotionRemainder) || 0);
          const saleIncome = Math.floor(saleTotal);
          currentState.moneyPotionRemainder = saleTotal - saleIncome;
          currentState.coins = (Number(currentState.coins) || 0) + saleIncome;
          currentState.quest.coinsEarned = (Number(currentState.quest.coinsEarned) || 0) + saleIncome;
          currentState.autoSold = (Number(currentState.autoSold) || 0) + 1;
          sold = true;
        } else {
          addDiceToBag(currentState, dice.id, 1);
        }

        currentState.rollHistory = Array.isArray(currentState.rollHistory) ? currentState.rollHistory : [];
        currentState.rollHistory.unshift({
          diceId: dice.id,
          name: dice.name,
          icon: dice.icon,
          den: Number(dice.den) || 0,
          color: dice.color || '',
          time: now,
          disposition: autoCollected ? 'material' : sold ? 'sold' : autoWeatherDeposit ? 'weather' : 'bag'
        });
        currentState.rollHistory = currentState.rollHistory.slice(0, 10);

        if (!currentState.best || dice.den > currentState.best.den) {
          currentState.best = { id: dice.id, den: dice.den, time: now };
        }
        if (dice.den >= 2048) currentState.quest.rare++;

        face.classList.remove('rolling');
        face.style.color = dice.color;
        face.style.borderColor = dice.color;
        face.style.boxShadow = dice.id === 'd78' ? 'none' : dice.id === 'd79' ? `0 0 24px ${dice.color}88,inset 0 0 16px ${dice.color}35` : `0 0 35px ${dice.color}55,inset 0 0 24px ${dice.color}20`;
        face.classList.toggle('silent-dice', dice.id === 'd78');
        face.classList.toggle('sealed-archive', dice.id === 'd79');
        face.textContent = dice.icon;
        face.classList.toggle('halloween-compact', ['d33', 'd34', 'd35', 'd36'].includes(dice.id));
        documentRef.getElementById('resultName').textContent = dice.name;
        documentRef.getElementById('resultRarity').textContent = chanceText(dice);
        const resultDetail = (sold || autoCollected) ? '' : (isNew ? '✦ 首次發現！' : '獲得 ×' + (Number(currentState.bag[dice.id]) || 0));
        documentRef.getElementById('resultSub').textContent = [resultDetail, new Date(now).toLocaleTimeString()].filter(Boolean).join(' · ');

        // Hidden achievements only inspect a completed, successful roll result.
        recordSuccessfulRoll(dice, new Date(now));
        recordChallengeRoll(dice, new Date(now), { angelUsed, weatherTypes: weather.types || [weather.type] });
        // Persist the completed result and inventory changes before announcements or reveal delays.
        save();

        if (autoCollected) toast('已自動保留藥水材料：' + dice.name);
        else if (sold) toast('已出售 ' + dice.name);
        else if (autoWeatherDeposit) toast('抽到符合門檻的天氣骰子，正在自動添加…');
        else if (isNew) toast('新發現：' + dice.name + '！');
        else if (dice.den >= 2048) toast('稀有發現：' + dice.name);
        if (tenthRoll) toast('第 10 抽觸發雙倍運氣！本抽運氣 ×2');
        if (petSkillReward > 0) toast('寵物技能觸發：額外獲得 +' + format(petSkillReward) + '$');
        if (giftCoinWon) toast('🎁 擲骰獎勵：獲得 1 枚禮物幣！');
        Promise.resolve().then(() => broadcastRareRoll(dice, weather.type)).catch(error => {
          console.warn('稀有擲骰公告送出失敗', error);
        });
        checkAchievements();
        checkDailyReward();
        if (autoWeatherDeposit) {
          save();
          try {
            await withTimeout(
              autoDepositRolledWeatherDice(dice),
              30000,
              '天氣骰子自動投入'
            );
          } catch (error) {
            console.warn('天氣骰子自動投入未能及時完成', error);
          }
        }
        if (halloweenVariant) await playSmallReveal(dice, 'HALLOWEEN VARIANT');
        else if (dice.den === 4096) await playRarityReveal(dice);
        else if (dice.den >= 10000) await playRarityReveal(dice);
        if (currentRollSequence !== rollSequence) return;

        timerManager.setTimeout(() => {
          if (!releaseRoll(currentRollSequence)) return;
          save();
          render();
          if (autoTimer && totalDice() < (Number(getState().bagCapacity) || 35)) {
            requestAnimationFrame(() => {
              if (autoTimer && !rolling) doRoll();
            });
          }
        }, 250, 'dice-roll-settle');
      } catch (error) {
        console.error('擲骰流程發生錯誤', error);
        releaseRoll(currentRollSequence);
        toast('擲骰失敗，請重新嘗試；詳細錯誤已記錄。');
      }
    }, Math.max(50, 650 / (1 + speed() / 100)), 'dice-roll-processing');
  }

  function stopAuto() {
    if (autoTimer) timerManager.clearInterval(autoTimer);
    autoTimer = null;
    stopAutoWatchdog();
    documentRef.getElementById('autoBtn').classList.remove('roll-progress');
    documentRef.getElementById('autoBtn').disabled = false;
    documentRef.getElementById('stopBtn').disabled = true;
  }

  function restartAutoInterval() {
    if (!autoTimer) return;
    timerManager.clearInterval(autoTimer);
    autoTimer = timerManager.setInterval(() => {
      if (totalDice() >= (Number(getState().bagCapacity) || 35)) {
        stopAuto();
        go('inventory');
        toast('背包已滿，自動擲骰停止');
        return;
      }
      if (!rolling) doRoll();
    }, Math.max(50, 950 / (1 + speed() / 100)), 'auto-roll');
    startAutoWatchdog();
  }

  let autoRollUISetup = false;
  function setupAutoRollUI() {
    if (autoRollUISetup) return false;
    autoRollUISetup = true;
    documentRef.getElementById('autoBtn').onclick = () => {
      if (autoTimer || totalDice() >= (Number(getState().bagCapacity) || 35)) {
        if (totalDice() >= (Number(getState().bagCapacity) || 35)) go('inventory');
        return;
      }
      documentRef.getElementById('autoBtn').disabled = true;
      documentRef.getElementById('stopBtn').disabled = false;
      autoTimer = timerManager.setInterval(() => {
        if (totalDice() >= (Number(getState().bagCapacity) || 35)) {
          stopAuto();
          go('inventory');
          toast('背包已滿，自動擲骰停止');
          return;
        }
        if (!rolling) doRoll();
      }, Math.max(50, 950 / (1 + speed() / 100)), 'auto-roll');
      startAutoWatchdog();
      toast('自動擲骰已開始');
    };
    documentRef.getElementById('stopBtn').onclick = stopAuto;

    // 切換瀏覽器分頁不停止自動擲骰；回到可見狀態後立即恢復擲骰。
    documentRef.addEventListener('visibilitychange', () => {
      if (documentRef.hidden) {
        const overlay = documentRef.getElementById('rarityOverlay');
        overlay?.classList.remove('show', 'blackout', 'common', 'tier-rare', 'tier-mythic', 'tier-cosmic');
      } else if (autoTimer && totalDice() < (Number(getState().bagCapacity) || 35)) {
        if (rolling && rollingStartedAt && Date.now() - rollingStartedAt >= 15000) {
          console.warn('頁面恢復後偵測到擲骰卡住，正在恢復自動擲骰');
          rollSequence++;
          releaseRoll(rollSequence);
        }
        if (!rolling) doRoll();
      }
    });
    const resumeAutoRoll = () => {
      if (!autoTimer || totalDice() >= (Number(getState().bagCapacity) || 35)) return;
      if (rolling && rollingStartedAt && Date.now() - rollingStartedAt >= 15000) {
        console.warn('頁面重新取得焦點後偵測到擲骰卡住，正在恢復自動擲骰');
        rollSequence++;
        releaseRoll(rollSequence);
      }
      if (!rolling) doRoll();
    };
    documentRef.addEventListener('pageshow', resumeAutoRoll);
    documentRef.addEventListener('focus', resumeAutoRoll);
    return true;
  }

  return {
    doRoll,
    stopAuto,
    restartAutoInterval,
    isRolling: () => rolling,
    isAutoRolling: () => !!autoTimer,
    setupAutoRollUI
  };
}
);
    if (giftCoinWon) {
      const balance = documentRef.getElementById('giftCoinBalance'); if (balance) balance.textContent = String(currentState.giftCoins || 0);
      const buyButton = documentRef.getElementById('buyEventEggBtn'); if (buyButton) buyButton.disabled = !getCurrentUser() || currentState.giftCoins < 10;
      const reward = documentRef.createElement('div'); reward.className = 'gift-coin-reward'; reward.setAttribute('role','status');
      reward.innerHTML = '<span class="gift-coin-reward-icon">🎁</span><strong>+1 禮物幣</strong><small>幸運獎勵 · 2%</small>';
      documentRef.body.appendChild(reward); timerManager.setTimeout(() => reward.remove(),2300,'gift-coin-reward'); toast('🎁 擲骰獎勵：獲得 1 枚禮物幣！');
    }
    if (data.dumpling_weather_reward) {
      toast('🥟 水餃天氣限定獎勵已由伺服器確認領取！');
      const note = documentRef.createElement('div'); note.textContent = '🥟 恭喜！你在水餃天氣中抽中限定骰子，獎勵已領取！';
      note.style.cssText = 'position:fixed;z-index:100000;top:18%;left:50%;transform:translateX(-50%);width:min(92vw,560px);padding:16px;border:1px solid #f5c66b;border-radius:14px;background:linear-gradient(135deg,#3a2110,#15101a);color:#fff;text-align:center;font-weight:900;box-shadow:0 0 28px #f5b84a66';
      documentRef.body.appendChild(note); timerManager.setTimeout(() => note.remove(),6500,'dice-special-note');
    }
    Promise.resolve().then(() => broadcastRareRoll(dice,weather.type)).catch(error => console.warn('稀有擲骰公告送出失敗',error));
    checkAchievements(); checkDailyReward();
    if (autoWeatherDeposit) { try { await withTimeout(autoDepositRolledWeatherDice(dice),30000,'天氣骰子自動投入'); } catch (error) { console.warn('天氣骰子自動投入未能及時完成',error); } }
    if (halloweenVariant) await playSmallReveal(dice,'HALLOWEEN VARIANT'); else if (dice.den === 4096 || dice.den >= 10000) await playRarityReveal(dice);
    if (currentRollSequence !== rollSequence) return;
    timerManager.setTimeout(() => {
      if (!releaseRoll(currentRollSequence)) return; save(); render();
      if (autoTimer && totalDice() < (Number(getState().bagCapacity) || 35)) requestAnimationFrame(() => { if (autoTimer && !rolling) doRoll(); });
    },250,'dice-roll-settle');
  }
  function doRoll() {
    const state = getState();
    const user = getCurrentUser();
    if (rolling) return;
    if (user && isLockHeld()) scheduleUnlock(user);
    if (user && !isHeartbeatActive()) {
      toast('帳號裝置鎖定尚未確認，請重新登入');
      return;
    }
    if (totalDice() >= (Number(state.bagCapacity) || 35)) {
      go('inventory');
      toast('背包已滿，請先出售骰子或擴充容量');
      return;
    }

    rolling = true;
    rollingStartedAt = Date.now();
    const currentRollSequence = ++rollSequence;
    // 先立即消耗本次擲骰序號並寫入本機，避免動畫期間重新整理重複取得第 10 抽雙倍。
    state.rolls = Math.max(0, Number(state.rolls) || 0) + 1;
    recordWeeklyRoll();
    // Persist the roll counter to both local save scopes immediately.
    save();
    const face = documentRef.getElementById('diceFace');
    face.classList.remove('silent-dice', 'sealed-archive');
    face.classList.add('rolling');
    const rollButton = documentRef.getElementById('rollBtn');
    const autoButton = documentRef.getElementById('autoBtn');
    const rollDuration = Math.max(50, 950 / (1 + speed() / 100));
    rollButton.style.setProperty('--roll-duration', rollDuration + 'ms');
    autoButton.style.setProperty('--roll-duration', rollDuration + 'ms');
    rollButton.classList.remove('roll-progress');
    autoButton.classList.remove('roll-progress');
    void rollButton.offsetWidth;
    rollButton.classList.add('roll-progress');
    rollButton.disabled = true;

    timerManager.setTimeout(async () => {
      if (currentRollSequence !== rollSequence) return;
      try {
        const currentState = getState();
        const angelUsed = (Number(currentState.potions?.angelCharges) || 0) > 0;
        const tenthRoll = (Number(currentState.rolls) || 0) % 10 === 0;

        // 先以本抽開始前的寵物幸運 charge 計算權重，再於本抽套用技能並扣除 charge。
        const dice = weightedRoll();
        const petSkillReward = Math.floor((Number(applyPetRollSkills(dice)) || 0) * coinEarningMultiplier());

        const weather = getWeather();
        if (weather.type === 'dumpling' && Number(dice.den) === 32000 && !currentState.dumplingWeatherRewardClaimed) {
          currentState.dumplingWeatherRewardClaimed = true;
          save();
          toast('🥟 水餃天氣限定獎勵！你抽中了 1/32,000 一般骰子，每位玩家限領一次！');
          const note = documentRef.createElement('div');
          note.textContent = '🥟 恭喜！你在水餃天氣中抽中 1/32,000 一般骰子，限定獎勵已領取！';
          note.style.cssText = 'position:fixed;z-index:100000;top:18%;left:50%;transform:translateX(-50%);width:min(92vw,560px);padding:16px;border:1px solid #f5c66b;border-radius:14px;background:linear-gradient(135deg,#3a2110,#15101a);color:#fff;text-align:center;font-weight:900;box-shadow:0 0 28px #f5b84a66';
          documentRef.body.appendChild(note);
          timerManager.setTimeout(() => note.remove(), 6500, 'dice-special-note');
        }

        const halloweenVariant = ['d33', 'd34', 'd35', 'd36'].includes(dice.id);
        const now = new Date().toISOString();
        const isNew = !currentState.first[dice.id] && !currentState.bag[dice.id];
        if (angelUsed) consumeHeavenPotionCharge(currentState.potions);
        if (petSkillReward > 0) {
          currentState.coins = (Number(currentState.coins) || 0) + petSkillReward;
          currentState.quest.coinsEarned = (Number(currentState.quest.coinsEarned) || 0) + petSkillReward;
        }

        currentState.quest.rolls++;
        currentState.rollCounts = currentState.rollCounts || {};
        currentState.rollCounts[dice.id] = (Number(currentState.rollCounts[dice.id]) || 0) + 1;
        let giftCoinWon = false;
        if (Math.random() < 0.02) {
          currentState.giftCoins = Math.max(0, Number(currentState.giftCoins) || 0) + 1;
          giftCoinWon = true;
          const balance = documentRef.getElementById('giftCoinBalance');
          if (balance) balance.textContent = String(currentState.giftCoins);
          const buyButton = documentRef.getElementById('buyEventEggBtn');
          if (buyButton) buyButton.disabled = !getCurrentUser() || currentState.giftCoins < 10;
          const reward = documentRef.createElement('div');
          reward.className = 'gift-coin-reward';
          reward.setAttribute('role', 'status');
          reward.innerHTML = '<span class="gift-coin-reward-icon">🎁</span><strong>+1 禮物幣</strong><small>幸運獎勵 · 2%</small>';
          documentRef.body.appendChild(reward);
          timerManager.setTimeout(() => reward.remove(), 2300, 'gift-coin-reward');
        }
        if (!currentState.first[dice.id]) currentState.first[dice.id] = now;

        let sold = false;
        const autoWeatherDeposit = !!(dice.weather && currentState.autoDepositWeatherEnabled
          && (currentState.autoDepositDice || []).includes(dice.id) && getCurrentUser() && supabaseClient);
        const autoCollected = !!(!dice.weather && currentState.potions?.autoAdd
          && (currentState.potions.autoAddPotions || []).some(potionId => {
            const potion = POTIONS.find(item => item.id === potionId);
            return potion && potion.recipe.some(([materialId]) => materialId === dice.id);
          }) && potionMaterialTotal() < 4);

        if (autoCollected) {
          currentState.potions.materials = currentState.potions.materials || {};
          currentState.potions.materials[dice.id] = (Number(currentState.potions.materials[dice.id]) || 0) + 1;
        }
        if (autoCollected) {
          sold = false;
        } else if (!autoWeatherDeposit && isAutoSellDiceEligible(dice, currentState.autoDeleteDice)) {
          const saleTotal = Math.max(1, Number(coinEarningMultiplier()) || 1) + (Number(currentState.moneyPotionRemainder) || 0);
          const saleIncome = Math.floor(saleTotal);
          currentState.moneyPotionRemainder = saleTotal - saleIncome;
          currentState.coins = (Number(currentState.coins) || 0) + saleIncome;
          currentState.quest.coinsEarned = (Number(currentState.quest.coinsEarned) || 0) + saleIncome;
          currentState.autoSold = (Number(currentState.autoSold) || 0) + 1;
          sold = true;
        } else {
          addDiceToBag(currentState, dice.id, 1);
        }

        currentState.rollHistory = Array.isArray(currentState.rollHistory) ? currentState.rollHistory : [];
        currentState.rollHistory.unshift({
          diceId: dice.id,
          name: dice.name,
          icon: dice.icon,
          den: Number(dice.den) || 0,
          color: dice.color || '',
          time: now,
          disposition: autoCollected ? 'material' : sold ? 'sold' : autoWeatherDeposit ? 'weather' : 'bag'
        });
        currentState.rollHistory = currentState.rollHistory.slice(0, 10);

        if (!currentState.best || dice.den > currentState.best.den) {
          currentState.best = { id: dice.id, den: dice.den, time: now };
        }
        if (dice.den >= 2048) currentState.quest.rare++;

        face.classList.remove('rolling');
        face.style.color = dice.color;
        face.style.borderColor = dice.color;
        face.style.boxShadow = dice.id === 'd78' ? 'none' : dice.id === 'd79' ? `0 0 24px ${dice.color}88,inset 0 0 16px ${dice.color}35` : `0 0 35px ${dice.color}55,inset 0 0 24px ${dice.color}20`;
        face.classList.toggle('silent-dice', dice.id === 'd78');
        face.classList.toggle('sealed-archive', dice.id === 'd79');
        face.textContent = dice.icon;
        face.classList.toggle('halloween-compact', ['d33', 'd34', 'd35', 'd36'].includes(dice.id));
        documentRef.getElementById('resultName').textContent = dice.name;
        documentRef.getElementById('resultRarity').textContent = chanceText(dice);
        const resultDetail = (sold || autoCollected) ? '' : (isNew ? '✦ 首次發現！' : '獲得 ×' + (Number(currentState.bag[dice.id]) || 0));
        documentRef.getElementById('resultSub').textContent = [resultDetail, new Date(now).toLocaleTimeString()].filter(Boolean).join(' · ');

        // Hidden achievements only inspect a completed, successful roll result.
        recordSuccessfulRoll(dice, new Date(now));
        recordChallengeRoll(dice, new Date(now), { angelUsed, weatherTypes: weather.types || [weather.type] });
        // Persist the completed result and inventory changes before announcements or reveal delays.
        save();

        if (autoCollected) toast('已自動保留藥水材料：' + dice.name);
        else if (sold) toast('已出售 ' + dice.name);
        else if (autoWeatherDeposit) toast('抽到符合門檻的天氣骰子，正在自動添加…');
        else if (isNew) toast('新發現：' + dice.name + '！');
        else if (dice.den >= 2048) toast('稀有發現：' + dice.name);
        if (tenthRoll) toast('第 10 抽觸發雙倍運氣！本抽運氣 ×2');
        if (petSkillReward > 0) toast('寵物技能觸發：額外獲得 +' + format(petSkillReward) + '$');
        if (giftCoinWon) toast('🎁 擲骰獎勵：獲得 1 枚禮物幣！');
        Promise.resolve().then(() => broadcastRareRoll(dice, weather.type)).catch(error => {
          console.warn('稀有擲骰公告送出失敗', error);
        });
        checkAchievements();
        checkDailyReward();
        if (autoWeatherDeposit) {
          save();
          try {
            await withTimeout(
              autoDepositRolledWeatherDice(dice),
              30000,
              '天氣骰子自動投入'
            );
          } catch (error) {
            console.warn('天氣骰子自動投入未能及時完成', error);
          }
        }
        if (halloweenVariant) await playSmallReveal(dice, 'HALLOWEEN VARIANT');
        else if (dice.den === 4096) await playRarityReveal(dice);
        else if (dice.den >= 10000) await playRarityReveal(dice);
        if (currentRollSequence !== rollSequence) return;

        timerManager.setTimeout(() => {
          if (!releaseRoll(currentRollSequence)) return;
          save();
          render();
          if (autoTimer && totalDice() < (Number(getState().bagCapacity) || 35)) {
            requestAnimationFrame(() => {
              if (autoTimer && !rolling) doRoll();
            });
          }
        }, 250, 'dice-roll-settle');
      } catch (error) {
        console.error('擲骰流程發生錯誤', error);
        releaseRoll(currentRollSequence);
        toast('擲骰失敗，請重新嘗試；詳細錯誤已記錄。');
      }
    }, Math.max(50, 650 / (1 + speed() / 100)), 'dice-roll-processing');
  }

  function stopAuto() {
    if (autoTimer) timerManager.clearInterval(autoTimer);
    autoTimer = null;
    stopAutoWatchdog();
    documentRef.getElementById('autoBtn').classList.remove('roll-progress');
    documentRef.getElementById('autoBtn').disabled = false;
    documentRef.getElementById('stopBtn').disabled = true;
  }

  function restartAutoInterval() {
    if (!autoTimer) return;
    timerManager.clearInterval(autoTimer);
    autoTimer = timerManager.setInterval(() => {
      if (totalDice() >= (Number(getState().bagCapacity) || 35)) {
        stopAuto();
        go('inventory');
        toast('背包已滿，自動擲骰停止');
        return;
      }
      if (!rolling) doRoll();
    }, Math.max(50, 950 / (1 + speed() / 100)), 'auto-roll');
    startAutoWatchdog();
  }

  let autoRollUISetup = false;
  function setupAutoRollUI() {
    if (autoRollUISetup) return false;
    autoRollUISetup = true;
    documentRef.getElementById('autoBtn').onclick = () => {
      if (autoTimer || totalDice() >= (Number(getState().bagCapacity) || 35)) {
        if (totalDice() >= (Number(getState().bagCapacity) || 35)) go('inventory');
        return;
      }
      documentRef.getElementById('autoBtn').disabled = true;
      documentRef.getElementById('stopBtn').disabled = false;
      autoTimer = timerManager.setInterval(() => {
        if (totalDice() >= (Number(getState().bagCapacity) || 35)) {
          stopAuto();
          go('inventory');
          toast('背包已滿，自動擲骰停止');
          return;
        }
        if (!rolling) doRoll();
      }, Math.max(50, 950 / (1 + speed() / 100)), 'auto-roll');
      startAutoWatchdog();
      toast('自動擲骰已開始');
    };
    documentRef.getElementById('stopBtn').onclick = stopAuto;

    // 切換瀏覽器分頁不停止自動擲骰；回到可見狀態後立即恢復擲骰。
    documentRef.addEventListener('visibilitychange', () => {
      if (documentRef.hidden) {
        const overlay = documentRef.getElementById('rarityOverlay');
        overlay?.classList.remove('show', 'blackout', 'common', 'tier-rare', 'tier-mythic', 'tier-cosmic');
      } else if (autoTimer && totalDice() < (Number(getState().bagCapacity) || 35)) {
        if (rolling && rollingStartedAt && Date.now() - rollingStartedAt >= 15000) {
          console.warn('頁面恢復後偵測到擲骰卡住，正在恢復自動擲骰');
          rollSequence++;
          releaseRoll(rollSequence);
        }
        if (!rolling) doRoll();
      }
    });
    const resumeAutoRoll = () => {
      if (!autoTimer || totalDice() >= (Number(getState().bagCapacity) || 35)) return;
      if (rolling && rollingStartedAt && Date.now() - rollingStartedAt >= 15000) {
        console.warn('頁面重新取得焦點後偵測到擲骰卡住，正在恢復自動擲骰');
        rollSequence++;
        releaseRoll(rollSequence);
      }
      if (!rolling) doRoll();
    };
    documentRef.addEventListener('pageshow', resumeAutoRoll);
    documentRef.addEventListener('focus', resumeAutoRoll);
    return true;
  }

  return {
    doRoll,
    stopAuto,
    restartAutoInterval,
    isRolling: () => rolling,
    isAutoRolling: () => !!autoTimer,
    setupAutoRollUI
  };
}
