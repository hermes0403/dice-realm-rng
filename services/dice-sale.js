function createRequestId() {
  if (globalThis.crypto?.randomUUID) return globalThis.crypto.randomUUID();
  return 'xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx'.replace(/[xy]/g, token => {
    const value = Math.floor(Math.random() * 16);
    return (token === 'x' ? value : (value & 0x3) | 0x8).toString(16);
  });
}

export function normalizeDiceSaleCounts(value) {
  if (!value || typeof value !== 'object' || Array.isArray(value)) {
    throw new Error('出售清單格式錯誤');
  }
  const entries = Object.entries(value).sort(([left], [right]) => left.localeCompare(right));
  if (entries.length < 1 || entries.length > 100) throw new Error('出售清單格式錯誤');
  const normalized = {};
  let total = 0;
  for (const [id, rawAmount] of entries) {
    if (!/^[A-Za-z0-9_-]{1,32}$/.test(id)) throw new Error('骰子識別碼錯誤');
    const amount = Number(rawAmount);
    if (!Number.isSafeInteger(amount) || amount < 1 || amount > 200) {
      throw new Error('出售數量必須是有效整數');
    }
    total += amount;
    if (total > 200) throw new Error('單次最多出售 200 顆骰子');
    normalized[id] = amount;
  }
  return normalized;
}

function sameCounts(left, right) {
  try {
    return JSON.stringify(normalizeDiceSaleCounts(left)) === JSON.stringify(normalizeDiceSaleCounts(right));
  } catch {
    return false;
  }
}

function isDefinitiveSaleError(error) {
  return ['22023', '42501', 'P0002', '55000', '22003', '23514'].includes(String(error?.code || ''));
}

/** Client adapter for the server-authoritative, idempotent dice-sale transaction. */
export function createDiceSaleService({
  KEY,
  supabaseClient,
  getCurrentUser,
  getDeviceLockId,
  ensureDeviceLock,
  flushCloudSave,
  adoptServerSale,
  localStorageRef = globalThis.localStorage,
  randomUUID = createRequestId,
  onProgress = () => {}
}) {
  const storage = localStorageRef;

  function pendingKey(userId) {
    return String(KEY || 'dice-realm') + '_pending_dice_sale_' + String(userId);
  }

  function readPending(userId) {
    const key = pendingKey(userId);
    try {
      const value = JSON.parse(storage?.getItem(key) || 'null');
      if (!value || typeof value !== 'object'
        || !/^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(String(value.request_id || ''))
        || typeof value.device_id !== 'string'
        || !value.device_id
        || !sameCounts(value.dice_counts, value.dice_counts)) {
        storage?.removeItem(key);
        return null;
      }
      return {
        request_id: value.request_id,
        device_id: value.device_id,
        dice_counts: normalizeDiceSaleCounts(value.dice_counts)
      };
    } catch {
      try { storage?.removeItem(key); } catch {}
      return null;
    }
  }

  function writePending(userId, pending) {
    storage?.setItem(pendingKey(userId), JSON.stringify(pending));
  }

  function clearPending(userId) {
    storage?.removeItem(pendingKey(userId));
  }

  async function submitPending(userId, pending) {
    if (getCurrentUser()?.id !== userId) throw new Error('帳號已切換，請重新確認出售結果');
    onProgress('確認出售…');
    const { data, error } = await supabaseClient.rpc('sell_owned_dice', {
      p_request_id: pending.request_id,
      p_device_id: pending.device_id,
      p_dice_counts: pending.dice_counts
    });
    if (error) {
      if (isDefinitiveSaleError(error)) clearPending(userId);
      const normalizedError = new Error(String(error?.message || error?.details || error?.hint || 'Dice sale request failed'));
      if (error?.code) normalizedError.code = error.code;
      if (error?.status) normalizedError.status = error.status;
      throw normalizedError;
    }
    const sale = Array.isArray(data) ? data[0] : data;
    if (!sale?.success || !sale.save_data || !sale.updated_at) {
      throw new Error('伺服器沒有確認出售結果，請重試相同操作');
    }
    if (getCurrentUser()?.id !== userId) throw new Error('帳號已切換，請重新確認出售結果');
    onProgress('更新背包…');
    if (await adoptServerSale(sale.save_data, sale.updated_at) !== true) {
      throw new Error('出售結果已由伺服器處理，但畫面尚未同步；請重試以核對雲端結果');
    }
    clearPending(userId);
    return sale;
  }

  async function sellDice(requestedCounts) {
    const counts = normalizeDiceSaleCounts(requestedCounts);
    const user = getCurrentUser();
    if (!user || !supabaseClient) throw new Error('請先登入帳號');

    // Resolve an ambiguous previous response with the exact same request ID and
    // payload before allowing a new sale. The server returns its latest snapshot.
    onProgress('核對上一筆…');
    const pending = readPending(user.id);
    if (pending) {
      const previous = await submitPending(user.id, pending);
      if (sameCounts(pending.dice_counts, counts)) return previous;
    }

    onProgress('取得裝置鎖…');
    if (await ensureDeviceLock(user) !== true) throw new Error('無法取得裝置鎖定，骰子未出售');
    onProgress('同步存檔…');
    if (await flushCloudSave() !== true) throw new Error('雲端存檔尚未同步，骰子未出售');

    const request = {
      request_id: randomUUID(),
      device_id: getDeviceLockId(),
      dice_counts: counts
    };
    if (!request.device_id || request.device_id.length < 8 || request.device_id.length > 128) {
      throw new Error('裝置識別無效，骰子未出售');
    }
    writePending(user.id, request);
    return submitPending(user.id, request);
  }

  return { sellDice, readPending };
}
