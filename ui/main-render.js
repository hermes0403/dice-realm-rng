/** Main game-page render orchestration. Feature rendering remains in its UI modules. */
export function createMainRenderUI(dependencies) {
  const {
    getState, documentRef, updateWeatherUI, checkAchievements, save, format,
    totalUnique, luck, formatWalletScientific, totalDice, renderAutoDepositOptions,
    isRolling, isAutoRolling, bagUpgradeCost, renderAutoSellOptions,
    renderInventory, renderCodex, renderGloves, renderPotions, renderQuests, renderProfile, renderPetsPage = () => {}, D
  } = dependencies;


  let inventoryRefreshPending = false;
  let inventoryBlurListenerInstalled = false;

  function isInventoryEditing() {
    const page = documentRef.getElementById('page-inventory');
    const active = documentRef.activeElement;
    if (!page || !active || !page.contains(active)) return false;
    if (active.isContentEditable) return true;
    if (active.tagName !== 'INPUT' && active.tagName !== 'TEXTAREA') return false;
    return !['checkbox', 'radio', 'button', 'submit', 'reset', 'hidden'].includes(String(active.type || 'text').toLowerCase());
  }

  function refreshInventoryAfterRoll() {
    if (!isInventoryEditing()) {
      inventoryRefreshPending = false;
      renderInventory();
      return;
    }

    // Keep the active editor alive while auto-roll updates the underlying bag.
    // The latest inventory is rendered once the player leaves the editable field.
    inventoryRefreshPending = true;
    if (inventoryBlurListenerInstalled) return;
    const page = documentRef.getElementById('page-inventory');
    if (!page) return;
    inventoryBlurListenerInstalled = true;
    page.addEventListener('focusout', () => {
      if (!inventoryRefreshPending) return;
      requestAnimationFrame(() => {
        if (isInventoryEditing()) return;
        inventoryRefreshPending = false;
        renderInventory();
      });
    });
  }

  function renderAfterRoll() {
    const S = getState();
    const tenthCount = (Number(S.rolls) || 0) % 10;
    const rollsLeft = 10 - tenthCount;
    const tenthProgress = documentRef.getElementById('tenthProgress');
    if (tenthProgress) {
      tenthProgress.classList.toggle('ready', rollsLeft === 1);
      documentRef.getElementById('tenthProgressLabel').textContent = rollsLeft === 1 ? '下一抽運氣 +100%！' : `再擲 ${rollsLeft} 次`;
      documentRef.getElementById('tenthProgressBar').style.width = (tenthCount * 10) + '%';
    }

    documentRef.getElementById('playerName').textContent = S.name;
    documentRef.getElementById('avatar').textContent = (S.name || '旅').slice(0, 1);
    documentRef.getElementById('totalRolls').textContent = format(S.rolls);
    documentRef.getElementById('uniqueCount').textContent = totalUnique() + ' / ' + D.length;
    documentRef.getElementById('luckStat').textContent = '+' + luck() + '%';
    documentRef.getElementById('coinBalance').textContent = formatWalletScientific(S.coins);
    const capacity = Number(S.bagCapacity) || 35;
    documentRef.getElementById('bagTotal').textContent = totalDice() + ' / ' + capacity;

    const historyRoot = documentRef.getElementById('recentRollHistory');
    if (historyRoot) {
      const fragment = documentRef.createDocumentFragment();
      const history = Array.isArray(S.rollHistory) ? S.rollHistory.slice(0, 10) : [];
      if (!history.length) {
        const empty = documentRef.createElement('div');
        empty.className = 'empty';
        empty.textContent = '完成擲骰後，最近結果會顯示在這裡。';
        fragment.appendChild(empty);
      } else {
        for (const item of history) {
          const row = documentRef.createElement('div');
          row.className = 'recent-roll-row';
          const identity = documentRef.createElement('div');
          identity.className = 'recent-roll-identity';
          const icon = documentRef.createElement('span');
          icon.className = 'recent-roll-icon';
          icon.textContent = item.icon || '🎲';
          if (item.color) icon.style.color = item.color;
          const details = documentRef.createElement('div');
          details.className = 'recent-roll-details';
          const name = documentRef.createElement('b');
          name.textContent = item.name || '未知骰子';
          const odds = documentRef.createElement('small');
          const denominator = Math.max(0, Number(item.den) || 0);
          odds.textContent = denominator > 0 ? '1/' + format(denominator) : '機率未知';
          details.append(name, odds);
          identity.append(icon, details);
          const meta = documentRef.createElement('div');
          meta.className = 'recent-roll-meta';
          const time = documentRef.createElement('time');
          const parsed = Date.parse(item.time || '');
          time.textContent = Number.isFinite(parsed) ? new Date(parsed).toLocaleTimeString([], {hour:'2-digit',minute:'2-digit',second:'2-digit'}) : '';
          const status = documentRef.createElement('small');
          const labels = {bag:'已收入背包',sold:'自動出售',material:'自動保留材料',weather:'自動投入天氣'};
          status.textContent = labels[item.disposition] || '擲骰完成';
          meta.append(time, status);
          row.append(identity, meta);
          fragment.appendChild(row);
        }
      }
      historyRoot.replaceChildren(fragment);
    }

    const autoSellStatus = documentRef.getElementById('autoSellStatus');
    if (autoSellStatus) {
      const selectedCount = Array.isArray(S.autoDeleteDice) ? S.autoDeleteDice.length : 0;
      autoSellStatus.textContent = selectedCount ? '已選 ' + selectedCount + ' 種' : '尚未設定';
    }
    const autoWeatherButton = documentRef.getElementById('autoDepositWeatherBtn');
    if (autoWeatherButton) {
      autoWeatherButton.textContent = '自動添加：' + (S.autoDepositWeatherEnabled ? '開啟' : '關閉');
      autoWeatherButton.setAttribute('aria-pressed', S.autoDepositWeatherEnabled ? 'true' : 'false');
      autoWeatherButton.classList.toggle('primary', !!S.autoDepositWeatherEnabled);
    }

    const total = totalDice();
    documentRef.getElementById('rollBtn').disabled = isRolling() || total >= capacity;
    documentRef.getElementById('autoBtn').disabled = total >= capacity || isAutoRolling();
    const upgradeButton = documentRef.getElementById('upgradeBagBtn');
    if (upgradeButton) {
      upgradeButton.hidden = capacity >= 200;
      upgradeButton.disabled = capacity >= 200 || Number(S.coins) < bagUpgradeCost(capacity);
      upgradeButton.textContent = '擴充 +1 · ' + format(bagUpgradeCost(capacity));
    }
    const bagUpgradeInfo = documentRef.getElementById('bagUpgradeInfo');
    if (bagUpgradeInfo) {
      bagUpgradeInfo.textContent = capacity >= 200
        ? '容量 ' + capacity + '/200，已達上限'
        : `容量 ${capacity}/200 · 下次擴充 ${format(bagUpgradeCost(capacity))}$`;
;
    }

    const activePage = documentRef.querySelector('.page.active')?.id;
    if (activePage === 'page-inventory') refreshInventoryAfterRoll();
    else if (activePage === 'page-codex') renderCodex();
    else if (activePage === 'page-workshop') renderPotions();
    else if (activePage === 'page-quests') renderQuests();
    else if (activePage === 'page-profile') renderProfile();
    else if (activePage === 'page-pets') renderPetsPage();
  }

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
      documentRef.getElementById('tenthProgressLabel').textContent = rollsLeft === 1 ? '下一抽運氣 +100%！' : `再擲 ${rollsLeft} 次`;
      documentRef.getElementById('tenthProgressBar').style.width = (tenthCount * 10) + '%';
    }

    documentRef.getElementById('playerName').textContent = S.name;
    documentRef.getElementById('avatar').textContent = (S.name || '旅').slice(0, 1);
    documentRef.getElementById('totalRolls').textContent = format(S.rolls);
    documentRef.getElementById('uniqueCount').textContent = totalUnique() + ' / ' + D.length;
    documentRef.getElementById('luckStat').textContent = '+' + luck() + '%';
    documentRef.getElementById('coinBalance').textContent = formatWalletScientific(S.coins);
    documentRef.getElementById('bagTotal').textContent = totalDice() + ' / ' + (Number(S.bagCapacity) || 35);

    const historyRoot = documentRef.getElementById('recentRollHistory');
    if (historyRoot) {
      historyRoot.replaceChildren();
      const history = Array.isArray(S.rollHistory) ? S.rollHistory.slice(0, 10) : [];
      if (!history.length) {
        const empty = documentRef.createElement('div');
        empty.className = 'empty';
        empty.textContent = '完成擲骰後，最近結果會顯示在這裡。';
        historyRoot.appendChild(empty);
      } else {
        for (const item of history) {
          const row = documentRef.createElement('div');
          row.className = 'recent-roll-row';
          const identity = documentRef.createElement('div');
          identity.className = 'recent-roll-identity';
          const icon = documentRef.createElement('span');
          icon.className = 'recent-roll-icon';
          icon.textContent = item.icon || '🎲';
          if (item.color) icon.style.color = item.color;
          const details = documentRef.createElement('div');
          details.className = 'recent-roll-details';
          const name = documentRef.createElement('b');
          name.textContent = item.name || '未知骰子';
          const odds = documentRef.createElement('small');
          const denominator = Math.max(0, Number(item.den) || 0);
          odds.textContent = denominator > 0 ? '1/' + format(denominator) : '機率未知';
          details.append(name, odds);
          identity.append(icon, details);
          const meta = documentRef.createElement('div');
          meta.className = 'recent-roll-meta';
          const time = documentRef.createElement('time');
          const parsed = Date.parse(item.time || '');
          time.textContent = Number.isFinite(parsed) ? new Date(parsed).toLocaleTimeString([], {hour:'2-digit',minute:'2-digit',second:'2-digit'}) : '';
          const status = documentRef.createElement('small');
          const labels = {bag:'已收入背包',sold:'自動出售',material:'自動保留材料',weather:'自動投入天氣'};
          status.textContent = labels[item.disposition] || '擲骰完成';
          meta.append(time, status);
          row.append(identity, meta);
          historyRoot.appendChild(row);
        }
      }
    }
    const autoSellStatus = documentRef.getElementById('autoSellStatus');
    if (autoSellStatus) {
      const selectedCount = Array.isArray(S.autoDeleteDice) ? S.autoDeleteDice.length : 0;
      autoSellStatus.textContent = selectedCount ? '已選 ' + selectedCount + ' 種' : '尚未設定';
    }

    renderAutoDepositOptions();
    documentRef.getElementById('rollBtn').disabled = isRolling() || totalDice() >= (Number(S.bagCapacity) || 35);
    documentRef.getElementById('autoBtn').disabled = totalDice() >= (Number(S.bagCapacity) || 35) || isAutoRolling();
    const capacity = Number(S.bagCapacity) || 35;
    const upgradeButton = documentRef.getElementById('upgradeBagBtn');
    upgradeButton.hidden = capacity >= 200;
    upgradeButton.disabled = capacity >= 200 || Number(S.coins) < bagUpgradeCost(capacity);
    upgradeButton.textContent = '擴充 +1 · ' + format(bagUpgradeCost(capacity));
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
    renderInventory();
    renderCodex();
    renderGloves();
    renderPotions();
    renderQuests();
    renderProfile();
  }

  return { render, renderAfterRoll };
}
