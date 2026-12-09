/** Pet selling and pet auto-sale modal interactions. */
const PET_SELL_RARITY_ORDER = { common: 0, rare: 1, legendary: 2, mythic: 3, secret: 4 };
const MAX_PETS_PER_SALE = 20;

export function getPetSellMutationTags(item, PET_MUTATIONS = {}) {
  if (!item || typeof item !== 'object') return [];
  const tags = [];
  const seen = new Set();
  const add = (key, label, className) => {
    if (!label || seen.has(key)) return;
    seen.add(key);
    tags.push({ label, className });
  };
  const variants = {
    golden: ['黃金', 'pet-mutation-golden'],
    diamond: ['鑽石', 'pet-mutation-diamond'],
    rainbow: ['彩虹', 'pet-mutation-rainbow']
  };
  const appearance = Array.isArray(item.variants) ? item.variants : (Array.isArray(item.variant) ? item.variant : [item.variant]);
  for (const value of appearance) {
    const style = variants[value];
    if (style) add('variant:' + value, style[0], style[1]);
  }
  const mutations = Array.isArray(item.mutations) ? item.mutations : (Array.isArray(item.mutation) ? item.mutation : [item.mutation]);
  for (const key of mutations) {
    const label = PET_MUTATIONS[key]?.name?.replace(/變異$/, '');
    if (label) add('weather:' + key, label, 'pet-mutation-weather-' + key);
  }
  return tags;
}

export function sortPetSellItems(items, { mode = 'rarity-asc', petById, petIncomePerSecond = () => 0 } = {}) {
  const income = item => Number(petIncomePerSecond(item)) || 0;
  return [...(Array.isArray(items) ? items : [])].sort((a, b) => {
    const rarityA = PET_SELL_RARITY_ORDER[petById(a?.id)?.rarity] ?? 0;
    const rarityB = PET_SELL_RARITY_ORDER[petById(b?.id)?.rarity] ?? 0;
    const nameA = petById(a?.id)?.name || '';
    const nameB = petById(b?.id)?.name || '';
    const nameOrder = nameA.localeCompare(nameB, 'zh-Hant') || String(a?.uid || '').localeCompare(String(b?.uid || ''));
    if (mode === 'income-desc') return income(b) - income(a) || rarityB - rarityA || nameOrder;
    if (mode === 'income-asc') return income(a) - income(b) || rarityA - rarityB || nameOrder;
    const direction = mode === 'rarity-desc' ? -1 : 1;
    return direction * (rarityA - rarityB) || nameOrder;
  });
}

export function setupPetSellingUI({
  getState,
  petById,
  petRarity,
  petArt,
  escapeHTML,
  PET_MUTATIONS = {},
  petIncomePerSecond = () => 0,
  save,
  flushCloudSave = async () => true,
  toast,
  render,
  renderPetsPage,
  coinEarningMultiplier,
  supabaseClient,
  getCurrentUser,
  adoptServerRoll = () => false,
  refreshCloudSave = async () => {}
}) {
  const ready = callback => {
    if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', callback, { once: true });
    else callback();
  };

  ready(() => {
    const $ = id => document.getElementById(id);
    const values = { common: 100, rare: 1000, legendary: 10000, mythic: 50000, secret: 100000 };
    let selling = false;
    let sortMode = 'rarity-asc';

    const listPets = () => {
      const pets = getState().pets;
      return Array.isArray(pets) ? pets.filter(item => item?.locked !== true) : [];
    };
    const rarityOf = item => petById(item && item.id)?.rarity || 'common';

    function updateSummary() {
      const summary = $('petSellSummary');
      const confirmButton = $('petSellConfirmBtn');
      if (!summary) return;
      const ids = [...document.querySelectorAll('#petSellChoices .pet-sell-check:checked')].map(input => input.value);
      let total = 0;
      for (const uid of ids) {
        const item = listPets().find(pet => String(pet.uid) === uid);
        if (item) total += values[rarityOf(item)] || 100;
      }
      const limitHint = ids.length > MAX_PETS_PER_SALE ? '（單次上限 ' + MAX_PETS_PER_SALE + ' 隻，請減少選取）' : '';
      summary.textContent = '已選擇 ' + ids.length + ' 隻寵物，合計可獲得 ' + total.toLocaleString('en-US') + '$。' + limitHint;
      if (confirmButton) confirmButton.disabled = selling || ids.length === 0 || ids.length > MAX_PETS_PER_SALE;
    }

    function renderChoices() {
      const list = $('petSellChoices');
      if (!list) return;
      const selected = new Set([...document.querySelectorAll('#petSellChoices .pet-sell-check:checked')].map(input => input.value));
      const pets = sortPetSellItems(listPets(), { mode: sortMode, petById, petIncomePerSecond });
      const sortSelect = $('petSellSortMode');
      if (sortSelect && sortSelect.value !== sortMode) sortSelect.value = sortMode;
      list.innerHTML = pets.map(item => {
        const pet = petById(item && item.id);
        if (!pet) return '';
        const rarity = rarityOf(item);
        const price = values[rarity] || 100;
        const income = Math.max(0, Number(petIncomePerSecond(item)) || 0);
        const mutationTags = getPetSellMutationTags(item, PET_MUTATIONS);
        const mutationMarkup = mutationTags.length
          ? '<span class="pet-sell-mutations">' + mutationTags.map(tag =>
              '<span class="pet-mutation-tag ' + tag.className + '">' + escapeHTML(tag.label) + '</span>'
            ).join('') + '</span>'
          : '';
        return '<label class="pet-sell-choice"><input type="checkbox" class="pet-sell-check" value="' + escapeHTML(item.uid) + '"' + (selected.has(String(item.uid)) ? ' checked' : '') + '>' +
          '<span class="pet-sell-choice-art">' + petArt(pet, true) + '</span>' +
          '<span class="pet-sell-choice-info"><b class="' + petRarity(rarity).cls + '">' + escapeHTML(pet.name) + '</b>' +
          '<small>' + petRarity(rarity).name + ' · 出售可得 ' + price.toLocaleString('en-US') + '$</small>' +
          '<small>每秒收益 ' + income.toLocaleString('en-US') + '$/秒</small>' + mutationMarkup + '</span></label>';
      }).join('') || '<div class="empty">目前沒有可出售的寵物。</div>';
      updateSummary();
    }

    function open() {
      // A closed modal must never carry old checked pets into a new sale.
      document.querySelectorAll('#petSellChoices .pet-sell-check').forEach(input => { input.checked = false; });
      const modal = $('petSellModal');
      if (!modal) return;
      renderChoices();
      modal.hidden = false;
      modal.style.display = 'flex';
      document.body.classList.add('pet-sell-open');
    }

    function close() {
      const modal = $('petSellModal');
      if (modal) {
        modal.hidden = true;
        modal.style.display = 'none';
      }
      const autoModal = $('petAutoSellModal');
      if (autoModal) {
        autoModal.hidden = true;
        autoModal.style.display = 'none';
      }
      document.body.classList.remove('pet-sell-open');
    }

    // Capture click ensures this working handler wins over any stale listener registered earlier.
    document.addEventListener('click', async event => {
      const target = event.target;
      if (target.closest('#petSellBtn')) {
        event.preventDefault();
        event.stopImmediatePropagation();
        open();
        return;
      }
      if (target.closest('#petAutoSellBtn')) {
        event.preventDefault();
        event.stopImmediatePropagation();
        const S = getState();
        const modal = $('petAutoSellModal');
        S.petAutoSellRarities = S.petAutoSellRarities || {};
        document.querySelectorAll('[data-auto-pet-rarity]').forEach(input => {
          input.checked = !!S.petAutoSellRarities[input.dataset.autoPetRarity];
        });
        modal.hidden = false;
        modal.style.display = 'flex';
        return;
      }
      if (target.closest('#petAutoSellClose')) {
        event.preventDefault();
        event.stopImmediatePropagation();
        $('petAutoSellModal').hidden = true;
        $('petAutoSellModal').style.display = 'none';
        return;
      }
      if (target.closest('#petAutoSellSave')) {
        event.preventDefault();
        event.stopImmediatePropagation();
        const S = getState();
        S.petAutoSellRarities = {};
        document.querySelectorAll('[data-auto-pet-rarity]').forEach(input => {
          S.petAutoSellRarities[input.dataset.autoPetRarity] = input.checked;
        });
        save();
        $('petAutoSellModal').hidden = true;
        $('petAutoSellModal').style.display = 'none';
        toast('自動出售設定已保存');
        return;
      }
      if (target.closest('#petSellCancelBtn') || target.closest('#petSellCancelBtnBottom')) {
        event.preventDefault();
        event.stopImmediatePropagation();
        close();
        return;
      }
      if (target.closest('#petSellSelectAllBtn')) {
        event.preventDefault();
        event.stopImmediatePropagation();
        const choices = [...document.querySelectorAll('#petSellChoices .pet-sell-check')];
        choices.forEach((input, index) => { input.checked = index < MAX_PETS_PER_SALE; });
        updateSummary();
        if (choices.length > MAX_PETS_PER_SALE) toast('單次最多出售 ' + MAX_PETS_PER_SALE + ' 隻，已先選取前 ' + MAX_PETS_PER_SALE + ' 隻；其餘寵物請分批出售。');
        return;
      }
      if (target.closest('#petSellClearBtn')) {
        event.preventDefault();
        event.stopImmediatePropagation();
        document.querySelectorAll('#petSellChoices .pet-sell-check').forEach(input => input.checked = false);
        updateSummary();
        return;
      }
      if (target.closest('#petSellConfirmBtn')) {
        event.preventDefault();
        event.stopImmediatePropagation();
        if (selling) return;
        const selectedValues = [...document.querySelectorAll('#petSellChoices .pet-sell-check:checked')].map(input => String(input.value));
        const ids = [...new Set(selectedValues)];
        if (!ids.length) {
          toast('請先選擇要出售的寵物');
          return;
        }
        if (ids.length !== selectedValues.length) {
          toast('寵物識別資料重複，已取消出售；背包沒有變更。');
          return;
        }
        if (ids.length > MAX_PETS_PER_SALE) {
          toast('單次最多出售 ' + MAX_PETS_PER_SALE + ' 隻寵物，請分批出售。');
          return;
        }
        const chosen = listPets().filter(item => ids.includes(String(item.uid)) && item?.locked !== true);
        if (chosen.length !== ids.length) {
          toast('背包資料不一致，已取消出售；寵物沒有被刪除。');
          return;
        }
        let previewTotal = 0;
        chosen.forEach(item => previewTotal += values[rarityOf(item)] || 100);
        if (!chosen.length) return;
        if (!window.confirm('確定出售選取的 ' + chosen.length + ' 隻寵物，基本售價共 ' +
          previewTotal.toLocaleString('en-US') + '$？實際收益會依目前有效的金錢倍率計算，此操作無法復原。')) return;

        selling = true;
        updateSummary();
        let S = getState();
        try {
          let soldCount = 0;
          let total = 0;
          if (getCurrentUser?.()) {
            if (!supabaseClient) throw new Error('雲端交易服務暫時無法使用，請稍後重試');
            // Flush the latest local preferences before the authoritative sale transaction.
            // Never call the sale RPC against an unconfirmed/stale cloud snapshot.
            const synced = await flushCloudSave();
            if (synced !== true) throw new Error('雲端存檔尚未同步完成，未出售任何寵物；請稍後重試。');
            // A successful delta flush does not prove that this tab's pet list is
            // still current: another device or an earlier merge may have changed it.
            // Reload the server snapshot without merging the local pet UID delta back in.
            await refreshCloudSave({ authoritative: true });
            S = getState();
            const latestPets = listPets();
            const latestChosen = latestPets.filter(item => ids.includes(String(item.uid)) && item?.locked !== true);
            if (latestChosen.length !== ids.length) {
              await refreshCloudSave({ authoritative: true });
              render();
              renderPetsPage();
              document.querySelectorAll('#petSellChoices .pet-sell-check').forEach(input => { input.checked = false; });
              renderChoices();
              throw new Error('雲端背包已重新同步，這次沒有出售任何寵物；請重新選擇。');
            }

            const { data, error } = await supabaseClient.rpc('sell_owned_pets', { p_pet_uids: ids });
            if (error) throw error;
            const result = Array.isArray(data) ? data[0] : data;
            if (!result || result.success !== true) throw new Error('伺服器未確認出售結果');
            soldCount = Math.max(0, Number(result.sold_count) || 0);
            total = Math.max(0, Number(result.coins_added) || 0);
            if (soldCount === 0) {
              throw new Error('伺服器沒有找到選取的寵物，未出售任何寵物；你的背包資料已保留。');
            }
            if (!result.save_data || !result.updated_at
              || adoptServerRoll(result.save_data, result.updated_at) !== true) {
              throw new Error('寵物已由伺服器處理，但本機存檔版本尚未更新，請重新整理確認。');
            }
          } else {
            // Offline play remains local-only; signed-in accounts must use the server transaction.
            S.pets = listPets().filter(item => !ids.includes(String(item.uid)));
            S.equippedPetUids = (S.equippedPetUids || []).filter(uid => !ids.includes(String(uid)));
            total = Math.floor(previewTotal * coinEarningMultiplier());
            S.coins = (Number(S.coins) || 0) + total;
            soldCount = chosen.length;
          }

          save();
          close();
          render();
          renderPetsPage();
          if (soldCount > 0) toast('已出售 ' + soldCount + ' 隻寵物，獲得 +' + total.toLocaleString('en-US') + '$');
          else toast('選取的寵物已不在雲端清單中，已同步最新資料。');
        } catch (error) {
          console.error('Pet sale failed', error);
          if (String(error?.code || '') === 'P0002') {
            try {
              // The server rejects the whole transaction when any selected UID is stale or ambiguous.
              // Refresh the authoritative inventory before allowing another attempt.
              await refreshCloudSave();
              render();
              renderPetsPage();
              document.querySelectorAll('#petSellChoices .pet-sell-check').forEach(input => { input.checked = false; });
              renderChoices();
              toast('雲端背包已重新同步；沒有出售任何寵物，請重新選擇。');
            } catch (refreshError) {
              console.error('Pet inventory refresh after sale conflict failed', refreshError);
              toast('出售未執行，且雲端背包同步失敗；請重新整理後再試。');
            }
          } else {
            toast(error?.message || '寵物出售失敗，請稍後重試');
          }
        } finally {
          selling = false;
          updateSummary();
        }
        return;
      }
      if (target.id === 'petSellModal') close();
    }, true);

    document.addEventListener('change', event => {
      if (event.target.matches('#petSellChoices .pet-sell-check')) updateSummary();
      if (event.target.matches('#petSellSortMode')) {
        sortMode = event.target.value;
        renderChoices();
      }
    }, true);

    const modal = $('petSellModal');
    if (modal) {
      modal.hidden = true;
      modal.style.display = 'none';
    }
    const autoModal = $('petAutoSellModal');
    if (autoModal) {
      autoModal.hidden = true;
      autoModal.style.display = 'none';
    }
  });
}
