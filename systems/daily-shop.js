/** Per-player daily shop. Stock is generated once per Taipei calendar day and saved with the player's game state. */
const PRODUCTS = [
  { id: 'luck1', type: 'potion', itemId: 'luck1', name: '幸運藥水 I', chance: 40, price: 100000, tier: 'common', desc: '運氣提升，持續 5 分鐘。' },
  { id: 'speed1', type: 'potion', itemId: 'speed1', name: '速度藥水 I', chance: 30, price: 100000, tier: 'common', desc: '擲骰速度提升，持續 5 分鐘。' },
  { id: 'money1', type: 'potion', itemId: 'money1', name: '錢錢藥水 I', chance: 25, price: 500000, tier: 'common', desc: '金錢收益 ×2.5，持續 5 分鐘。' },
  { id: 'luck2', type: 'potion', itemId: 'luck2', name: '幸運藥水 II', chance: 20, price: 1000000, tier: 'rare', desc: '更高幅度的運氣提升，持續 5 分鐘。' },
  { id: 'speed2', type: 'potion', itemId: 'speed2', name: '速度藥水 II', chance: 20, price: 2000000, tier: 'rare', desc: '更高幅度的速度提升，持續 5 分鐘。' },
  { id: 'money2', type: 'potion', itemId: 'money2', name: '錢錢藥水 II', chance: 15, price: 2500000, tier: 'rare', desc: '金錢收益 ×5，持續 5 分鐘。' },
  { id: 'luck3', type: 'potion', itemId: 'luck3', name: '幸運藥水 III', chance: 15, price: 6000000, tier: 'epic', desc: '高階運氣提升，持續 5 分鐘。' },
  { id: 'd10', type: 'dice', itemId: 'd10', name: '✺ 極光骰子', chance: 15, price: 5000000, tier: 'rare', desc: '1/1,024 · 極光在骰面周圍流轉。' },
  { id: 'd12', type: 'dice', itemId: 'd12', name: '☄ 彗星骰子', chance: 15, price: 18000000, tier: 'epic', desc: '1/4,096 · 拖著彗尾穿越暗色星空。' },
  { id: 'd13', type: 'dice', itemId: 'd13', name: '☼ 日冕骰子', chance: 10, price: 35000000, tier: 'legendary', desc: '1/8,192 · 微型日冕向外迸發。' },
  { id: 'angel1', type: 'potion', itemId: 'angel1', name: '天堂藥水 I', chance: 1, price: 50000000, tier: 'legendary', desc: '提升下一抽的特殊機率。' },
  { id: 'd14', type: 'dice', itemId: 'd14', name: '◉ 虛空骰子', chance: 5, price: 50000000, tier: 'legendary', desc: '1/16,384 · 黑暗中心吞沒周圍的光。' }
];

const STOCK_RANGES = {
  luck1: [1, 3], speed1: [1, 3], money1: [1, 2], luck2: [1, 3], speed2: [1, 2],
  money2: [1, 1], luck3: [1, 1], d10: [1, 2], d12: [1, 2], d13: [1, 2],
  angel1: [1, 1], d14: [1, 1]
};

function rollItemStock(productId, random = Math.random) {
  const [min, max] = STOCK_RANGES[productId] || [1, 1];
  return min + Math.floor(random() * (max - min + 1));
}

function formatShopPrice(value) {
  const amount = Number(value) || 0;
  if (amount >= 1000000) return (amount / 1000000).toFixed(amount % 1000000 ? 1 : 0).replace(/\.0$/, '') + 'M';
  if (amount >= 1000) return (amount / 1000).toFixed(amount % 1000 ? 1 : 0).replace(/\.0$/, '') + 'K';
  return String(amount);
}

export function taipeiDateKey(now = new Date()) {
  const parts = new Intl.DateTimeFormat('en-CA', {
    timeZone: 'Asia/Taipei', year: 'numeric', month: '2-digit', day: '2-digit'
  }).formatToParts(now);
  const values = Object.fromEntries(parts.map(part => [part.type, part.value]));
  return values.year + '-' + values.month + '-' + values.day;
}

export function rollDailyStock(random = Math.random) {
  const selected = [];
  for (const product of PRODUCTS) {
    if (random() * 100 < product.chance) selected.push(product.id);
    if (selected.length === 6) break;
  }
  if (selected.length < 2) {
    for (const product of PRODUCTS) {
      if (!selected.includes(product.id)) selected.push(product.id);
      if (selected.length === 2) break;
    }
  }
  return selected;
}

export function createDailyShopSystem(deps) {
  const {
    getState, getCurrentUser, isCloudSaveReady, save, render, toast,
    format, documentRef, timerManager, supabaseClient, flushCloudSave,
    adoptServerRoll = () => false
  } = deps;
  let pendingScrollLeft = null;
  let shopLoadedUserId = null;
  let shopUpdatedAt = '';
  let shopLoadPromise = null;
  const purchaseInFlight = new Set();

  async function ensureDailyStock() {
    const user = getCurrentUser();
    if (!user || !isCloudSaveReady(user.id) || !supabaseClient) return false;
    const state = getState();
    const today = taipeiDateKey();
    if (shopLoadedUserId === user.id && state.dailyShop?.date === today
      && Array.isArray(state.dailyShop.items)) return false;
    if (shopLoadPromise) return shopLoadPromise;

    shopLoadPromise = (async () => {
      const { data, error } = await supabaseClient.rpc('get_player_daily_shop');
      if (error) throw error;
      if (getCurrentUser()?.id !== user.id) return false;
      if (!data?.ok || !data.shop || !Array.isArray(data.shop.items)
        || !data.shop.stock || typeof data.shop.stock !== 'object') {
        throw new Error('伺服器未回傳今日商店資料');
      }
      state.dailyShop = data.shop;
      shopLoadedUserId = user.id;
      shopUpdatedAt = String(data.shop.updated_at || '');
      return true;
    })();

    try {
      return await shopLoadPromise;
    } finally {
      shopLoadPromise = null;
    }
  }

  function renderDailyShop() {
    const root = documentRef.getElementById('dailyShopContent');
    if (!root) return;
    const oldTrack = root.querySelector('.daily-shop-track');
    const oldScrollLeft = pendingScrollLeft ?? oldTrack?.scrollLeft ?? 0;
    pendingScrollLeft = null;
    const user = getCurrentUser();
    if (!user) {
      root.innerHTML = '<div class="daily-shop-empty"><span>◈</span><h3>登入後開啟專屬商店</h3><p>每位玩家每天會獲得不同的商品組合。</p><button type="button" class="primary" data-daily-shop-login>登入帳號</button></div>';
      return;
    }
    if (!isCloudSaveReady(user.id)) {
      root.innerHTML = '<div class="daily-shop-empty"><span>◈</span><h3>正在同步玩家資料</h3><p>雲端存檔完成後即可查看今日商品。</p></div>';
      return;
    }
    const state = getState();
    const today = taipeiDateKey();
    if (shopLoadedUserId !== user.id || state.dailyShop?.date !== today
      || !Array.isArray(state.dailyShop?.items)) {
      root.innerHTML = '<div class="daily-shop-empty"><span>◈</span><h3>正在載入今日商品</h3><p>正在確認伺服器庫存與購買紀錄。</p></div>';
      void ensureDailyStock().then(changed => {
        if (changed) renderDailyShop();
      }).catch(error => {
        console.error('Daily shop load failed', error);
        root.innerHTML = '<div class="daily-shop-empty"><span>◈</span><h3>今日商店載入失敗</h3><p>請稍後重新開啟商店。</p></div>';
      });
      return;
    }
    const shop = state.dailyShop;
    const purchased = shop.purchased && typeof shop.purchased === 'object' ? shop.purchased : {};
    const products = shop.items.map(id => PRODUCTS.find(product => product.id === id)).filter(Boolean);
    const balance = Math.max(0, Number(state.coins) || 0);
    root.innerHTML = `
      <div class="daily-shop-toolbar"><div><span class="daily-shop-kicker">DAILY ROTATION · TAIPEI TIME</span></div><div class="daily-shop-balance"><small>目前持有</small><b>${format(balance)}$</b></div></div>
      <div class="daily-shop-track" aria-label="每日商店商品，可左右滑動">
        ${products.map((product, index) => {
          const totalStock = Math.max(1, Number(shop.stock?.[product.id]) || 1);
          const bought = Math.max(0, Number(purchased[product.id]) || 0);
          const remaining = Math.max(0, totalStock - bought);
          const soldOut = remaining === 0;
          const icon = product.type === 'potion' ? ({luck1:'🧪',luck2:'⚗️',luck3:'✦',speed1:'💨',speed2:'🌪️',money1:'💰',money2:'🪙',angel1:'🪽'}[product.itemId] || '✧') : ({d10:'✺',d12:'☄',d13:'☼',d14:'◉'}[product.itemId] || '🎲');
          return `<article class="daily-shop-card daily-shop-${product.tier}">
            <div class="daily-shop-card-top"><span class="daily-shop-index">0${index + 1} / DAILY STOCK</span></div>
            <div class="daily-shop-art" aria-hidden="true">${icon}</div>
            <h3>${product.name}</h3><p class="daily-shop-desc">${product.desc}</p><p class="daily-shop-stock">庫存 ${remaining} / ${totalStock}</p>
            <div class="daily-shop-buy-row"><strong>${formatShopPrice(product.price)}<small>$</small></strong>
              <button type="button" class="primary" data-buy-daily-item="${product.id}" ${soldOut || balance < product.price || purchaseInFlight.has(product.id) ? 'disabled' : ''}>${purchaseInFlight.has(product.id) ? '購買中…' : soldOut ? '已售罄' : balance < product.price ? '金錢不足' : '立即購買'}</button>
            </div>
          </article>`;
        }).join('')}
      </div>
      <div class="daily-shop-foot"><span>每日 00:00 刷新 · 商品售完為止</span></div>`;
    const newTrack = root.querySelector('.daily-shop-track');
    if (newTrack) {
      newTrack.scrollLeft = oldScrollLeft;
      requestAnimationFrame(() => { newTrack.scrollLeft = oldScrollLeft; });
    }
  }

  async function purchase(productId) {
    if (purchaseInFlight.has(productId)) return;
    purchaseInFlight.add(productId);
    renderDailyShop();
    const user = getCurrentUser();
    if (!user || !isCloudSaveReady(user.id) || !supabaseClient) {
      purchaseInFlight.delete(productId);
      toast('請先登入並完成雲端同步');
      renderDailyShop();
      return;
    }
    const root = documentRef.getElementById('dailyShopContent');
    pendingScrollLeft = root?.querySelector('.daily-shop-track')?.scrollLeft ?? 0;
    try {
      await ensureDailyStock();
      const state = getState();
      const shop = state.dailyShop;
      const product = PRODUCTS.find(item => item.id === productId);
      if (!product || !shop?.items?.includes(productId)) {
        throw new Error('這項商品不在今日商店中');
      }
      const totalStock = Math.max(1, Number(shop.stock?.[productId]) || 1);
      const bought = Math.max(0, Number(shop.purchased?.[productId]) || 0);
      if (bought >= totalStock) throw new Error('這項商品今日庫存已售完');
      if (product.type === 'dice') {
        const used = Object.values(state.bag || {}).reduce((sum, count) => sum + Math.max(0, Number(count) || 0), 0);
        if (used >= (Number(state.bagCapacity) || 35)) {
          throw new Error('背包已滿，請先擴充容量或整理骰子');
        }
      }
      if (Math.max(0, Number(state.coins) || 0) < product.price) {
        throw new Error('金錢不足，無法購買');
      }

      const flushed = await flushCloudSave();
      if (flushed !== true) throw new Error('雲端存檔尚未同步完成，尚未扣款，請稍後重試');
      if (getCurrentUser()?.id !== user.id) throw new Error('登入帳號已切換，請重新操作');

      const { data, error } = await supabaseClient.rpc('purchase_daily_shop_item', {
        p_product_id: productId
      });
      if (error) throw error;
      if (!data?.ok || !data.save_data || !data.updated_at || !data.shop) {
        throw new Error('伺服器未確認購買結果');
      }
      if (await adoptServerRoll(data.save_data, data.updated_at) !== true) {
        throw new Error('購買已由伺服器處理，但本機存檔版本尚未更新，請重新整理確認');
      }

      const incomingShopAt = Date.parse(data.shop.updated_at || '') || 0;
      const currentShopAt = Date.parse(shopUpdatedAt || '') || 0;
      if (incomingShopAt >= currentShopAt) {
        state.dailyShop = data.shop;
        shopLoadedUserId = user.id;
        shopUpdatedAt = String(data.shop.updated_at || '');
      }
      render();
      renderDailyShop();
      toast('購買成功：' + product.name);
    } catch (error) {
      console.error('Daily shop purchase failed', error);
      toast(error?.message || '購買失敗，請稍後重試');
      if (/庫存已售完/.test(String(error?.message || ''))) {
        shopLoadedUserId = null;
        try { await ensureDailyStock(); }
        catch (refreshError) { console.warn('Daily shop stock refresh failed', refreshError); }
      }
    } finally {
      purchaseInFlight.delete(productId);
      renderDailyShop();
    }
  }

  function millisecondsUntilTaipeiMidnight() {
    const now = Date.now();
    const taipei = new Date(now + 8 * 60 * 60 * 1000);
    const nextMidnightUtc = Date.UTC(
      taipei.getUTCFullYear(), taipei.getUTCMonth(), taipei.getUTCDate() + 1
    ) - 8 * 60 * 60 * 1000;
    return Math.max(1000, nextMidnightUtc - now + 250);
  }

  function scheduleMidnightRefresh() {
    timerManager.setTimeout(async () => {
      const user = getCurrentUser();
      if (user && isCloudSaveReady(user.id)) {
        shopLoadedUserId = null;
        try {
          const changed = await ensureDailyStock();
          if (changed && documentRef.getElementById('page-daily-shop')?.classList.contains('active')) renderDailyShop();
        } catch (error) {
          console.error('Daily shop midnight refresh failed', error);
        }
      }
      scheduleMidnightRefresh();
    }, millisecondsUntilTaipeiMidnight(), 'daily-shop-midnight-refresh');
  }

  function setup() {
    documentRef.addEventListener('click', event => {
      const login = event.target.closest('[data-daily-shop-login]');
      if (login) {
        documentRef.getElementById('authOpenBtn')?.click();
        return;
      }
      const buy = event.target.closest('[data-buy-daily-item]');
      if (buy) purchase(buy.dataset.buyDailyItem);
    });
    scheduleMidnightRefresh();
  }

  return { setup, ensureDailyStock, renderDailyShop, purchase };
}
