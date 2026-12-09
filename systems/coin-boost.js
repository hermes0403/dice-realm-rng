/** Normalize ISO timestamps and Unix seconds/milliseconds to epoch milliseconds. */
export function timestampToMs(value) {
  if (value == null || value === '') return NaN;
  if (typeof value === 'number' && Number.isFinite(value)) return value;
  const text = String(value).trim();
  if (/^\d+(?:\.\d+)?$/.test(text)) {
    const numeric = Number(text);
    return numeric < 1e11 ? numeric * 1000 : numeric;
  }
  const parsed = Date.parse(text);
  return Number.isFinite(parsed) ? parsed : NaN;
}

/** Reads the effective personal/global coin multiplier from the admin API. */
const DEFAULT_PLAYER_MULTIPLIERS = Object.freeze({ luck_percent: 0, speed_percent: 0, fusion_percent: 0, money_multiplier: 0 });

export function createCoinBoostService({ getCurrentUser, getMoneyPotionMultiplier = () => 1, supabaseClient, SUPABASE_URL, SUPABASE_KEY, onPlayerMultipliersChanged = () => {} }) {
  let activeCoinBoosts = {
    global: null, personal: null,
    playerMultipliers: { ...DEFAULT_PLAYER_MULTIPLIERS },
    playerMultipliersExpiresAt: null,
    playerMultipliersPrevious: null,
    lastFetch: 0
  };
  let multiplierExpiryTimer = null;
  let refreshBusy = false;

  function getPlayerMultipliers() {
    const expiresAt = timestampToMs(activeCoinBoosts.playerMultipliersExpiresAt);
    if (Number.isFinite(expiresAt) && expiresAt <= Date.now()) {
      return { ...DEFAULT_PLAYER_MULTIPLIERS, ...(activeCoinBoosts.playerMultipliersPrevious || {}) };
    }
    return { ...DEFAULT_PLAYER_MULTIPLIERS, ...(activeCoinBoosts.playerMultipliers || {}) };
  }

  function scheduleMultiplierExpiry() {
    if (multiplierExpiryTimer !== null) clearTimeout(multiplierExpiryTimer);
    multiplierExpiryTimer = null;
    const expiresAt = timestampToMs(activeCoinBoosts.playerMultipliersExpiresAt);
    if (!Number.isFinite(expiresAt) || expiresAt <= Date.now()) return;
    const delay = Math.min(2147480000, Math.max(0, expiresAt - Date.now() + 25));
    multiplierExpiryTimer = setTimeout(() => {
      multiplierExpiryTimer = null;
      if (Date.now() < expiresAt) {
        scheduleMultiplierExpiry();
        return;
      }
      onPlayerMultipliersChanged(getPlayerMultipliers());
    }, delay);
  }

  function coinEarningMultiplier() {
    const now = Date.now();
    const { global, personal } = activeCoinBoosts;
    let multiplier = 1;
    if (global && timestampToMs(global.expires_at) > now) multiplier = Math.max(multiplier, Number(global.multiplier) || 1);
    if (personal && timestampToMs(personal.expires_at) > now) multiplier = Math.max(multiplier, Number(personal.multiplier) || 1);
    const adminPlayerMultiplier = Number(getPlayerMultipliers().money_multiplier) || 0;
    if (adminPlayerMultiplier > 0) multiplier = Math.max(multiplier, adminPlayerMultiplier);
    const potionMultiplier = Math.max(1, Number(getMoneyPotionMultiplier()) || 1);
    return Math.max(1, Math.min(5000, multiplier * potionMultiplier));
  }

  function activeGlobalCoinBoost() {
    const boost = activeCoinBoosts.global;
    const expiresAt = timestampToMs(boost?.expires_at);
    if (!boost || !Number.isFinite(expiresAt) || expiresAt <= Date.now()) return null;
    const multiplier = Number(boost.multiplier) || 1;
    if (multiplier <= 1) return null;
    return { multiplier, expires_at: expiresAt };
  }

  async function refreshCoinBoosts(force = false) {
    if (refreshBusy || !getCurrentUser() || !supabaseClient) return false;
    if (!force && Date.now() - activeCoinBoosts.lastFetch < 30000) return;
    refreshBusy = true;
    activeCoinBoosts.lastFetch = Date.now();
    try {
      const { data: { session } } = await supabaseClient.auth.getSession();
      if (!session?.access_token) return false;
      const response = await fetch(`${SUPABASE_URL}/functions/v1/dice-rng-admin`, {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          apikey: SUPABASE_KEY,
          Authorization: `Bearer ${session.access_token}`
        },
        body: JSON.stringify({ action: 'coin_boost_status' })
      });
      const data = await response.json();
      if (!response.ok) throw new Error(data.error || '讀取倍率失敗');
      const row = data.player_multipliers || {};
      const nextPlayerMultipliers = { ...DEFAULT_PLAYER_MULTIPLIERS, ...row };
      const previousPlayerMultipliers = JSON.stringify(getPlayerMultipliers());
      activeCoinBoosts = {
        global: data.global || null,
        personal: data.personal || null,
        playerMultipliers: nextPlayerMultipliers,
        playerMultipliersExpiresAt: row.expires_at || null,
        playerMultipliersPrevious: row.previous_settings || null,
        lastFetch: Date.now()
      };
      scheduleMultiplierExpiry();
      const effectivePlayerMultipliers = getPlayerMultipliers();
      if (JSON.stringify(effectivePlayerMultipliers) !== previousPlayerMultipliers) {
        onPlayerMultipliersChanged(effectivePlayerMultipliers);
      }
      return true;
    } catch (error) {
      console.warn('Coin boost refresh failed', error);
      return false;
    } finally {
      refreshBusy = false;
    }
  }

  return { coinEarningMultiplier, refreshCoinBoosts, activeGlobalCoinBoost, getPlayerMultipliers };
}
