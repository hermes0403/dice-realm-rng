/** Global timed boost state, status rendering, and refresh lifecycle. */
const CLOUD_LIFECYCLE_EVENT = 'dice-realm:cloud-lifecycle';

function getCloudLifecycleState() {
  return globalThis.window?.__diceRealmCloudLifecycleState || { status: 'signed_out', userId: null };
}

function isCloudSessionReady() {
  if (!globalThis.window) return true;
  const state = getCloudLifecycleState();
  return state.status === 'ready' && !!state.userId;
}

function reportCloudRestriction(error) {
  const candidates = [error, error?.cause, error?.cause?.cause].filter(Boolean);
  const message = candidates.flatMap(candidate => [
    candidate?.message, candidate?.details, candidate?.hint, candidate?.code
  ]).filter(Boolean).join(' ').toLowerCase();
  const restricted = candidates.some(candidate =>
    Number(candidate?.status ?? candidate?.statusCode ?? candidate?.code) === 402
  ) || message.includes('exceed_egress_quota')
    || message.includes('project is restricted')
    || message.includes('egress quota');
  if (!restricted) return false;
  const target = globalThis.window;
  if (!target) return true;
  const current = getCloudLifecycleState();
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
export function createGlobalBoostSystem({
  supabaseClient,
  getBoostState,
  setBoostState,
  render,
  restartAutoInterval,
  loadAdminIncomeMonitor,
  getCoinBoost = () => null,
  documentRef,
  timerManager,
  onFusionLuckChanged = () => {}
}) {
  let refreshBusy = false;
  let globalBoostUISetup = false;
  let realtimeChannel = null;
  let boostRevision = 0;
  function timestampToMs(value) {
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
  function activeGlobalBoost() {
    const boost = getBoostState();
    if (!boost) return { luck_percent: 0, speed_percent: 0, ends_at: null, _endsAtMs: NaN };
    const endsAt = timestampToMs(boost.ends_at ?? boost.expires_at ?? boost.end_at);
    if (Number.isFinite(endsAt) && endsAt <= Date.now()) {
      return { luck_percent: 0, speed_percent: 0, ends_at: null, _endsAtMs: NaN };
    }
    return { ...boost, _endsAtMs: endsAt };
  }
  function activeFusionLuckBoost() {
    const boost = getBoostState() || {};
    const startsAt = timestampToMs(boost.fusion_luck_starts_at);
    const endsAt = timestampToMs(boost.fusion_luck_ends_at);
    const percent = Number(boost.fusion_luck_percent) || 0;
    return Number.isFinite(endsAt) && endsAt > Date.now() && (!Number.isFinite(startsAt) || startsAt <= Date.now()) && percent > 0
      ? { percent, starts_at: boost.fusion_luck_starts_at, ends_at: boost.fusion_luck_ends_at } : null;
  }
  function remainingClock(endsAt) {
    if (!Number.isFinite(endsAt)) return '剩餘時間無法讀取';
    const remaining = Math.max(0, Math.ceil((endsAt - Date.now()) / 1000));
    return '剩餘 ' + String(Math.floor(remaining / 60)).padStart(2, '0') + ':' +
      String(remaining % 60).padStart(2, '0');
  }

  function applyGlobalBoostRow(data) {
    const before = JSON.stringify({ global: activeGlobalBoost(), fusion: activeFusionLuckBoost() });
    setBoostState(data || null);
    const fusionChanged = before !== JSON.stringify({ global: activeGlobalBoost(), fusion: activeFusionLuckBoost() });
    if (fusionChanged) onFusionLuckChanged();
    if (fusionChanged) {
      if (typeof render === 'function') render();
      if (typeof restartAutoInterval === 'function') restartAutoInterval();
    }
    if (typeof updateGlobalBoostStatus === 'function') updateGlobalBoostStatus();
  }

  async function refreshGlobalBoost() {
    if (refreshBusy || !supabaseClient || !isCloudSessionReady()) return false;
    refreshBusy = true;
    const revisionAtStart = boostRevision;
    const userIdAtStart = getCloudLifecycleState().userId;
    try {
      const { data, error } = await supabaseClient.from('realm_global_boost')
        .select('luck_percent,speed_percent,starts_at,ends_at,updated_at,fusion_luck_percent,fusion_luck_starts_at,fusion_luck_ends_at,fusion_luck_updated_by')
        .eq('singleton', true).maybeSingle();
      if (error) throw error;
      // A Realtime event received while this request was in flight is newer
      // than the request snapshot; never let that older response overwrite it.
      if (revisionAtStart !== boostRevision || !isCloudSessionReady()
        || getCloudLifecycleState().userId !== userIdAtStart) return false;
      applyGlobalBoostRow(data || null);
      return true;
    } catch (error) {
      reportCloudRestriction(error);
      console.debug('Global timed boost unavailable', error);
      return false;
    } finally {
      refreshBusy = false;
    }
  }

  function setupGlobalBoostSubscription() {
    if (realtimeChannel || !supabaseClient?.channel || !isCloudSessionReady()) return false;
    try {
      realtimeChannel = supabaseClient.channel('global-boost-state')
        .on('postgres_changes', {
          event: '*', schema: 'public', table: 'realm_global_boost'
        }, payload => {
          if (!isCloudSessionReady()) return;
          boostRevision++;
          applyGlobalBoostRow(payload?.new || null);
        })
        .subscribe((status, error) => {
          if (status === 'SUBSCRIBED' && isCloudSessionReady()) refreshGlobalBoost();
          else if (status === 'CHANNEL_ERROR' || status === 'TIMED_OUT') reportCloudRestriction(error);
        });
      return true;
    } catch (error) {
      realtimeChannel = null;
      reportCloudRestriction(error);
      console.debug('Global boost realtime unavailable; polling fallback remains active', error);
      return false;
    }
  }

  function updateGlobalBoostStatus() {
    const element = documentRef.getElementById('adminGlobalBoostStatus');
    if (!element) return;
    const boost = activeGlobalBoost();
    const fusion = activeFusionLuckBoost();
    if (!boost.ends_at && !boost.expires_at && !boost.end_at) {
      element.textContent = fusion ? `目前全服融合運氣 +${fusion.percent}%，剩餘 ${Math.max(0, Math.ceil((timestampToMs(fusion.ends_at)-Date.now())/1000))} 秒` : '目前沒有全體加成';
      return;
    }
    const remaining = Number.isFinite(boost._endsAtMs)
      ? Math.max(0, Math.ceil((boost._endsAtMs - Date.now()) / 1000))
      : null;
    const globalText = remaining == null ? `目前全體運氣 +${Number(boost.luck_percent) || 0}%、速度 +${Number(boost.speed_percent) || 0}%，剩餘時間無法讀取` : `目前全體運氣 +${Number(boost.luck_percent) || 0}%、速度 +${Number(boost.speed_percent) || 0}%，剩餘 ${remaining} 秒`;
    const fusionText = fusion ? `全服融合運氣 +${fusion.percent}%（剩餘 ${Math.max(0, Math.ceil((timestampToMs(fusion.ends_at)-Date.now())/1000))} 秒）` : '';
    element.textContent = [globalText, fusionText].filter(Boolean).join('；');
  }

  function renderRealmActivity() {
    const welcome = documentRef.getElementById('realmHeroWelcome');
    const panel = documentRef.getElementById('realmAdminActivity');
    if (!panel) return;
    const boost = activeGlobalBoost();
    const luckPercent = Number(boost.luck_percent) || 0;
    const speedPercent = Number(boost.speed_percent) || 0;
    const fusionBoost = activeFusionLuckBoost();
    const coinBoost = getCoinBoost();
    const hasLuckOrSpeed = !!getBoostState() && (luckPercent > 0 || speedPercent > 0);
    const hasCoinBoost = !!coinBoost;
    const hasBoost = hasLuckOrSpeed || !!fusionBoost || hasCoinBoost;
    if (welcome) welcome.hidden = hasBoost;
    panel.hidden = !hasBoost;
    if (!hasBoost) {
      panel.innerHTML = '';
      return;
    }
    const globalRemaining = remainingClock(boost._endsAtMs);
    const cards = [];
    if (luckPercent > 0) cards.push(`<button type="button" class="realm-activity-card" data-activity-detail="luck"><span class="realm-activity-icon">✦</span><span><b>全服運氣 +${luckPercent}%</b><small>${globalRemaining}</small></span></button>`);
    if (fusionBoost) cards.push(`<button type="button" class="realm-activity-card" data-activity-detail="fusion"><span class="realm-activity-icon">🐾</span><span><b>融合運氣 +${fusionBoost.percent}%</b><small>${remainingClock(timestampToMs(fusionBoost.ends_at))}</small></span></button>`);
    if (speedPercent > 0) cards.push(`<button type="button" class="realm-activity-card" data-activity-detail="speed"><span class="realm-activity-icon">⚡</span><span><b>全服速度 +${speedPercent}%</b><small>${globalRemaining}</small></span></button>`);
    if (coinBoost) {
      cards.push(`<button type="button" class="realm-activity-card" data-activity-detail="coin"><span class="realm-activity-icon">💰</span><span><b>金錢倍率 x${Number(coinBoost.multiplier) || 1}</b><small>${remainingClock(Number(coinBoost.expires_at))}</small></span></button>`);
    }
    panel.innerHTML = `<div class="eyebrow">REALM LIVE EVENT</div><h1>管理員活動</h1><div class="realm-activity-grid">${cards.join('')}</div>`;
  }

  function setupGlobalBoostUI() {
    if (globalBoostUISetup) return false;
    globalBoostUISetup = true;
    documentRef.addEventListener('click', event => {
      const card = event.target.closest('[data-activity-detail]');
      if (!card) return;
      const kind = card.dataset.activityDetail;
      if (kind === 'fusion') {
        const fusion = activeFusionLuckBoost();
        if (!fusion) return;
        const remaining = Math.max(0, Math.ceil((timestampToMs(fusion.ends_at) - Date.now()) / 1000));
        alert(`全服寵物融合運氣 +${fusion.percent}%\\n神話與秘密品質機率提高。\\n剩餘 ${Math.floor(remaining / 60)} 分 ${remaining % 60} 秒`);
        return;
      }
      if (kind === 'coin') {
        const coinBoost = getCoinBoost();
        if (!coinBoost) return;
        const expiresAt = timestampToMs(coinBoost.expires_at);
        if (!Number.isFinite(expiresAt)) {
          alert(`全服金錢倍率 x${Number(coinBoost.multiplier) || 1}\n剩餘時間無法讀取`);
          return;
        }
        const remaining = Math.max(0, Math.ceil((expiresAt - Date.now()) / 1000));
        alert(`全服金錢倍率 x${Number(coinBoost.multiplier) || 1}\n剩餘 ${Math.floor(remaining / 60)} 分 ${remaining % 60} 秒`);
        return;
      }
      const boost = activeGlobalBoost();
      const value = kind === 'luck' ? Number(boost.luck_percent) || 0 : Number(boost.speed_percent) || 0;
      const label = kind === 'luck' ? '運氣' : '速度';
      if (!Number.isFinite(boost._endsAtMs)) {
        alert(`全體${label} +${value}%\n剩餘時間無法讀取`);
        return;
      }
      const remaining = Math.max(0, Math.ceil((boost._endsAtMs - Date.now()) / 1000));
      alert(`全體${label} +${value}%\n剩餘 ${Math.floor(remaining / 60)} 分 ${remaining % 60} 秒`);
    });
    timerManager.clearScope('global-boost-refresh');
    timerManager.clearScope('realm-activity-render');
    timerManager.clearScope('admin-income-monitor');
    timerManager.setInterval(updateGlobalBoostStatus, 1000, 'global-boost-status');
    timerManager.setInterval(renderRealmActivity, 1000, 'realm-activity-render');

    function stopCloudServices() {
      timerManager.clearScope('global-boost-refresh');
      timerManager.clearScope('admin-income-monitor');
      if (realtimeChannel) {
        const channel = realtimeChannel;
        realtimeChannel = null;
        try {
          const removal = supabaseClient?.removeChannel?.(channel);
          removal?.catch?.(error => console.debug('Global boost channel cleanup failed', error));
        } catch (error) {
          console.debug('Global boost channel cleanup failed', error);
        }
      }
      boostRevision++;
    }

    function startCloudServices() {
      if (!isCloudSessionReady()) return;
      setupGlobalBoostSubscription();
      timerManager.clearScope('global-boost-refresh');
      timerManager.setInterval(refreshGlobalBoost, 60000, 'global-boost-refresh');
      timerManager.clearScope('admin-income-monitor');
      timerManager.setInterval(() => {
        if (isCloudSessionReady() && documentRef.getElementById('adminIncomeMonitorFold')?.open) {
          Promise.resolve(loadAdminIncomeMonitor()).catch(reportCloudRestriction);
        }
      }, 15000, 'admin-income-monitor');
      void refreshGlobalBoost();
    }

    const lifecycleWindow = globalThis.window;
    if (lifecycleWindow?.addEventListener) {
      const onLifecycleChange = event => {
        const state = event?.detail || getCloudLifecycleState();
        if (state.status === 'ready' && state.userId) startCloudServices();
        else stopCloudServices();
      };
      lifecycleWindow.addEventListener(CLOUD_LIFECYCLE_EVENT, onLifecycleChange);
      onLifecycleChange({ detail: getCloudLifecycleState() });
    }
    return true;
  }

  return { activeGlobalBoost, activeFusionLuckBoost, refreshGlobalBoost, updateGlobalBoostStatus, renderRealmActivity, setupGlobalBoostUI };
}
