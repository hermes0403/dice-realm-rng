import { lockedDiceIndexes, unlockedDiceCount } from '../systems/dice-locks.js';
import { createDiceSaleService } from '../services/dice-sale.js?v=20261209-t0245-dice-sale-await';
import { filterAutoSellDice, autoSellOptionColor } from '../systems/auto-sell-dice.js?v=20261203-t0200-christmas-auto-sell';
export { filterAutoSellDice };

/** Inventory rendering and its local selection/sale interactions. */
export function createInventoryUI({
  D,
  KEY,
  supabaseClient,
  getCurrentUser,
  getDeviceLockId,
  ensureDeviceLock,
  flushCloudSave,
  adoptServerSale,
  localStorageRef,
  getState,
  format,
  escapeHTML,
  chanceText,
  persistAutoSellPrefs,
  save,
  toast,
  totalDice,
  byId,
  coinEarningMultiplier,
  checkDailyReward,
  render
}) {
  // Move the existing pet inventory card into the dedicated backpack tab.
  const petInventoryCard = document.getElementById('petInventoryGrid')?.closest('.card');
  const inventoryPetPanel = document.getElementById('inventoryPetPanel');
  if (petInventoryCard && inventoryPetPanel) inventoryPetPanel.appendChild(petInventoryCard);

  const inventoryDicePanel = document.getElementById('inventoryDicePanel');
  const inventoryCategoryButtons = document.querySelectorAll('[data-inventory-category]');
  inventoryCategoryButtons.forEach(button => button.addEventListener('click', () => {
    const showPets = button.dataset.inventoryCategory === 'pets';
    if (inventoryDicePanel) inventoryDicePanel.hidden = showPets;
    if (inventoryPetPanel) inventoryPetPanel.hidden = !showPets;
    inventoryCategoryButtons.forEach(item => {
      const active = item === button;
      item.classList.toggle('active', active);
      item.setAttribute('aria-pressed', active ? 'true' : 'false');
    });
  }));

  let inventorySellMode = false;
  let inventoryLockMode = false;
  let inventorySaleBusy = false;
  let inventorySaleProgress = '';
  const diceSaleService = createDiceSaleService({
    KEY, supabaseClient, getCurrentUser, getDeviceLockId, ensureDeviceLock,
    flushCloudSave, adoptServerSale, localStorageRef,
    onProgress: message => {
      inventorySaleProgress = message;
      updateInventorySelectedCount();
    }
  });

  async function executeSale(counts) {
    if (inventorySaleBusy) return false;
    inventorySaleBusy = true;
    inventorySaleProgress = '準備出售…';
    updateInventorySelectedCount();
    toast('已開始出售，正在確認雲端存檔…');
    try {
      const sale = await diceSaleService.sellDice(counts);
      checkDailyReward();
      inventorySellMode = false;
      document.getElementById('inventoryGrid')?.classList.remove('sell-select-mode');
      render();
      toast(`已出售 ${format(Number(sale.sold_count) || 0)} 顆骰子，獲得 ${format(Number(sale.coins_added) || 0)} 金幣`);
      return true;
    } catch (error) {
      console.warn('Dice sale failed', error);
      toast(String(error?.message || '骰子出售失敗，伺服器未確認前不會本機扣除'));
      return false;
    } finally {
      inventorySaleBusy = false;
      inventorySaleProgress = '';
      updateInventorySelectedCount();
    }
  }
  function lockedSet() {
    const S = getState();
    if (!Array.isArray(S.lockedDice)) S.lockedDice = [];
    return new Set(S.lockedDice);
  }

  function updateLockModeButton() {
    const button = document.getElementById('lockDiceModeBtn');
    if (!button) return;
    button.textContent = inventoryLockMode ? '解除鎖定' : '鎖定';
    button.classList.toggle('active', inventoryLockMode);
  }

  function itemHTML(dice, owned = true) {
    const S = getState();
    const count = S.bag[dice.id] || 0;
    return `<article class="item ${dice.den >= 65536 ? 'ultra' : dice.den >= 2048 ? 'rare' : ''}" style="--c:${dice.color}"><div class="count">${owned ? '×' + count : '???'}</div><div class="ico ${['d33','d34','d35','d36'].includes(dice.id) ? 'halloween-compact' : ''}" style="color:${owned ? (dice.iconColor || dice.color) : '#525873'}">${owned ? dice.icon : '?'}</div><h3>${owned ? dice.name : '未知骰子'}</h3><p>${owned ? chanceText(dice) : '尚未發現'}</p><p>${owned ? dice.desc : '繼續擲骰以解鎖資料。'}</p>${owned && S.first[dice.id] ? `<p>首次：${new Date(S.first[dice.id]).toLocaleDateString()}</p>` : ''}</article>`;
  }

  function renderAutoSellOptions() {
    const S = getState();
    const box = document.getElementById('autoSellDiceOptions');
    if (!box) return;
    const savedIds = Array.isArray(S.autoDeleteDice) ? S.autoDeleteDice : [];
    const { dice, selectedIds: safeIds } = filterAutoSellDice(D, savedIds);
    if (safeIds.length !== savedIds.length) {
      S.autoDeleteDice = safeIds;
      persistAutoSellPrefs();
      save();
    }
    const renderOne = item => {
      const selected = safeIds.includes(item.id);
      const color = autoSellOptionColor(item);
      const weatherLabel = ({ rain: '雨', snow: '雪', thunder: '打雷', crystal: '水晶', hell: '地獄' })[item.weather] || '天氣';
      return `<label class="auto-sell-option"><input type="checkbox" data-auto-delete="${item.id}" ${selected ? 'checked' : ''}><span style="color:${color}!important"><b>${chanceText(item)}</b> ${item.name}${item.weather ? `（${weatherLabel}）` : ''}</span></label>`;
    };
    box.innerHTML = `<div class="auto-sell-bulk-actions"><button type="button" class="quiet" id="autoSellSelectAllBtn">一鍵全選</button><button type="button" class="quiet" id="autoSellClearAllBtn">一鍵全取消</button></div>` + dice.map(renderOne).join('');
  }

  function renderAutoDepositOptions() {
    const S = getState();
    const box = document.getElementById('autoDepositDiceOptions');
    if (!box) return;
    const order = { rain: 0, snow: 1, thunder: 2, crystal: 3, hell: 4 };
    const labels = { rain: '🌧️ 雨', snow: '❄️ 雪', thunder: '⚡ 雷', crystal: '💎 水晶', hell: '🔥 地獄' };
    const colors = { rain: '#3298ff', snow: '#ffffff', thunder: '#fff000', crystal: '#e34dff', hell: '#9b0018' };
    const dice = D.filter(item => !!item.weather && Number(item.den) >= 2 && Number(item.den) <= 1000000)
      .slice().sort((a, b) => (order[a.weather] ?? 99) - (order[b.weather] ?? 99) || a.den - b.den);
    let last = '';
    box.innerHTML = dice.map(item => {
      const selected = (S.autoDepositDice || []).includes(item.id);
      const color = colors[item.weather] || '#dce4ff';
      let heading = '';
      if (last !== item.weather) {
        last = item.weather;
        heading = `<div class="auto-weather-group-title" style="color:${color}">${labels[item.weather] || item.weather}天氣（機率由小到大）</div>`;
      }
      return `${heading}<label class="auto-sell-option"><input type="checkbox" data-auto-deposit-dice="${item.id}" ${selected ? 'checked' : ''}><span style="color:${color}!important"><b>${chanceText(item)}</b> ${escapeHTML(item.name)}</span></label>`;
    }).join('') || '<div class="empty">目前沒有可設定的天氣骰子。</div>';
  }

  function updateInventorySelectedCount() {
    const grid = document.getElementById('inventoryGrid');
    if (!grid) return;
    const total = grid.querySelectorAll('input[data-sell-select]:checked').length;
    const label = document.getElementById('inventorySelectedCount');
    const button = document.getElementById('sellSelectedDiceBtn');
    if (label) label.textContent = inventorySellMode ? `已選擇 ${format(total)} 顆骰子` : '';
    if (button) {
      button.textContent = inventorySaleBusy
        ? (inventorySaleProgress || '出售中…')
        : inventorySellMode ? (total ? `出售已選骰子 (${format(total)})` : '取消選擇') : '出售';
      button.disabled = inventorySaleBusy;
    }
    const tools = document.getElementById('inventoryToolsControls');
    if (tools) tools.querySelectorAll('select,input,button').forEach(control => { control.disabled = inventorySellMode; });
    grid.querySelectorAll('.inventory-tile').forEach(tile => {
      const input = tile.querySelector('input[data-sell-select]');
      const selected = Boolean(inventorySellMode && input?.checked && !input.disabled);
      tile.classList.toggle('is-sell-selected', selected);
      if (input) input.setAttribute('aria-checked', selected ? 'true' : 'false');
    });
  }

  function renderInventory() {
    const S = getState();
    const grid = document.getElementById('inventoryGrid');
    const previouslySelected = inventorySellMode
      ? [...grid.querySelectorAll('input[data-sell-select]:checked')].map(input => input.dataset.sellSelect + ':' + input.dataset.sellIndex)
      : [];
    const halloweenIds = new Set(['d33', 'd34', 'd35', 'd36']);
    const mutationColors = { rain: '#3298ff', snow: '#ffffff', thunder: '#fff000', crystal: '#d56bff', hell: '#ff3434' };
    const categoryOrder = dice => halloweenIds.has(dice.id) ? 1 : dice.season === 'christmas' ? 2 : (itemWeather(dice) ? ({ rain: 3, snow: 4, thunder: 5, crystal: 6, hell: 7 }[dice.weather] ?? 8) : 0);
    const diceKind = item => halloweenIds.has(item.id) ? 'halloween' : item.season === 'christmas' ? 'christmas' : (item.weather || item.glitchBonus) ? 'weather' : 'normal';
    const itemWeather = item => Boolean(item.weather || item.glitchBonus);
    const typeFilter = document.getElementById('inventoryTypeCycleBtn')?.dataset.filterValue || 'all';
    const sortMode = document.getElementById('inventorySortMode')?.value || 'default';
    let dice = D.filter(item => (Number(S.bag[item.id]) || 0) > 0)
      .filter(item => typeFilter === 'all' || diceKind(item) === typeFilter);
    const firstTime = item => Date.parse(S.first?.[item.id] || '') || 0;
    dice.sort((a, b) => {
      const denA = Number(a.den) || 0, denB = Number(b.den) || 0;
      switch (sortMode) {
        case 'multiplier-asc': return denA - denB;
        case 'multiplier-desc': return denB - denA;
        case 'first-asc': return firstTime(a) - firstTime(b) || denA - denB;
        case 'first-desc': return firstTime(b) - firstTime(a) || denB - denA;
        default: return categoryOrder(a) - categoryOrder(b) || denA - denB;
      }
    });
    const summary = document.getElementById('inventoryFilterSummary');
    if (summary) {
      const visibleCount = dice.reduce((sum, item) => sum + (Number(S.bag[item.id]) || 0), 0);
      summary.textContent = `顯示 ${dice.length} 種骰子・${format(visibleCount)} 顆`;
    }
    let html = '';
    for (const item of dice) {
      const count = Number(S.bag[item.id]) || 0;
      const halloween = halloweenIds.has(item.id);
      const color = halloween ? '#ff8a3d' : (mutationColors[item.weather] || '#4df27c');
      const christmasName = item.season === 'christmas';
      const chanceClass = christmasName ? 'tile-chance christmas-gradient' : 'tile-chance';
      const chanceStyle = christmasName ? '' : ` style="color:${color}"`;
      const nameClass = christmasName ? 'tile-name christmas-gradient' : 'tile-name';
      const nameStyle = christmasName ? '' : ` style="color:${color}"`;
      for (let n = 0; n < count; n++) {
        const locked = lockedDiceIndexes(S, item.id).has(n);
        html += `<label class="inventory-tile ${locked ? 'dice-locked' : ''}" data-dice-id="${item.id}" data-dice-index="${n}" style="--rarity-color:${color};color:${color}" title="${escapeHTML(item.name)} · ${chanceText(item)}"><input type="checkbox" data-sell-select="${item.id}" data-sell-index="${n}" ${locked ? "disabled" : ""} aria-label="選擇出售${escapeHTML(item.name)}第${n + 1}顆"><button type="button" class="dice-lock-star" data-toggle-dice-lock="1" aria-label="切換鎖定">${locked ? "★" : ""}</button><span class="${chanceClass}"${chanceStyle}>${chanceText(item)}</span><span class="tile-icon" style="color:${color}">${item.icon}</span><span class="${nameClass}"${nameStyle}>${escapeHTML(item.name)}</span><span class="tile-index">#${n + 1}</span></label>`;
      }
    }
    grid.innerHTML = html || '<div class="empty" style="grid-column:1/-1">背包目前沒有骰子。</div>';
    if (inventorySellMode) {
      grid.classList.add('sell-select-mode');
      const remaining = new Set(previouslySelected);
      grid.querySelectorAll('input[data-sell-select]').forEach(input => {
        const key = input.dataset.sellSelect + ':' + input.dataset.sellIndex;
        if (!input.disabled && remaining.has(key)) {
          input.checked = true;
          remaining.delete(key);
        }
      });
    }
    const bagCount = document.getElementById('bagCount');
    if (bagCount) bagCount.textContent = format(totalDice()) + ' 顆';
    updateInventorySelectedCount();
  }

  async function sellMany(id, button) {
    const dice = byId(id);
    if (!dice || inventorySaleBusy) return false;
    const row = button?.closest('.inventory-row');
    const input = row?.querySelector(`[data-sell-qty="${id}"]`);
    const S = getState();
    const have = Number(S.bag[id]) || 0;
    const available = unlockedDiceCount(S, id);
    const amount = Math.floor(Number(input?.value) || 0);
    if (have <= 0 || amount < 1) { toast('請輸入有效出售數量'); return false; }
    if (amount > available) {
      toast('請取消星號在出售');
      if (input) input.value = String(available);
      return false;
    }
    return executeSale({ [id]: amount });
  }

  function bagUpgradeCost(currentCapacity) {
    return 1000 + Math.max(0, Math.floor(Number(currentCapacity) || 35) - 35) * 500;
  }

  document.getElementById('autoSellDiceOptions').addEventListener('change', event => {
    const id = event.target.dataset.autoDelete;
    if (!id) return;
    const S = getState();
    const selected = new Set(S.autoDeleteDice || []);
    if (event.target.checked) selected.add(id);
    else selected.delete(id);
    S.autoDeleteDice = [...selected];
    persistAutoSellPrefs();
    save();
    toast(event.target.checked ? '已加入自動出售清單' : '已從自動出售清單移除');
  });

  document.getElementById('autoSellDiceOptions').addEventListener('click', event => {
    const action = event.target.closest('#autoSellSelectAllBtn, #autoSellClearAllBtn');
    if (!action) return;
    const S = getState();
    const allowed = filterAutoSellDice(D, []).dice.map(item => item.id);
    S.autoDeleteDice = action.id === 'autoSellSelectAllBtn' ? allowed : [];
    persistAutoSellPrefs();
    save();
    renderAutoSellOptions();
    toast(action.id === 'autoSellSelectAllBtn' ? `已全選 ${allowed.length} 種骰子` : '已取消全部自動出售');
  });

  document.getElementById('autoDepositDiceOptions').addEventListener('change', event => {
    const id = event.target.dataset.autoDepositDice;
    if (!id) return;
    const S = getState();
    const selected = new Set(S.autoDepositDice || []);
    if (event.target.checked) selected.add(id);
    else selected.delete(id);
    S.autoDepositDice = [...selected];
    save();
    toast(event.target.checked ? '已加入自動投入清單' : '已從自動投入清單移除');
  });

  document.getElementById('inventoryGrid').addEventListener('click', event => {
    const lock = event.target.closest('[data-toggle-dice-lock]');
    if (lock) {
      event.preventDefault();
      event.stopPropagation();
      if (!inventoryLockMode) return;
      const tile = lock.closest('.inventory-tile');
      const key = tile.dataset.diceId + ':' + tile.dataset.diceIndex;
      const S = getState(), locks = lockedSet();
      if (locks.has(key)) locks.delete(key); else locks.add(key);
      S.lockedDice = [...locks];
      save();
      renderInventory();
      return;
    }
    const tile = event.target.closest('.inventory-tile');
    if (tile && inventoryLockMode) {
      event.preventDefault();
      const key = tile.dataset.diceId + ':' + tile.dataset.diceIndex;
      const S = getState(), locks = lockedSet();
      if (locks.has(key)) locks.delete(key); else locks.add(key);
      S.lockedDice = [...locks];
      save();
      renderInventory();
      return;
    }
    if (tile && (!inventorySellMode || tile.classList.contains('dice-locked'))) event.preventDefault();
  });
  document.getElementById('inventoryGrid').addEventListener('change', event => {
    if (event.target.matches('input[data-sell-select]')) updateInventorySelectedCount();
  });
  const typeCycleButton = document.getElementById('inventoryTypeCycleBtn');
  const sortControl = document.getElementById('inventorySortMode');
  const clearFiltersButton = document.getElementById('clearInventoryFiltersBtn');
  const typeCycle = [
    { value: 'all', label: '全部' },
    { value: 'normal', label: '一般' },
    { value: 'weather', label: '天氣' },
    { value: 'halloween', label: '萬聖節' },
    { value: 'christmas', label: '聖誕節' }
  ];
  typeCycleButton?.addEventListener('click', () => {
    if (inventorySellMode) return;
    const current = typeCycle.findIndex(item => item.value === typeCycleButton.dataset.filterValue);
    const next = typeCycle[(current + 1 + typeCycle.length) % typeCycle.length];
    typeCycleButton.dataset.filterValue = next.value;
    typeCycleButton.textContent = next.label;
    typeCycleButton.setAttribute('aria-label', `骰子種類篩選：${next.label}，點擊切換`);
    renderInventory();
  });
  sortControl?.addEventListener('change', () => renderInventory());
  clearFiltersButton?.addEventListener('click', () => {
    if (typeCycleButton) {
      typeCycleButton.dataset.filterValue = 'all';
      typeCycleButton.textContent = '全部';
      typeCycleButton.setAttribute('aria-label', '骰子種類篩選：全部，點擊切換');
    }
    if (sortControl) sortControl.value = 'default';
    renderInventory();
    toast('已清除背包篩選與排序');
  });

  document.getElementById('lockDiceModeBtn').addEventListener('click', () => {
    if (inventorySellMode) {
      inventorySellMode = false;
      document.getElementById('inventoryGrid').classList.remove('sell-select-mode');
      updateInventorySelectedCount();
    }
    inventoryLockMode = !inventoryLockMode;
    updateLockModeButton();
  });
  updateLockModeButton();

  document.getElementById('selectAllSellDiceBtn').addEventListener('click', () => {
    const grid = document.getElementById('inventoryGrid');
    if (inventoryLockMode) {
      inventoryLockMode = false;
      updateLockModeButton();
    }
    if (!inventorySellMode) {
      inventorySellMode = true;
      grid.classList.add('sell-select-mode');
    }
    let selected = 0;
    grid.querySelectorAll('input[data-sell-select]').forEach(input => {
      if (input.disabled) {
        input.checked = false;
        return;
      }
      input.checked = true;
      selected++;
    });
    updateInventorySelectedCount();
    toast(selected ? `已選取 ${format(selected)} 顆未加星號的骰子` : '沒有可出售的未加星號骰子');
  });

  document.getElementById('sellSelectedDiceBtn').addEventListener('click', async () => {
    if (inventorySaleBusy) return;
    const S = getState();
    const grid = document.getElementById('inventoryGrid');
    if (inventoryLockMode) {
      inventoryLockMode = false;
      updateLockModeButton();
    }
    if (!inventorySellMode) {
      inventorySellMode = true;
      grid.classList.add('sell-select-mode');
      updateInventorySelectedCount();
      toast('請點選要出售的單顆骰子');
      return;
    }
    const checked = [...grid.querySelectorAll('input[data-sell-select]:checked')];
    if (checked.some(input => input.closest('.inventory-tile')?.classList.contains('dice-locked'))) { toast('請取消星號在出售'); return; }
    if (!checked.length) {
      inventorySellMode = false;
      grid.classList.remove('sell-select-mode');
      updateInventorySelectedCount();
      return;
    }
    const counts = new Map();
    for (const input of checked) counts.set(input.dataset.sellSelect, (counts.get(input.dataset.sellSelect) || 0) + 1);
    const total = checked.length;
    const summary = [...counts.entries()].map(([id, count]) => {
      const dice = byId(id);
      return dice ? `${dice.name} ×${count}` : null;
    }).filter(Boolean).join('、');
    if (!window.confirm(`你即將出售 ${format(total)} 顆骰子：\n${summary}\n\n此舉動不可復原，確定要出售嗎？`)) return;
    for (const [id, amount] of counts) {
      if (amount > unlockedDiceCount(S, id)) {
        toast('請取消星號在出售');
        return;
      }
    }
    await executeSale(Object.fromEntries(counts));
  });

  return { itemHTML, renderAutoSellOptions, renderAutoDepositOptions, updateInventorySelectedCount, renderInventory, sellMany, bagUpgradeCost };
}
