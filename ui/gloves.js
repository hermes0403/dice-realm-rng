/** Glove ownership, crafting, purchase, and equipment UI. */
export function createGloveUI(deps) {
  const {
    getState, D, G, supabaseClient, getCurrentUser, byId, glove, currentGlove,
    format, formatWalletScientific, save, flushCloudSave, adoptServerBag, adoptServerRoll = () => false, render, toast, timerManager, escapeHTML = value => String(value),
    rewardText, grantAchievementReward, showAchievementPopup,
    checkAchievements, logCraft, KEY, userSaveKey, documentRef, confirmAction,
    openAuth, localStorageRef = globalThis.localStorage
  } = deps;
  let glovePurchaseBusy = false;
  let timeCrystalBusy = false;
  let timeCrystalStatus = null;
  let timeCrystalStatusUserId = null;
  let timeCrystalStatusLoading = false;
  let timeCrystalPickerSlot = null;
  let timeCrystalSelectedDieId = null;
  let timeCrystalExpanded = false;
  let timeCrystalTicker = null;
  let christmasConverterBusy = false;
  let christmasConverterStatus = null;
  let christmasConverterStatusUserId = null;
  let christmasConverterStatusLoading = false;
  let christmasConverterExpanded = false;
  let christmasConverterPickerSlot = null;
  let christmasConverterSelectedDieId = null;
  let christmasConverterUsePickerOpen = false;
  let christmasConverterUseSelectedDieId = null;
  let christmasConverterLastResult = null;

  async function loadTimeCrystalStatus(force = false) {
    const user = getCurrentUser();
    const userId = user?.id || null;
    if (!userId || !supabaseClient) {
      timeCrystalStatus = null;
      timeCrystalStatusUserId = null;
      timeCrystalPickerSlot = null;
      timeCrystalSelectedDieId = null;
      timeCrystalExpanded = false;
      return null;
    }
    if (timeCrystalStatusUserId && timeCrystalStatusUserId !== userId) {
      timeCrystalPickerSlot = null;
      timeCrystalSelectedDieId = null;
      timeCrystalExpanded = false;
      timeCrystalStatus = null;
    }
    if (!force && (timeCrystalStatusUserId === userId || timeCrystalStatusLoading)) return timeCrystalStatus;
    timeCrystalStatusUserId = userId;
    timeCrystalStatusLoading = true;
    try {
      const { data, error } = await supabaseClient.rpc('get_time_crystal_status');
      if (error) throw error;
      if (getCurrentUser()?.id !== userId) return null;
      timeCrystalStatus = data || {};
      getState().timeCrystalPending = !!data?.pending;
      return timeCrystalStatus;
    } catch (error) {
      console.warn('Time Crystal status unavailable', error);
      timeCrystalStatus = { error: true };
      return null;
    } finally {
      timeCrystalStatusLoading = false;
      if (getCurrentUser()?.id === userId) renderGloves();
    }
  }

  function renderTimeCrystalCard(itemWorkshopList) {
    const state = getState();
    const user = getCurrentUser();
    const statusReady = !!user && timeCrystalStatusUserId === user.id && !!timeCrystalStatus && !timeCrystalStatus.error;
    const owned = statusReady && !!timeCrystalStatus.owned;
    const materials = timeCrystalStatus?.materials && typeof timeCrystalStatus.materials === 'object'
      ? timeCrystalStatus.materials : {};
    const pending = !!state.timeCrystalPending;
    const cooldownUntil = Date.parse(timeCrystalStatus?.cooldown_until || '') || 0;
    const left = Math.max(0, cooldownUntil - Date.now());
    const totalSeconds = Math.ceil(left / 1000);
    const timeText = totalSeconds > 0
      ? (totalSeconds >= 3600
          ? String(Math.floor(totalSeconds / 3600)).padStart(2, '0') + ':' +
            String(Math.floor(totalSeconds % 3600 / 60)).padStart(2, '0') + ':' +
            String(totalSeconds % 60).padStart(2, '0')
          : String(Math.floor(totalSeconds / 60)).padStart(2, '0') + ':' +
            String(totalSeconds % 60).padStart(2, '0'))
      : '';
    const slots = [
      { slot: 'time', label: '時序骰子', icon: '⌛', ids: ['d15'] },
      { slot: 'void', label: '虛空骰子', icon: '◉', ids: ['d14'] },
      { slot: 'glitch', label: '故障骰子（任一故障系列）', icon: '⚠️', ids: D.filter(dice => dice.glitchBonus).map(dice => dice.id) }
    ];
    const complete = slots.every(item => typeof materials[item.slot] === 'string' && item.ids.includes(materials[item.slot]));
    const rows = slots.map(item => {
      const depositedId = materials[item.slot];
      const depositedDie = depositedId ? byId(depositedId) : null;
      const completeRow = !!depositedDie && item.ids.includes(depositedId);
      const label = completeRow && item.slot === 'glitch'
        ? '故障骰子 · ' + escapeHTML(depositedDie.name)
        : item.label;
      return '<div class="time-crystal-material-row">' +
        '<span class="time-crystal-material-name">' + item.icon + ' ' + label + '</span>' +
        '<span class="time-crystal-material-progress">' + (completeRow ? '1/1 ✓' : '0/1') + '</span>' +
        (completeRow ? '<span class="time-crystal-material-done">已投入</span>' :
          '<button type="button" class="quiet time-crystal-add" data-time-crystal-add="' + item.slot + '"' +
          (!statusReady || timeCrystalBusy ? ' disabled' : '') + '>添加</button>') +
        '</div>';
    }).join('');
    let status = '';
    if (!user) status = '登入雲端帳號後即可投入材料與合成。';
    else if (!statusReady) status = timeCrystalStatus?.error ? '雲端狀態讀取失敗，請重新讀取。' : '正在讀取道具狀態…';
    else if (pending) status = '效果已啟用：下一次玩家召喚天氣將延長 20%。';
    else if (left > 0) status = '⏳ 冷卻中 · ' + timeText;
    else if (!owned && complete) status = '材料已齊全，可以合成。';
    else if (!owned) status = '逐項投入材料，進度 ' + slots.filter(item => materials[item.slot]).length + '/3。';

    const button = timeCrystalStatus?.error
      ? '<button type="button" class="quiet" style="width:100%;min-height:36px" data-refresh-time-crystal>重新讀取道具狀態</button>'
      : owned
        ? '<button class="primary" type="button" style="width:100%;min-height:38px" data-use-time-crystal ' +
          (timeCrystalBusy || pending || left > 0 || !statusReady ? 'disabled' : '') + '>' +
          (pending ? '效果已啟用' : left > 0 ? '冷卻中 ' + timeText : '⌛ 使用時序結晶') + '</button>'
        : '<button class="primary" type="button" style="width:100%;min-height:38px" data-craft-time-crystal ' +
          (timeCrystalBusy || !statusReady || !complete ? 'disabled' : '') + '>合成時序結晶</button>';

    let picker = '';
    if (timeCrystalPickerSlot && !owned) {
      const selectedSlot = slots.find(item => item.slot === timeCrystalPickerSlot);
      const available = selectedSlot
        ? selectedSlot.ids.map(id => byId(id)).filter(dice => dice && Number(state.bag?.[dice.id]) > 0)
        : [];
      const options = available.length
        ? available.map(dice => {
            const selected = timeCrystalSelectedDieId === dice.id;
            return '<button type="button" class="time-crystal-die-option' + (selected ? ' selected' : '') +
              '" data-time-crystal-select="' + dice.id + '" aria-pressed="' + selected + '">' +
              '<span>' + (dice.icon || '🎲') + ' ' + escapeHTML(dice.name) + '</span>' +
              '<span>×' + format(Number(state.bag?.[dice.id]) || 0) + '</span></button>';
          }).join('')
        : '<p class="mini">背包中沒有符合這項材料的骰子。</p>';
      picker = '<div class="pet-sell-modal time-crystal-picker" role="dialog" aria-modal="true" aria-labelledby="timeCrystalPickerTitle">' +
        '<div class="pet-sell-dialog">' +
        '<div class="section-head"><h3 id="timeCrystalPickerTitle" style="margin:0">選擇投入材料</h3>' +
        '<button type="button" class="quiet" data-time-crystal-cancel>關閉</button></div>' +
        '<p class="mini">選擇一顆 ' + (selectedSlot?.label || '配方材料') + '，確認後會從背包消耗。</p>' +
        '<div class="time-crystal-die-options">' + options + '</div>' +
        '<div class="pet-sell-actions"><button type="button" class="quiet" data-time-crystal-cancel>取消</button>' +
        '<button type="button" class="primary" data-time-crystal-confirm ' +
        (!available.some(dice => dice.id === timeCrystalSelectedDieId) || timeCrystalBusy ? 'disabled' : '') +
        '>' + (timeCrystalBusy ? '正在投入…' : '確認投入') + '</button></div></div></div>';
    }

    const progress = slots.filter(item => {
      const id = materials[item.slot];
      return typeof id === 'string' && item.ids.includes(id);
    }).length;
    const expanded = owned || timeCrystalExpanded;
    const heading = owned
      ? '<div class="section-head time-crystal-heading"><h3 style="margin:0">⌛ 時序結晶</h3><span class="pill">已合成</span></div>'
      : '<button type="button" class="time-crystal-toggle" data-time-crystal-toggle aria-expanded="' + expanded + '">' +
        '<span class="time-crystal-toggle-title">⌛ 時序結晶</span>' +
        '<span class="pill">' + (statusReady ? progress + '/3' : '讀取中') + '</span>' +
        '<span class="time-crystal-toggle-chevron">' + (expanded ? '⌃' : '⌄') + '</span></button>';

    itemWorkshopList.innerHTML +=
      '<div class="recipe weather-converter-card time-crystal-card" style="display:block;padding:12px;margin-top:10px">' +
      heading +
      (owned
        ? '<p class="time-crystal-description">可使下個天氣延長20%時間</p>' + button +
          '<p class="mini time-crystal-caption">可重複使用，每次使用後冷卻 1 小時。</p>'
        : expanded
          ? '<p class="time-crystal-description">可使下個天氣延長20%時間</p>' +
            '<div class="time-crystal-material-list">' + rows + '</div>' + button +
            '<p class="mini time-crystal-caption">' + status + '</p>' + picker
          : '') +
      '</div>';
  }

  function openTimeCrystalMaterialPicker(slot) {
    const user = getCurrentUser();
    if (!user || !supabaseClient) {
      openAuth();
      toast('請先登入雲端帳號');
      return;
    }
    if (!['time', 'void', 'glitch'].includes(slot) || timeCrystalBusy) return;
    const materials = timeCrystalStatus?.materials || {};
    if (materials[slot]) return;
    timeCrystalPickerSlot = slot;
    timeCrystalSelectedDieId = null;
    timeCrystalExpanded = true;
    renderGloves();
  }

  async function depositTimeCrystalMaterial() {
    const user = getCurrentUser();
    if (!user || !supabaseClient) {
      openAuth();
      toast('請先登入雲端帳號');
      return;
    }
    if (timeCrystalBusy || !timeCrystalPickerSlot || !timeCrystalSelectedDieId) return;
    const slot = timeCrystalPickerSlot;
    const dieId = timeCrystalSelectedDieId;
    const valid = slot === 'time' ? dieId === 'd15'
      : slot === 'void' ? dieId === 'd14'
      : slot === 'glitch' ? !!D.find(dice => dice.id === dieId && dice.glitchBonus)
      : false;
    if (!valid || Number(getState().bag?.[dieId]) < 1) {
      toast('背包中沒有可投入的對應骰子，請重新整理背包');
      return;
    }
    timeCrystalBusy = true;
    toast('正在確認投入材料…');
    renderGloves();
    try {
      const flushed = await flushCloudSave();
      if (flushed === false) throw new Error('雲端存檔尚未同步完成，材料尚未投入，請稍後重試');
      if (getCurrentUser()?.id !== user.id) throw new Error('登入帳號已切換，請重新操作');
      const { data, error } = await supabaseClient.rpc('deposit_time_crystal_material', {
        p_die_id: dieId,
        p_expected_user_id: user.id
      });
      if (error) throw error;
      if (!data?.ok || !data?.bag || !data?.materials || !data?.updated_at) throw new Error('伺服器未確認材料投入結果');
      if (getCurrentUser()?.id !== user.id) throw new Error('登入帳號已切換，請重新載入存檔');
      if (typeof adoptServerBag !== 'function' || !adoptServerBag(data.bag, data.updated_at)) {
        throw new Error('材料已由伺服器處理，但本機存檔同步基準未能更新，請重新載入遊戲');
      }
      timeCrystalStatus = { ...(timeCrystalStatus || {}), materials: data.materials };
      timeCrystalPickerSlot = null;
      timeCrystalSelectedDieId = null;
      render();
      toast('材料已投入工坊');
    } catch (error) {
      console.error('Time Crystal material deposit failed', error);
      if (/already deposited|已投入/.test(error.message || '')) {
        timeCrystalPickerSlot = null;
        timeCrystalSelectedDieId = null;
        await loadTimeCrystalStatus(true);
      }
      toast(error.message || '材料投入失敗，請稍後重試');
    } finally {
      timeCrystalBusy = false;
      renderGloves();
    }
  }


  const christmasConverterSlots = [
    { slot: 'snowflake', label: '雪花骰子', id: 'xmas1', icon: '❄️' },
    { slot: 'bell', label: '聖誕鈴鐺骰子', id: 'xmas2', icon: '🔔' },
    { slot: 'candy_cane', label: '糖果手杖骰子', id: 'xmas3', icon: '🍬' },
    { slot: 'christmas_tree', label: '聖誕樹骰子', id: 'xmas4', icon: '🎄' },
    { slot: 'reindeer', label: '馴鹿骰子', id: 'xmas5', icon: '🦌' }
  ];

  async function loadChristmasConverterStatus(force = false) {
    const user = getCurrentUser();
    const userId = user?.id || null;
    if (!userId || !supabaseClient) {
      christmasConverterStatus = null;
      christmasConverterStatusUserId = null;
      christmasConverterExpanded = false;
      christmasConverterPickerSlot = null;
      christmasConverterUsePickerOpen = false;
      christmasConverterLastResult = null;
      return null;
    }
    if (christmasConverterStatusUserId && christmasConverterStatusUserId !== userId) {
      christmasConverterStatus = null;
      christmasConverterExpanded = false;
      christmasConverterPickerSlot = null;
      christmasConverterUsePickerOpen = false;
      christmasConverterLastResult = null;
    }
    if (!force && (christmasConverterStatusUserId === userId || christmasConverterStatusLoading)) return christmasConverterStatus;
    christmasConverterStatusUserId = userId;
    christmasConverterStatusLoading = true;
    try {
      const { data, error } = await supabaseClient.rpc('get_christmas_dice_converter_status');
      if (error) throw error;
      if (getCurrentUser()?.id !== userId) return null;
      christmasConverterStatus = data || {};
      return christmasConverterStatus;
    } catch (error) {
      console.warn('Christmas Dice Converter status unavailable', error);
      christmasConverterStatus = { error: true };
      return null;
    } finally {
      christmasConverterStatusLoading = false;
      if (getCurrentUser()?.id === userId) renderGloves();
    }
  }

  function renderChristmasConverterCard(itemWorkshopList) {
    const state = getState();
    const user = getCurrentUser();
    const statusReady = !!user && christmasConverterStatusUserId === user.id &&
      !!christmasConverterStatus && !christmasConverterStatus.error;
    const owned = statusReady && !!christmasConverterStatus.owned;
    const materials = christmasConverterStatus?.materials && typeof christmasConverterStatus.materials === 'object'
      ? christmasConverterStatus.materials : {};
    const cooldownUntil = Date.parse(christmasConverterStatus?.cooldown_until || '') || 0;
    const left = Math.max(0, cooldownUntil - Date.now());
    const totalSeconds = Math.ceil(left / 1000);
    const timeText = totalSeconds > 0
      ? String(Math.floor(totalSeconds / 3600)).padStart(2, '0') + ':' +
        String(Math.floor(totalSeconds % 3600 / 60)).padStart(2, '0') + ':' +
        String(Math.floor(totalSeconds % 60)).padStart(2, '0')
      : '';
    const progress = christmasConverterSlots.filter(item => materials[item.slot] === item.id).length;
    const complete = progress === christmasConverterSlots.length;
    const rows = christmasConverterSlots.map(item => {
      const deposited = materials[item.slot] === item.id;
      return '<div class="time-crystal-material-row">' +
        '<span class="time-crystal-material-name">' + item.icon + ' ' + item.label + '</span>' +
        '<span class="time-crystal-material-progress">' + (deposited ? '1/1 ✓' : '0/1') + '</span>' +
        (deposited ? '<span class="time-crystal-material-done">已投入</span>' :
          '<button type="button" class="quiet time-crystal-add" data-christmas-material-add="' + item.slot + '"' +
          (!statusReady || christmasConverterBusy ? ' disabled' : '') + '>添加</button>') +
        '</div>';
    }).join('');

    let status = '';
    if (!user) status = '登入雲端帳號後即可投入材料與合成。';
    else if (!statusReady) status = christmasConverterStatus?.error ? '雲端狀態讀取失敗，請重新讀取。' : '正在讀取道具狀態…';
    else if (left > 0 && owned) status = '⏳ 冷卻中 · ' + timeText;
    else if (owned) status = '轉換器已就緒，可選擇背包中的 1/2 骰子使用。';
    else if (complete) status = '材料已齊全，可以合成。';
    else status = '逐項投入材料，進度 ' + progress + '/5。';

    const craftButton = '<button class="primary" type="button" style="width:100%;min-height:38px" data-craft-christmas-converter ' +
      (christmasConverterBusy || !statusReady || !complete ? 'disabled' : '') + '>合成聖誕骰子轉換器</button>';
    const useButton = '<button class="primary" type="button" style="width:100%;min-height:38px" data-christmas-use-open ' +
      (christmasConverterBusy || !statusReady || left > 0 || !(Number(state.bag?.d1) > 0) ? 'disabled' : '') + '>' +
      (left > 0 ? '冷卻中 ' + timeText : '使用聖誕骰子轉換器') + '</button>';

    let materialPicker = '';
    if (christmasConverterPickerSlot && !owned) {
      const selectedSlot = christmasConverterSlots.find(item => item.slot === christmasConverterPickerSlot);
      const available = selectedSlot && Number(state.bag?.[selectedSlot.id]) > 0
        ? [byId(selectedSlot.id)].filter(Boolean) : [];
      const options = available.length ? available.map(dice => {
        const selected = christmasConverterSelectedDieId === dice.id;
        return '<button type="button" class="time-crystal-die-option' + (selected ? ' selected' : '') +
          '" data-christmas-material-select="' + dice.id + '" aria-pressed="' + selected + '">' +
          '<span>' + (dice.icon || '🎲') + ' ' + escapeHTML(dice.name) + '</span>' +
          '<span>×' + format(Number(state.bag?.[dice.id]) || 0) + '</span></button>';
      }).join('') : '<p class="mini">背包中沒有這項材料骰子。</p>';
      materialPicker = '<div class="pet-sell-modal time-crystal-picker" role="dialog" aria-modal="true">' +
        '<div class="pet-sell-dialog"><div class="section-head"><h3 style="margin:0">選擇投入材料</h3>' +
        '<button type="button" class="quiet" data-christmas-material-cancel>關閉</button></div>' +
        '<p class="mini">選擇一顆 ' + (selectedSlot?.label || '聖誕材料') + '，確認後會從背包消耗。</p>' +
        '<div class="time-crystal-die-options">' + options + '</div>' +
        '<div class="pet-sell-actions"><button type="button" class="quiet" data-christmas-material-cancel>取消</button>' +
        '<button type="button" class="primary" data-christmas-material-confirm ' +
        (!available.some(dice => dice.id === christmasConverterSelectedDieId) || christmasConverterBusy ? 'disabled' : '') +
        '>' + (christmasConverterBusy ? '正在投入…' : '確認投入') + '</button></div></div></div>';
    }

    let usePicker = '';
    if (christmasConverterUsePickerOpen && owned) {
      const available = Number(state.bag?.d1) > 0 ? [byId('d1')].filter(Boolean) : [];
      const options = available.length ? available.map(dice => {
        const selected = christmasConverterUseSelectedDieId === dice.id;
        return '<button type="button" class="time-crystal-die-option' + (selected ? ' selected' : '') +
          '" data-christmas-use-select="' + dice.id + '" aria-pressed="' + selected + '">' +
          '<span>' + (dice.icon || '🎲') + ' ' + dice.name + '（1/2）</span>' +
          '<span>×' + format(Number(state.bag?.[dice.id]) || 0) + '</span></button>';
      }).join('') : '<p class="mini">背包中沒有可轉換的 1/2 骰子。</p>';
      usePicker = '<div class="pet-sell-modal time-crystal-picker" role="dialog" aria-modal="true">' +
        '<div class="pet-sell-dialog"><div class="section-head"><h3 style="margin:0">選擇要轉換的骰子</h3>' +
        '<button type="button" class="quiet" data-christmas-use-cancel>關閉</button></div>' +
        '<p class="mini">轉換會消耗所選的 1/2 骰子，並隨機獲得其他骰子。</p>' +
        '<div class="time-crystal-die-options">' + options + '</div>' +
        '<div class="pet-sell-actions"><button type="button" class="quiet" data-christmas-use-cancel>取消</button>' +
        '<button type="button" class="primary" data-christmas-use-confirm ' +
        (!available.some(dice => dice.id === christmasConverterUseSelectedDieId) || christmasConverterBusy ? 'disabled' : '') +
        '>' + (christmasConverterBusy ? '轉換中…' : '確認轉換') + '</button></div></div></div>';
    }

    let resultCard = '';
    if (christmasConverterLastResult) {
      const resultDie = byId(christmasConverterLastResult.result_id);
      const den = Number(christmasConverterLastResult.result_den) || Number(resultDie?.den);
      const label = escapeHTML(christmasConverterLastResult.rarity || '');
      const color = /^#[0-9a-f]{6}$/i.test(christmasConverterLastResult.rarity_color || '')
        ? christmasConverterLastResult.rarity_color : '#9ca3af';
      resultCard = '<div class="card" style="margin-top:10px;text-align:center;padding:14px">' +
        '<h3 style="margin:0 0 6px">恭喜 1/2 轉換成 1/' + Number(den).toLocaleString('en-US') + '</h3>' +
        '<div style="font-weight:900;color:' + color + '">' + label + '</div>' +
        (resultDie ? '<p class="mini" style="margin:7px 0 0">' + (resultDie.icon || '🎲') + ' ' + escapeHTML(resultDie.name) + '</p>' : '') +
        '</div>';
    }

    const heading = owned
      ? '<div class="section-head time-crystal-heading"><h3 style="margin:0">✨ 聖誕骰子轉換器</h3><span class="pill">已合成</span></div>'
      : '<button type="button" class="time-crystal-toggle" data-christmas-converter-toggle aria-expanded="' + christmasConverterExpanded + '">' +
        '<span class="time-crystal-toggle-title">✨ 聖誕骰子轉換器</span>' +
        '<span class="pill">' + (statusReady ? progress + '/5' : '讀取中') + '</span>' +
        '<span class="time-crystal-toggle-chevron">' + (christmasConverterExpanded ? '⌃' : '⌄') + '</span></button>';

    itemWorkshopList.innerHTML +=
      '<div class="recipe weather-converter-card time-crystal-card" style="display:block;padding:12px;margin-top:10px">' +
      heading +
      (owned
        ? '<p class="time-crystal-description">將背包中的 1/2 骰子轉換為其他骰子 使用時會消耗原本的 1/2骰子</p>' +
          useButton + '<p class="mini time-crystal-caption">' + status + ' · 每次使用後冷卻 1 小時。</p>' +
          resultCard + usePicker
        : christmasConverterExpanded
          ? '<p class="time-crystal-description">收集五種聖誕限定骰子，各投入 1 顆即可合成。</p>' +
            '<div class="time-crystal-material-list">' + rows + '</div>' + craftButton +
            '<p class="mini time-crystal-caption">' + status + '</p>' + materialPicker
          : '') +
      '</div>';
  }

  function openChristmasMaterialPicker(slot) {
    const user = getCurrentUser();
    if (!user || !supabaseClient) {
      openAuth();
      toast('請先登入雲端帳號');
      return;
    }
    if (christmasConverterBusy || !christmasConverterSlots.some(item => item.slot === slot)) return;
    if (christmasConverterStatus?.materials?.[slot]) return;
    christmasConverterPickerSlot = slot;
    christmasConverterSelectedDieId = null;
    christmasConverterExpanded = true;
    renderGloves();
  }

  async function depositChristmasMaterial() {
    const user = getCurrentUser();
    if (!user || !supabaseClient) {
      openAuth();
      toast('請先登入雲端帳號');
      return;
    }
    if (christmasConverterBusy || !christmasConverterPickerSlot || !christmasConverterSelectedDieId) return;
    const slot = christmasConverterSlots.find(item => item.slot === christmasConverterPickerSlot);
    const dieId = christmasConverterSelectedDieId;
    if (!slot || slot.id !== dieId || Number(getState().bag?.[dieId]) < 1) {
      toast('背包中沒有可投入的對應骰子，請重新整理背包');
      return;
    }
    christmasConverterBusy = true;
    renderGloves();
    try {
      const flushed = await flushCloudSave();
      if (flushed === false) throw new Error('雲端存檔尚未同步完成，材料尚未投入，請稍後重試');
      if (getCurrentUser()?.id !== user.id) throw new Error('登入帳號已切換，請重新操作');
      const { data, error } = await supabaseClient.rpc('deposit_christmas_dice_converter_material', {
        p_die_id: dieId, p_expected_user_id: user.id
      });
      if (error) throw error;
      if (!data?.ok || !data?.bag || !data?.materials || !data?.updated_at) throw new Error('伺服器未確認材料投入結果');
      if (getCurrentUser()?.id !== user.id) throw new Error('登入帳號已切換，請重新載入存檔');
      if (typeof adoptServerBag !== 'function' || !adoptServerBag(data.bag, data.updated_at)) {
        throw new Error('材料已由伺服器處理，但本機存檔同步基準未能更新，請重新載入遊戲');
      }
      christmasConverterStatus = { ...(christmasConverterStatus || {}), materials: data.materials };
      christmasConverterPickerSlot = null;
      christmasConverterSelectedDieId = null;
      render();
      toast('材料已投入工坊');
    } catch (error) {
      console.error('Christmas Converter material deposit failed', error);
      if (/已投入/.test(error.message || '')) {
        christmasConverterPickerSlot = null;
        christmasConverterSelectedDieId = null;
        await loadChristmasConverterStatus(true);
      }
      toast(error.message || '材料投入失敗，請稍後重試');
    } finally {
      christmasConverterBusy = false;
      renderGloves();
    }
  }

  async function craftChristmasConverter() {
    const user = getCurrentUser();
    if (!user || !supabaseClient) {
      openAuth();
      toast('請先登入雲端帳號');
      return;
    }
    if (christmasConverterBusy) return;
    const materials = christmasConverterStatus?.materials || {};
    if (!christmasConverterSlots.every(item => materials[item.slot] === item.id)) {
      toast('請先投入全部五種聖誕骰子材料');
      return;
    }
    christmasConverterBusy = true;
    renderGloves();
    try {
      if (getCurrentUser()?.id !== user.id) throw new Error('登入帳號已切換，請重新操作');
      const { data, error } = await supabaseClient.rpc('craft_christmas_dice_converter');
      if (error) throw error;
      if (!data?.ok || !data?.owned) throw new Error('伺服器未確認合成結果');
      await loadChristmasConverterStatus(true);
      render();
      toast('合成成功：聖誕骰子轉換器已啟用');
    } catch (error) {
      console.error('Christmas Converter crafting failed', error);
      toast(error.message || '聖誕骰子轉換器合成失敗，請稍後重試');
    } finally {
      christmasConverterBusy = false;
      renderGloves();
    }
  }

  async function useChristmasConverter() {
    const user = getCurrentUser();
    if (!user || !supabaseClient) {
      openAuth();
      toast('請先登入雲端帳號');
      return;
    }
    if (christmasConverterBusy || !christmasConverterUseSelectedDieId) return;
    if (christmasConverterUseSelectedDieId !== 'd1' || Number(getState().bag?.d1) < 1) {
      toast('背包中沒有可轉換的 1/2 骰子');
      return;
    }
    christmasConverterBusy = true;
    renderGloves();
    try {
      const flushed = await flushCloudSave();
      if (flushed === false) throw new Error('雲端存檔尚未同步完成，請稍後重試');
      if (getCurrentUser()?.id !== user.id) throw new Error('登入帳號已切換，請重新操作');
      const { data, error } = await supabaseClient.rpc('use_christmas_dice_converter');
      if (error) throw error;
      if (!data?.ok || !data?.bag || !data?.updated_at || !data?.result_id || !data?.result_den) {
        throw new Error('伺服器未確認轉換結果');
      }
      if (getCurrentUser()?.id !== user.id) throw new Error('登入帳號已切換，請重新載入存檔');
      if (typeof adoptServerBag !== 'function' || !adoptServerBag(data.bag, data.updated_at)) {
        throw new Error('轉換已由伺服器處理，但本機存檔同步基準未能更新，請重新載入遊戲');
      }
      christmasConverterStatus = { ...(christmasConverterStatus || {}), cooldown_until: data.cooldown_until };
      christmasConverterLastResult = data;
      christmasConverterUsePickerOpen = false;
      christmasConverterUseSelectedDieId = null;
      render();
      toast('轉換成功：獲得 1/' + Number(data.result_den).toLocaleString('en-US') + ' 骰子');
    } catch (error) {
      console.error('Christmas Converter use failed', error);
      if (/冷卻中/.test(error.message || '')) await loadChristmasConverterStatus(true);
      toast(error.message || '骰子轉換失敗，請稍後重試');
    } finally {
      christmasConverterBusy = false;
      renderGloves();
    }
  }

  function canCraft(item) {
    const state = getState();
    return item.recipe.every(([id, count]) => (state.bag[id] || 0) >= count);
  }

  function renderGloves() {
    const activeUser = getCurrentUser();
    if (activeUser?.id) {
      if (timeCrystalStatusUserId !== activeUser.id && !timeCrystalStatusLoading && !timeCrystalBusy) void loadTimeCrystalStatus();
      if (christmasConverterStatusUserId !== activeUser.id && !christmasConverterStatusLoading && !christmasConverterBusy) void loadChristmasConverterStatus();
    } else if (timeCrystalStatusUserId || christmasConverterStatusUserId) {
      timeCrystalStatus = null;
      timeCrystalStatusUserId = null;
      timeCrystalPickerSlot = null;
      timeCrystalSelectedDieId = null;
      timeCrystalExpanded = false;
      christmasConverterStatus = null;
      christmasConverterStatusUserId = null;
      christmasConverterExpanded = false;
      christmasConverterPickerSlot = null;
      christmasConverterUsePickerOpen = false;
      christmasConverterLastResult = null;
    }
    const state = getState();
    const equippedGlove = currentGlove();
    documentRef.getElementById('gloveLabel').textContent = equippedGlove.name;
    documentRef.getElementById('equippedName').textContent = equippedGlove.icon + ' ' + equippedGlove.name;
    documentRef.getElementById('equippedDesc').textContent = equippedGlove.desc;
    documentRef.getElementById('gloveLuck').textContent = '+' + equippedGlove.luck + '%';
    documentRef.getElementById('gloveSpeed').textContent = '+' + equippedGlove.speed + '%';
    documentRef.getElementById('gloveOwned').textContent = Object.keys(state.gloves || {}).filter(id => id !== 'g7' && state.gloves[id] > 0).length;

    const converter = G.find(item => item.id === 'g7');
    const itemWorkshopList = documentRef.getElementById('itemWorkshopList');
    if (itemWorkshopList && converter) {
      const owned = Number(state.items?.g7) > 0;
      const enabled = state.equippedItem === 'g7';
      const materials = converter.recipe.map(([diceId, count]) => {
        const dice = byId(diceId);
        const have = Number(state.bag[diceId]) || 0;
        const enough = have >= count;
        const odds = dice?.den ? '（1/' + Number(dice.den).toLocaleString('en-US') + '）' : '';
        return '<p style="color:' + (enough ? '#65e6b2' : '#ff829d') + '">' +
          (enough ? '✓' : '缺少') + ' ' + (dice?.icon || '🎲') + ' ' + (dice?.name || diceId) +
          ' ' + odds + ' ×' + count + '：持有 ' + format(have) + '</p>';
      }).join('');
      const action = enabled ? '已啟用' : owned ? '啟用' : '合成';
      const disabled = enabled || (!owned && !canCraft(converter));
      const left = Math.max(0, 60 * 60 * 1000 - (Date.now() - (Number(state.weatherConvertAt) || 0)));
      const cooldownText = !enabled ? '先啟用天氣轉換器，即可每小時使用一次。'
        : left > 0 ? '⏳ 天氣轉換冷卻中 · ' + String(Math.floor(left / 3600000)).padStart(2, '0') + ':' +
          String(Math.floor(left % 3600000 / 60000)).padStart(2, '0') + ':' +
          String(Math.floor(left % 60000 / 1000)).padStart(2, '0')
        : '天氣轉換已就緒';
      const controls = owned
        ? (enabled
            ? '<button class="primary" id="weatherConvertBtn" type="button" style="width:100%;min-height:38px" ' + (left > 0 ? 'disabled' : '') + '>🌦️ 轉換天氣</button>'
            : '<button type="button" style="width:100%;min-height:36px" data-craft="g7">啟用天氣轉換器</button>') +
          '<p class="mini" id="weatherConvertCooldown" style="margin:6px 0 0">' + cooldownText + '</p>'
        : materials + '<button type="button" ' + (disabled ? 'disabled' : '') + ' data-craft="g7">' + action + '</button>';
      itemWorkshopList.innerHTML = '<div class="recipe weather-converter-card" style="display:block;padding:12px">' +
        '<h3 style="margin:0 0 6px">' + converter.icon + ' 天氣轉換器' + (enabled ? '（已啟用）' : owned ? '（已持有）' : '') + '</h3>' +
        '<p style="margin:0 0 8px">全伺服器隨機召喚雨、雪或打雷；每小時可使用一次。不提供運氣或擲骰速度加成。</p>' +
        controls + '</div>';
    }
    if (itemWorkshopList) {
      renderTimeCrystalCard(itemWorkshopList);
      renderChristmasConverterCard(itemWorkshopList);
    }

    const recipeList = documentRef.getElementById('recipeList');
    if (recipeList) {
      recipeList.innerHTML = G.filter(item => item.id !== 'g0' && item.id !== 'g7')
        .sort((a, b) => (a.price ?? Number.MAX_SAFE_INTEGER) - (b.price ?? Number.MAX_SAFE_INTEGER))
        .map(item => {
          const owned = !!state.gloves[item.id];
          const equipped = state.equipped === item.id;
          const action = owned ? (equipped ? '已裝備' : '裝備') : '購買';
          const disabled = glovePurchaseBusy || (owned ? equipped : Number(state.coins) < item.price);
          return '<div class="recipe"><div style="flex:1;min-width:0"><h3>' + item.icon + ' ' + item.name +
            (equipped ? '（已裝備）' : owned ? '（已持有）' : '') +
            '</h3><p>運氣 +' + item.luck + '% · 速度 +' + item.speed +
            '%</p><p style="color:#ffd27a;font-weight:800">價格：' + formatWalletScientific(item.price) +
            '</p>' + (!owned && Number(state.coins) < item.price ? '<p style="color:#ff829d">金幣不足</p>' : '') +
            '</div><button ' + (disabled ? 'disabled' : '') + ' data-glove-action="' + item.id + '">' +
            action + '</button></div>';
        }).join('');
    }
  }
  async function purchaseGlove(id) {
    const state = getState();
    if (glovePurchaseBusy) return;
    const item = G.find(entry => entry.id === id && entry.price > 0);
    if (!item) return;
    const user = getCurrentUser();
    if (!user || !supabaseClient) {
      openAuth();
      toast('請先登入雲端帳號');
      return;
    }
    if (state.gloves[id]) {
      state.equipped = id;
      save();
      render();
      toast('已裝備 ' + item.name + '（同時只能裝備一副手套）');
      return;
    }
    const price = Number(item.price);
    if (!Number.isSafeInteger(price) || price <= 0) {
      toast('商品價格資料錯誤，請重新整理');
      return;
    }
    if (!Number.isFinite(Number(state.coins)) || Number(state.coins) < price) {
      toast('金幣不足，無法購買 ' + item.name);
      return;
    }
    if (!confirmAction(`確定花費 ${formatWalletScientific(price)} 購買 ${item.name}？\n購買後永久持有，可隨時切換裝備。`)) return;

    glovePurchaseBusy = true;
    renderGloves();
    const oldCoins = Number(state.coins) || 0;
    const oldGloves = { ...state.gloves };
    const oldEquipped = state.equipped;
    let purchaseCommitted = false;
    try {
      const flushed = await flushCloudSave();
      if (flushed !== true) throw new Error('雲端存檔尚未同步完成，尚未扣款，請稍後重試');
      if (getCurrentUser()?.id !== user.id) throw new Error('登入狀態已切換，請重新操作');
      if (state.gloves[id]) throw new Error('這副手套已經購買，請重新整理');
      if (Number(state.coins) < price) throw new Error('目前金幣不足，請重新整理後再試');

      const { data, error } = await supabaseClient.rpc('purchase_glove', { p_glove_id: id });
      if (error) throw error;
      if (!data?.ok || !data.save_data || !data.updated_at) {
        throw new Error('伺服器未回傳完整購買存檔版本');
      }
      purchaseCommitted = true;
      if (getCurrentUser()?.id !== user.id) throw new Error('購買已完成，但登入帳號已切換，請重新登入確認');

      if (adoptServerRoll(data.save_data, data.updated_at) !== true) {
        state.coins = Number(data.coins);
        state.gloves = data.gloves || { ...(state.gloves || {}), [id]: 1 };
        state.equipped = data.equipped || id;
        const reconciled = await flushCloudSave();
        if (reconciled !== true) throw new Error('購買已完成，但雲端快照尚未同步，請重新整理確認');
      }

      if ((id === 'g5' || id === 'g6') && Number(state.gloves[id]) > 0) {
        const achievementId = id === 'g5' ? 'craftVoid' : 'craftUniverse';
        const achievementName = id === 'g5' ? '鑽石' : '糖果';
        const reward = id === 'g5'
          ? { type: 'potion', id: 'speed1', amount: 1 }
          : { type: 'potion', id: 'speed2', amount: 2 };
        const description = '購買' + achievementName + '手套';
        state.achievements = state.achievements || {};
        if (!state.achievements[achievementId]) {
          const achievement = {
            name: achievementName,
            desc: description,
            reward: rewardText(reward),
            rewardGiven: false,
            unlockedAt: new Date().toISOString()
          };
          state.achievements[achievementId] = achievement;
          grantAchievementReward(reward);
          achievement.rewardGiven = true;
          showAchievementPopup({ ...achievement, reward: achievement.reward });
        }
      }

      try { save(); } catch (saveError) {
        console.warn('Glove purchase committed but save scheduling failed', saveError);
      }
      if (typeof logCraft === 'function') logCraft('glove', id, item.name);
      toast('購買成功！已裝備 ' + item.name);
      render();
    } catch (error) {
      if (!purchaseCommitted) {
        state.coins = oldCoins;
        state.gloves = oldGloves;
        state.equipped = oldEquipped;
        save();
      } else {
        console.error('Glove purchase committed; local reconciliation needs refresh', error);
        try { await flushCloudSave(); } catch (syncError) {
          console.warn('Glove purchase committed but follow-up sync failed', syncError);
        }
      }
      render();
      console.error('Glove purchase failed', error);
      toast(purchaseCommitted
        ? '購買已由伺服器完成，畫面同步稍有延遲，請重新整理確認'
        : '購買未完成，金幣已恢復：' + (error.message || '請稍後重試'));
    } finally {
      glovePurchaseBusy = false;
      renderGloves();
    }
  }

  async function craft(id) {
    const state = getState();
    const item = glove(id);
    const user = getCurrentUser();

    if (id === 'g7' && state.items?.g7) {
      if (user) {
        if (!supabaseClient) { toast('雲端道具服務暫時無法使用'); return; }
        try {
          const flushed = await flushCloudSave();
          if (flushed !== true) throw new Error('雲端存檔尚未同步完成，請稍後重試');
          const { data, error } = await supabaseClient.rpc('equip_player_item', { p_item_id: 'g7' });
          if (error) throw error;
          if (!data?.ok || !data.save_data || !data.updated_at
            || adoptServerRoll(data.save_data, data.updated_at) !== true) {
            throw new Error('伺服器未確認道具裝備結果');
          }
        } catch (error) {
          console.error('Weather Converter equipment failed', error);
          toast('啟用失敗：' + (error.message || '請稍後重試'));
          return;
        }
      } else {
        state.equippedItem = 'g7';
        save();
      }
      render();
      toast('已啟用天氣轉換器');
      return;
    }

    if (state.gloves[id]) {
      state.equipped = id;
      save();
      render();
      toast(id === 'g7' ? '已啟用天氣轉換器' : '已裝備' + item.name + '（同時只能裝備一副手套）');
      return;
    }
    if (!item.recipe?.length || !canCraft(item)) {
      toast('材料不足');
      return;
    }

    if (user && id === 'g7') {
      if (!supabaseClient) { toast('雲端合成服務暫時無法使用'); return; }
      try {
        const flushed = await flushCloudSave();
        if (flushed !== true) throw new Error('雲端存檔尚未同步完成，尚未消耗材料，請稍後重試');
        const { data, error } = await supabaseClient.rpc('craft_weather_converter');
        if (error) throw error;
        if (!data?.ok || !data.save_data || !data.updated_at
          || adoptServerRoll(data.save_data, data.updated_at) !== true) {
          throw new Error('伺服器未確認合成結果');
        }
        checkAchievements();
        if (typeof logCraft === 'function') logCraft('glove', id, item.name);
        render();
        toast('合成成功！天氣轉換器已放入道具欄，請按「啟用」');
      } catch (error) {
        console.error('Weather Converter crafting failed', error);
        toast('合成失敗：' + (error.message || '請稍後重試'));
      }
      return;
    }

    item.recipe.forEach(([diceId, count]) => {
      state.bag[diceId] = (Number(state.bag[diceId]) || 0) - count;
      if (state.bag[diceId] <= 0) delete state.bag[diceId];
    });
    if (id === 'g7') {
      state.items = state.items || {};
      state.items.g7 = 1;
    } else {
      state.gloves[id] = 1;
      state.equipped = id;
    }
    state.quest.craft++;
    checkAchievements();
    save();
    if (user) logCraft('glove', id, item.name);
    render();
    toast(id === 'g7' ? '合成成功！天氣轉換器已放入道具欄，請按「啟用」' : '合成成功並裝備：' + item.name);
  }

  async function craftTimeCrystal() {
    const user = getCurrentUser();
    if (!user || !supabaseClient) {
      openAuth();
      toast('請先登入雲端帳號');
      return;
    }
    if (timeCrystalBusy) return;
    const materials = timeCrystalStatus?.materials || {};
    if (!materials.time || !materials.void || !materials.glitch) {
      toast('請先投入全部三種材料');
      return;
    }
    timeCrystalBusy = true;
    renderGloves();
    try {
      if (getCurrentUser()?.id !== user.id) throw new Error('登入帳號已切換，請重新操作');
      const { data, error } = await supabaseClient.rpc('craft_time_crystal');
      if (error) throw error;
      if (!data?.ok || !data?.owned) throw new Error('伺服器未確認合成結果');
      await loadTimeCrystalStatus(true);
      render();
      toast('合成成功：時序結晶已放入道具工坊');
    } catch (error) {
      console.error('Time Crystal crafting failed', error);
      toast(error.message || '時序結晶合成失敗，請稍後重試');
    } finally {
      timeCrystalBusy = false;
      renderGloves();
    }
  }

  async function activateTimeCrystal() {
    const user = getCurrentUser();
    if (!user || !supabaseClient) {
      openAuth();
      toast('請先登入雲端帳號');
      return;
    }
    if (timeCrystalBusy) return;
    timeCrystalBusy = true;
    renderGloves();
    try {
      const { data, error } = await supabaseClient.rpc('activate_time_crystal');
      if (error) throw error;
      if (!data?.ok || !data?.pending) throw new Error('伺服器未確認時序結晶效果');
      getState().timeCrystalPending = true;
      await loadTimeCrystalStatus(true);
      render();
      toast('時序結晶已啟用：下一次玩家召喚天氣延長 20%');
    } catch (error) {
      console.error('Time Crystal activation failed', error);
      toast(error.message || '時序結晶啟用失敗，請稍後再試');
    } finally {
      timeCrystalBusy = false;
      renderGloves();
    }
  }

  let gloveUISetup = false;
  function setupGloveUI() {
    if (gloveUISetup) return false;
    gloveUISetup = true;
    // Capture-phase delegation ensures modal actions are handled even if an inner
    // component stops bubbling before the document's normal click phase.
    documentRef.addEventListener('click', event => {
      const rawTarget = event.target;
      const target = rawTarget?.nodeType === 1 ? rawTarget : rawTarget?.parentElement;
      if (!target?.closest) return;
      const purchaseButton = target.closest('[data-glove-action]');
      const craftGloveButton = target.closest('[data-craft]');
      const craftTimeCrystalButton = target.closest('[data-craft-time-crystal]');
      const useTimeCrystalButton = target.closest('[data-use-time-crystal]');
      const refreshTimeCrystalButton = target.closest('[data-refresh-time-crystal]');
      const toggleTimeCrystalButton = target.closest('[data-time-crystal-toggle]');
      const addTimeCrystalButton = target.closest('[data-time-crystal-add]');
      const selectTimeCrystalDieButton = target.closest('[data-time-crystal-select]');
      const confirmTimeCrystalButton = target.closest('[data-time-crystal-confirm]');
      const cancelTimeCrystalButton = target.closest('[data-time-crystal-cancel]');
      const christmasToggle = target.closest('[data-christmas-converter-toggle]');
      const christmasAdd = target.closest('[data-christmas-material-add]');
      const christmasMaterialSelect = target.closest('[data-christmas-material-select]');
      const christmasMaterialConfirm = target.closest('[data-christmas-material-confirm]');
      const christmasMaterialCancel = target.closest('[data-christmas-material-cancel]');
      const christmasCraft = target.closest('[data-craft-christmas-converter]');
      const christmasUseOpen = target.closest('[data-christmas-use-open]');
      const christmasUseSelect = target.closest('[data-christmas-use-select]');
      const christmasUseConfirm = target.closest('[data-christmas-use-confirm]');
      const christmasUseCancel = target.closest('[data-christmas-use-cancel]');
      if (purchaseButton) purchaseGlove(purchaseButton.dataset.gloveAction);
      if (craftGloveButton) craft(craftGloveButton.dataset.craft);
      if (craftTimeCrystalButton) craftTimeCrystal();
      if (useTimeCrystalButton) activateTimeCrystal();
      if (refreshTimeCrystalButton) loadTimeCrystalStatus(true).then(renderGloves);
      if (toggleTimeCrystalButton) {
        timeCrystalExpanded = !timeCrystalExpanded;
        renderGloves();
      }
      if (addTimeCrystalButton) openTimeCrystalMaterialPicker(addTimeCrystalButton.dataset.timeCrystalAdd);
      if (selectTimeCrystalDieButton) {
        timeCrystalSelectedDieId = selectTimeCrystalDieButton.dataset.timeCrystalSelect;
        renderGloves();
      }
      if (confirmTimeCrystalButton) {
        event.preventDefault?.();
        return depositTimeCrystalMaterial();
      }
      if (cancelTimeCrystalButton) {
        timeCrystalPickerSlot = null;
        timeCrystalSelectedDieId = null;
        renderGloves();
      }
      if (christmasToggle) {
        christmasConverterExpanded = !christmasConverterExpanded;
        renderGloves();
      }
      if (christmasAdd) openChristmasMaterialPicker(christmasAdd.dataset.christmasMaterialAdd);
      if (christmasMaterialSelect) {
        christmasConverterSelectedDieId = christmasMaterialSelect.dataset.christmasMaterialSelect;
        renderGloves();
      }
      if (christmasMaterialConfirm) {
        event.preventDefault?.();
        return depositChristmasMaterial();
      }
      if (christmasMaterialCancel) {
        christmasConverterPickerSlot = null;
        christmasConverterSelectedDieId = null;
        renderGloves();
      }
      if (christmasCraft) craftChristmasConverter();
      if (christmasUseOpen) {
        christmasConverterUsePickerOpen = true;
        christmasConverterUseSelectedDieId = null;
        renderGloves();
      }
      if (christmasUseSelect) {
        christmasConverterUseSelectedDieId = christmasUseSelect.dataset.christmasUseSelect;
        renderGloves();
      }
      if (christmasUseConfirm) {
        event.preventDefault?.();
        return useChristmasConverter();
      }
      if (christmasUseCancel) {
        christmasConverterUsePickerOpen = false;
        christmasConverterUseSelectedDieId = null;
        renderGloves();
      }
      const equipButton = target.closest('[data-equip]');
      if (equipButton) {
        const state = getState();
        state.equipped = equipButton.dataset.equip;
        save();
        render();
        toast('已裝備' + glove(state.equipped).name);
      }
    }, true);
    if (timerManager?.setInterval && !timeCrystalTicker) {
      timeCrystalTicker = timerManager.setInterval(() => {
        if (getCurrentUser()?.id && (
          (timeCrystalStatusUserId === getCurrentUser()?.id && timeCrystalStatus?.owned) ||
          (christmasConverterStatusUserId === getCurrentUser()?.id && christmasConverterStatus?.owned)
        )) renderGloves();
      }, 1000, 'time-crystal-ui');
    }
    return true;
  }

  return {
    canCraft, renderGloves, purchaseGlove, craft,
    craftTimeCrystal, depositTimeCrystalMaterial, activateTimeCrystal, loadTimeCrystalStatus,
    loadChristmasConverterStatus, depositChristmasMaterial, craftChristmasConverter, useChristmasConverter,
    setupGloveUI
  };
}
