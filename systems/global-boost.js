/** Global timed boost state, status rendering, and refresh lifecycle. */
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
  // Back off failed database reads to avoid repeated requests during an outage.
  const RETRY_BASE_MS = 60000;
  const RETRY_MAX_MS = 300000;
  let nextRetryAt = 0;
  let retryDelayMs = RETRY_BASE_MS;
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
    const startsAt = timestampToMs(boost.starts_at ?? boost.start_at);
    const endsAt = timestampToMs(boost.ends_at ?? boost.expires_at ?? boost.end_at);
    if ((Number.isFinite(startsAt) && startsAt > Date.now()) || (Number.isFinite(endsAt) && endsAt <= Date.now())) {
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
    if (refreshBusy || !supabaseClient || Date.now() < nextRetryAt) return;
    refreshBusy = true;
    const revisionAtStart = boostRevision;
    try {
      const { data, error } = await supabaseClient.from('realm_global_boost')
        .select('luck_percent,speed_percent,starts_at,ends_at,updated_at,fusion_luck_percent,fusion_luck_starts_at,fusion_luck_ends_at,fusion_luck_updated_by')
        .eq('singleton', true).maybeSingle();
      if (error) throw error;
      // A Realtime event received while this request was in flight is newer
      // than the request snapshot; never let that older response overwrite it.
      if (revisionAtStart !== boostRevision) return;
      applyGlobalBoostRow(data || null);
      nextRetryAt = 0;
      retryDelayMs = RETRY_BASE_MS;
    } catch (error) {
      nextRetryAt = Date.now() + retryDelayMs;
      retryDelayMs = Math.min(retryDelayMs * 2, RETRY_MAX_MS);
      console.debug('Global timed boost unavailable; retry delayed', error);
    } finally {
      refreshBusy = false;
    }
  }

  function setupGlobalBoostSubscription() {
    if (realtimeChannel || !supabaseClient?.channel) return false;
    try {
      realtimeChannel = supabaseClient.channel('global-boost-state')
        .on('postgres_changes', {
          event: '*', schema: 'public', table: 'realm_global_boost'
        }, payload => {
          boostRevision++;
          applyGlobalBoostRow(payload?.new || null);
        })
        .subscribe(status => {
          if (status === 'SUBSCRIBED') refreshGlobalBoost();
        });
      return true;
    } catch (error) {
      realtimeChannel = null;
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
        alert(`全服寵物融合運氣 +${fusion.percent}%\\n依六種寵物稀有度權重調整各品質機率，總和維持 100%。\\n剩餘 ${Math.floor(remaining / 60)} 分 ${remaining % 60} 秒`);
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
    setupGlobalBoostSubscription();
    // Realtime delivers admin changes immediately; 60s polling is the recovery
    // fallback and also reconciles state if an event was missed.
    timerManager.setInterval(refreshGlobalBoost, 60000, 'global-boost-refresh');
    timerManager.setInterval(updateGlobalBoostStatus, 1000, 'global-boost-status');
    timerManager.setInterval(renderRealmActivity, 1000, 'realm-activity-render');
    timerManager.setInterval(() => {
      if (documentRef.getElementById('adminIncomeMonitorFold')?.open) loadAdminIncomeMonitor();
    }, 15000, 'admin-income-monitor');
    return true;
  }

  return { activeGlobalBoost, activeFusionLuckBoost, refreshGlobalBoost, updateGlobalBoostStatus, renderRealmActivity, setupGlobalBoostUI };
}
