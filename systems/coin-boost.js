const CLOUD_LIFECYCLE_EVENT = 'dice-realm:cloud-lifecycle';

function isCloudSessionReady(user) {
  const target = globalThis.window;
  const state = target?.__diceRealmCloudLifecycleState;
  if (!state) return !!user;
  return state.status === 'ready' && !!user?.id && state.userId === user.id;
}

function isCloudRestrictionError(error) {
  const candidates = [error, error?.cause, error?.cause?.cause].filter(Boolean);
  const message = candidates.flatMap(candidate => [
    candidate?.message, candidate?.details, candidate?.hint, candidate?.code
  ]).filter(Boolean).join(' ').toLowerCase();
  return candidates.some(candidate =>
    Number(candidate?.status ?? candidate?.statusCode ?? candidate?.code) === 402
  ) || message.includes('exceed_egress_quota')
    || message.includes('project is restricted')
    || message.includes('egress quota');
}

function reportCloudRestriction(error) {
  if (!isCloudRestrictionError(error)) return false;
  const target = globalThis.window;
  if (!target) return true;
  const current = target.__diceRealmCloudLifecycleState || {};
  const detail = { status: 'blocked', userId: current.userId || null, reason: 'egress-restriction' };
  target.__diceRealmCloudLifecycleState = detail;
  try {
    const EventConstructor = globalThis.CustomEvent || target.CustomEvent;
    if (typeof EventConstructor === 'function') {
      target.dispatchEvent?.(new EventConstructor(CLOUD_LIFECYCLE_EVENT, { detail }));
    }
  } catch (eventError) {
    console.debug('Cloud restriction notification unavailable', eventError);
  }
  return true;
}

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
export function createCoinBoostService({ getCurrentUser, getMoneyPotionMultiplier = () => 1, supabaseClient, SUPABASE_URL, SUPABASE_KEY }) {
  let activeCoinBoosts = { global: null, personal: null, lastFetch: 0 };
  let refreshBusy = false;

  function coinEarningMultiplier() {
    const now = Date.now();
    const { global, personal } = activeCoinBoosts;
    let multiplier = 1;
    if (global && timestampToMs(global.expires_at) > now) multiplier = Math.max(multiplier, Number(global.multiplier) || 1);
    if (personal && timestampToMs(personal.expires_at) > now) multiplier = Math.max(multiplier, Number(personal.multiplier) || 1);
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
    const currentUser = getCurrentUser();
    if (refreshBusy || !currentUser || !isCloudSessionReady(currentUser) || !supabaseClient) return false;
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
      let data = {};
      try { data = await response.json(); } catch {}
      if (!response.ok) {
        const error = new Error(data.error || '讀取倍率失敗');
        error.status = response.status;
        error.code = data.code;
        throw error;
      }
      if (!isCloudSessionReady(currentUser)) return false;
      activeCoinBoosts = { global: data.global || null, personal: data.personal || null, lastFetch: Date.now() };
      return true;
    } catch (error) {
      reportCloudRestriction(error);
      console.warn('Coin boost refresh failed', error);
      return false;
    } finally {
      refreshBusy = false;
    }
  }

  return { coinEarningMultiplier, refreshCoinBoosts, activeGlobalCoinBoost };
}
