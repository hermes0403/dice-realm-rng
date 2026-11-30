/** Main game-page render orchestration. Feature rendering remains in its UI modules. */
export function createMainRenderUI(dependencies) {
  const {
    getState, documentRef, updateWeatherUI, checkAchievements, save, format,
    totalUnique, luck, formatWalletScientific, totalDice, renderAutoDepositOptions,
    isRolling, isAutoRolling, bagUpgradeCost, renderAutoSellOptions,
    renderInventory, renderCodex, renderGloves, renderPotions, renderQuests, renderProfile, D
  } = dependencies;

  function render() {
    const S = getState();
    const petNav = documentRef.querySelector('[data-page="pets"]');
    const petPage = documentRef.getElementById('page-pets');
    if (petNav) petNav.hidden = false;
    if (petPage) petPage.hidden = false;
    updateWeatherUI();
    if (checkAchievements()) save();

    const tenthCount = (Number(S.rolls) || 0) % 10;
    const rollsLeft = 10 - tenthCount;
    const tenthProgress = documentRef.getElementById('tenthProgress');
    if (tenthProgress) {
      tenthProgress.classList.toggle('ready', rollsLeft === 1);
      documentRef.getElementById('tenthProgressLabel').textContent = rollsLeft === 1 ? '下一抽雙倍運氣！' : `再擲 ${rollsLeft} 次`;
      documentRef.getElementById('tenthProgressBar').style.width = (tenthCount * 10) + '%';
    }

    documentRef.getElementById('playerName').textContent = S.name;
    documentRef.getElementById('avatar').textContent = (S.name || '旅').slice(0, 1);
    documentRef.getElementById('totalRolls').textContent = format(S.rolls);
    documentRef.getElementById('uniqueCount').textContent = totalUnique() + ' / ' + D.length;
    documentRef.getElementById('luckStat').textContent = '+' + luck() + '%';
    documentRef.getElementById('coinBalance').textContent = formatWalletScientific(S.coins);
    documentRef.getElementById('bagTotal').textContent = totalDice() + ' / ' + (Number(S.bagCapacity) || 35);
    documentRef.getElementById('bagCapacity').textContent = totalDice() + ' / ' + (Number(S.bagCapacity) || 35) + ' 顆';

    renderAutoDepositOptions();
    documentRef.getElementById('rollBtn').disabled = isRolling() || totalDice() >= (Number(S.bagCapacity) || 35);
    documentRef.getElementById('autoBtn').disabled = totalDice() >= (Number(S.bagCapacity) || 35) || isAutoRolling();
    const capacity = Number(S.bagCapacity) || 35;
    const upgradeButton = documentRef.getElementById('upgradeBagBtn');
    upgradeButton.disabled = capacity >= 200 || Number(S.coins) < bagUpgradeCost(capacity);
    upgradeButton.textContent = capacity >= 200 ? '已達上限' : '擴充 +1 · ' + format(bagUpgradeCost(capacity)) + '$';
    documentRef.getElementById('bagUpgradeInfo').textContent = capacity >= 200
      ? '容量 ' + capacity + '/200，已達上限'
      : `容量 ${capacity}/200 · 下次擴充 ${format(bagUpgradeCost(capacity))}$`;

    const autoWeatherButton = documentRef.getElementById('autoDepositWeatherBtn');
    if (autoWeatherButton) {
      autoWeatherButton.textContent = '自動添加：' + (S.autoDepositWeatherEnabled ? '開啟' : '關閉');
      autoWeatherButton.setAttribute('aria-pressed', S.autoDepositWeatherEnabled ? 'true' : 'false');
      autoWeatherButton.classList.toggle('primary', !!S.autoDepositWeatherEnabled);
    }

    renderAutoSellOptions();
    const automationSummary = documentRef.getElementById('automationSummary');
    if (automationSummary) {
      const sellCount = Array.isArray(S.autoDeleteDice) ? S.autoDeleteDice.length : 0;
      const autoAdd = !!S.potions?.autoAdd;
      automationSummary.textContent = `自動出售 ${sellCount} 種骰子 · 材料自動添加 ${autoAdd ? '開啟' : '關閉'}`;
    }
    const historyList = documentRef.getElementById('rollHistoryList');
    if (historyList) {
      const history = Array.isArray(S.rollHistory) ? S.rollHistory.slice(0, 10) : [];
      historyList.replaceChildren();
      if (!history.length) {
        const empty = documentRef.createElement('div');
        empty.className = 'roll-history-empty';
        empty.textContent = '完成擲骰後，紀錄會顯示在這裡。';
        historyList.append(empty);
      } else {
        for (const entry of history) {
          const die = D.find(item => item.id === entry.id);
          if (!die) continue;
          const row = documentRef.createElement('div');
          row.className = 'roll-history-row';
          row.style.setProperty('--rarity-color', die.color || '#7b8cff');
          const icon = documentRef.createElement('span');
          icon.className = 'roll-history-icon';
          icon.textContent = die.icon || '🎲';
          const info = documentRef.createElement('span');
          info.className = 'roll-history-info';
          const name = documentRef.createElement('span');
          name.className = 'roll-history-name';
          name.textContent = die.name;
          const meta = documentRef.createElement('span');
          meta.className = 'roll-history-meta';
          meta.textContent = '1/' + format(die.den) + ' · ' + (Number.isFinite(Date.parse(entry.time)) ? new Date(entry.time).toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' }) : '時間未知');
          const action = documentRef.createElement('span');
          action.className = 'roll-history-action';
          action.textContent = entry.action || '保留';
          info.append(name, meta);
          row.append(icon, info, action);
          historyList.append(row);
        }
      }
    }
    renderInventory();
    renderCodex();
    renderGloves();
    renderPotions();
    renderQuests();
    renderProfile();
  }

  return { render };
}
