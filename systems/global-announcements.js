/** Global announcements, rare-roll broadcasts, weather notices, and pet-fusion logs. */
const CLOUD_LIFECYCLE_EVENT = 'dice-realm:cloud-lifecycle';

function getCloudLifecycleState() {
  return globalThis.window?.__diceRealmCloudLifecycleState || { status: 'signed_out', userId: null };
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
export function createGlobalAnnouncements(dependencies) {
  const {
    getState, getCurrentUser, weatherApi, supabaseClient, toast, isAdmin,
    petById, escapeHTML, format, WEATHER_TYPES, documentRef, timerManager
  } = dependencies;
  const RARE_ROLL_ANNOUNCEMENT_MIN_DENOMINATOR = 4096;
  let announcementChannel = null;
  let weatherSurgeTimer = null;
  let lifecycleListenerAttached = false;
  function isCloudSessionReady() {
    const currentUser = getCurrentUser();
    if (!globalThis.window) return !!currentUser?.id;
    const state = getCloudLifecycleState();
    return !!currentUser?.id && state.status === 'ready' && state.userId === currentUser.id;
  }

  function addGlobalAnnouncement(name, den, at = Date.now(), diceName = '') {
    const list = documentRef.getElementById('globalAnnouncements');
    if (!list) return;
    // 「超有格調」是玩家名稱，不是稀有度標籤；公告固定單列並只顯示最新一筆。
    list.innerHTML = '';
    const line = documentRef.createElement('div');
    line.className = 'announcement-line';
    const rawName = String(name || '').trim();
    const nameCharacters = Array.from(rawName);
    const displayName = nameCharacters.length > 4 ? nameCharacters.slice(0, 4).join('') + '..' : rawName;
    const safeName = displayName.replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
    const safeDiceName = String(diceName || '稀有骰子').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
    const stamp = new Date(Number(at) || Date.now()).toLocaleTimeString('zh-TW', { hour: '2-digit', minute: '2-digit', second: '2-digit', hour12: false });
    line.innerHTML = `<span class="announcement-message"><span class="announce-player">玩家${safeName}</span>抽到了<span class="announce-odds">1/${format(Number(den) || 0)}</span> <span class="announce-dice">${safeDiceName}</span></span><time class="announcement-time" datetime="${new Date(Number(at) || Date.now()).toISOString()}">${stamp}</time>`;
    list.appendChild(line);
  }

  function triggerWeatherSurge(type) {
    if (!['crystal', 'hell', 'glitch'].includes(type)) return;
    timerManager.clearTimeout(weatherSurgeTimer);
    weatherSurgeTimer = null;
    const old = documentRef.querySelector('.weather-surge');
    if (old) old.remove();
    const overlay = documentRef.createElement('div');
    overlay.className = 'weather-surge ' + type;
    overlay.setAttribute('aria-hidden', 'true');
    for (let i = 0; i < 22; i++) {
      const spark = documentRef.createElement('i');
      spark.style.setProperty('--x', (Math.random() * 100).toFixed(2) + '%');
      spark.style.setProperty('--y', (35 + Math.random() * 65).toFixed(2) + '%');
      spark.style.setProperty('--size', (3 + Math.random() * 7).toFixed(1) + 'px');
      spark.style.animationDelay = (Math.random() * .6).toFixed(2) + 's';
      overlay.appendChild(spark);
    }
    documentRef.body.appendChild(overlay);
    const timer = timerManager.setTimeout(() => {
      overlay.remove();
      if (weatherSurgeTimer === timer) weatherSurgeTimer = null;
    }, 3600, 'weather-surge-overlay');
    weatherSurgeTimer = timer;
  }

  function announceWeatherSummon(type, by, at = Date.now()) {
    const list = documentRef.getElementById('globalAnnouncements');
    if (!list) return;
    const meta = WEATHER_TYPES[type];
    if (!meta) return;
    list.innerHTML = '';
    const line = documentRef.createElement('div');
    line.className = 'announcement-line weather-summon-announcement ' + type;
    const safeName = String(by || '玩家').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
    const message = type === 'shark' ? `${safeName}管理員啟動了鯊鯊天氣　擲骰速度提高 100%` : type === 'hell' ? `${safeName}玩家召喚了地獄天氣　稀有骰子出現率提高` : type === 'glitch' ? `${safeName}玩家召喚了故障天氣　四顆故障骰子權重提高 10 倍` : `${safeName}玩家召喚了水晶天氣`;
    line.textContent = message;
    let playCount = 1;
    line.addEventListener('animationend', () => {
      if (line.parentNode !== list) return;
      if (playCount >= 2) {
        line.remove();
        return;
      }
      playCount += 1;
      line.style.animation = 'none';
      void line.offsetWidth;
      line.style.animation = '';
    });
    list.appendChild(line);
  }

  function showSecretPetMarquee(playerName, petName, at = Date.now()) {
    return showPetFusionMarquee(playerName, petName, 'secret', at);
  }

  function showPetFusionMarquee(playerName, petName, rarity, at = Date.now()) {
    const rarityLabels = { mythic: '神話', secret: '秘密', eternal: '永恆' };
    const rarityLabel = rarityLabels[rarity];
    if (!rarityLabel) return false;
    const list = documentRef.getElementById('globalAnnouncements');
    if (!list) return false;
    list.innerHTML = '';
    const line = documentRef.createElement('div');
    line.className = 'announcement-line weather-summon-announcement pet-fusion-announcement ' + rarity;
    line.textContent = `玩家${String(playerName || '玩家')} 合成出${rarityLabel}寵物　${String(petName || '未知寵物')}`;
    let playCount = 1;
    line.addEventListener('animationend', () => {
      if (line.parentNode !== list) return;
      if (playCount >= 2) {
        line.remove();
        return;
      }
      playCount += 1;
      line.style.animation = 'none';
      void line.offsetWidth;
      line.style.animation = '';
    });
    list.appendChild(line);
    return true;
  }

  async function recordPetFusion(d, p, rarity) {
    const currentUser = getCurrentUser();
    if (!currentUser || !supabaseClient || !isCloudSessionReady()) return;
    const state = getState();
    const playerName = String(state.name || currentUser.email || '玩家').slice(0, 40);
    const petName = String(petById(p?.id)?.name || '');
    // Fusion history and competition score are committed atomically by the
    // server-side perform_pet_fusion RPC. The client only broadcasts rare results.
    if (['mythic', 'secret', 'eternal'].includes(rarity)) {
      const payload = { name: playerName, petName, rarity, at: Date.now(), announcementVersion: 2 };
      showPetFusionMarquee(payload.name, payload.petName, payload.rarity, payload.at);
      try {
        if (announcementChannel) {
          await announcementChannel.send({ type: 'broadcast', event: 'rare_pet_fusion', payload });
          if (rarity === 'secret') {
            await announcementChannel.send({ type: 'broadcast', event: 'secret_pet', payload: { name: payload.name, petName: payload.petName, at: payload.at, announcementVersion: 2 } });
          }
        }
      } catch (e) {
        reportCloudRestriction(e);
        console.debug('Rare pet announcement broadcast unavailable', e);
      }
    }
  }

  async function loadAdminPetFusionLogs() {
    if (!isAdmin() || !isCloudSessionReady()) return;
    const box = documentRef.getElementById('adminPetFusionLogsList');
    if (!box) return;
    box.innerHTML = '<div class="empty">正在載入所有玩家的合成紀錄…</div>';
    try {
      const { data, error } = await supabaseClient.from('pet_fusion_logs').select('username,dice_name,dice_den,pet_name,rarity,created_at').order('created_at', { ascending: false }).limit(300);
      if (error) throw error;
      const rows = Array.isArray(data) ? data : [];
      if (!rows.length) {
        box.innerHTML = '<div class="empty">目前沒有合成紀錄。</div>';
        return;
      }
      const labels = { common: '普通', rare: '稀有', legendary: '傳奇', mythic: '神話', secret: '秘密' };
      box.innerHTML = rows.map(r => `<div class="admin-player"><div><b>${escapeHTML(r.username || '玩家')}　<span class="${r.rarity === 'secret' ? 'pet-rarity-secret' : ''}">${escapeHTML(labels[r.rarity] || r.rarity || '未知')} · ${escapeHTML(r.pet_name || '未知寵物')}</span></b><div class="mini">材料：${escapeHTML(r.dice_name || '未知骰子')}（1/${format(Number(r.dice_den) || 0)}）</div></div><time class="mini">${escapeHTML(r.created_at ? new Date(r.created_at).toLocaleString('zh-TW') : '時間未知')}</time></div>`).join('');
    } catch (e) {
      reportCloudRestriction(e);
      box.innerHTML = `<div class="empty">讀取失敗：${escapeHTML(e.message || '未知錯誤')}<br>若顯示資料表不存在，需先在 Supabase 建立 pet_fusion_logs 資料表與存取政策。</div>`;
    }
  }

  function stopGlobalAnnouncements() {
    if (!announcementChannel) return;
    const channel = announcementChannel;
    announcementChannel = null;
    try {
      const removal = supabaseClient?.removeChannel?.(channel);
      removal?.catch?.(error => console.debug('Announcement channel cleanup failed', error));
    } catch (error) {
      console.debug('Announcement channel cleanup failed', error);
    }
  }

  function startGlobalAnnouncements() {
    if (!isCloudSessionReady() || !supabaseClient?.channel || announcementChannel) return false;
    try {
      announcementChannel = supabaseClient.channel('dice-realm-global-announcements');
      announcementChannel.on('broadcast', { event: 'rare_roll' }, ({ payload }) => {
        const den = Number(payload?.den);
        if (payload && Number.isFinite(den) && den >= RARE_ROLL_ANNOUNCEMENT_MIN_DENOMINATOR) {
          addGlobalAnnouncement(payload.name || '', den, payload.at || Date.now(), payload.diceName);
        }
      });
      announcementChannel.on('broadcast', { event: 'rare_pet_fusion' }, ({ payload }) => {
        if (payload?.name && payload?.petName && ['mythic', 'secret', 'eternal'].includes(payload.rarity)) {
          showPetFusionMarquee(payload.name, payload.petName, payload.rarity, payload.at || Date.now());
        }
      });
      announcementChannel.on('broadcast', { event: 'secret_pet' }, ({ payload }) => {
        if (payload?.name && payload?.petName && payload.announcementVersion !== 2) {
          showSecretPetMarquee(payload.name, payload.petName, payload.at || Date.now());
        }
      });
      announcementChannel.on('broadcast', { event: 'weather_changed' }, ({ payload }) => {
        if (payload?.type && Number(payload.until) > Date.now()) {
          weatherApi.applyForcedWeather(payload);
          toast('全服天氣已轉換：' + (WEATHER_TYPES[payload.type]?.label || '晴天') + (payload.type2 ? '＋' + (WEATHER_TYPES[payload.type2]?.label || payload.type2) : ''));
        }
      });
      announcementChannel.on('broadcast', { event: 'weather_summoned' }, ({ payload }) => {
        if (payload?.weather_type && payload?.ends_at) weatherApi.applyServerWeatherRow({ weather_type: payload.weather_type, weather_type_2: payload.weather_type_2, ends_at: payload.ends_at, summoned_by: payload.summoned_by, updated_at: payload.updated_at }, true);
      });
      announcementChannel.on('postgres_changes', { event: '*', schema: 'public', table: 'realm_weather_state' }, ({ new: row }) => {
        if (row) weatherApi.applyServerWeatherRow(row, true);
      });
      announcementChannel.subscribe((status, error) => {
        if (status === 'CHANNEL_ERROR' || status === 'TIMED_OUT') reportCloudRestriction(error);
      });
      return true;
    } catch (error) {
      announcementChannel = null;
      reportCloudRestriction(error);
      console.warn('Announcement channel unavailable', error);
      return false;
    }
  }

  function setupGlobalAnnouncements() {
    if (!supabaseClient || lifecycleListenerAttached) return false;
    lifecycleListenerAttached = true;
    const lifecycleWindow = globalThis.window;
    if (lifecycleWindow?.addEventListener) {
      const onLifecycleChange = event => {
        const state = event?.detail || getCloudLifecycleState();
        if (state.status === 'ready' && state.userId === getCurrentUser()?.id) startGlobalAnnouncements();
        else stopGlobalAnnouncements();
      };
      lifecycleWindow.addEventListener(CLOUD_LIFECYCLE_EVENT, onLifecycleChange);
      onLifecycleChange({ detail: getCloudLifecycleState() });
    } else {
      startGlobalAnnouncements();
    }
    return true;
  }

  async function broadcastRareRoll(d, weatherType = 'sunny') {
    const baseDen = Number(d?.den);
    if (!d || !Number.isFinite(baseDen) || baseDen < RARE_ROLL_ANNOUNCEMENT_MIN_DENOMINATOR) return;
    // 故障骰在地獄天氣下，百萬至一億分母的實際權重提升 4%；公告與歷史紀錄顯示有效分母。
    const den = weatherType === 'hell' && d.glitchBonus && baseDen >= 1000000 && baseDen <= 100000000
      ? Math.floor(baseDen / 1.04)
      : baseDen;
    const state = getState();
    const currentUser = getCurrentUser();
    const at = Date.now();
    addGlobalAnnouncement(state.name, den, at, d.name);
    if (announcementChannel && isCloudSessionReady()) {
      announcementChannel.send({ type: 'broadcast', event: 'rare_roll', payload: { name: state.name || '', den, diceName: d.name, at } })
        .catch(error => reportCloudRestriction(error));
    }
    if (currentUser && supabaseClient && isCloudSessionReady()) {
      const record = { user_id: currentUser.id, username: (state.name || '玩家').slice(0, 20), dice_name: d.name, den };
      try {
        const { error } = await supabaseClient.from('roll_announcements').insert(record);
        if (error) throw error;
      } catch (error) {
        reportCloudRestriction(error);
        console.error('Rare roll history insert failed', error);
        toast('稀有擲骰紀錄未能寫入雲端：' + (error.message || '請檢查資料表權限'));
      }
    }
  }
  function getAnnouncementChannel() { return announcementChannel; }

  return {
    addGlobalAnnouncement,
    triggerWeatherSurge,
    announceWeatherSummon,
    showSecretPetMarquee,
    showPetFusionMarquee,
    recordPetFusion,
    loadAdminPetFusionLogs,
    setupGlobalAnnouncements,
    broadcastRareRoll,
    getAnnouncementChannel
  };
}
