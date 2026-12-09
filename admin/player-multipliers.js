const DEFAULTS = Object.freeze({
  luck_percent: 0,
  speed_percent: 0,
  fusion_percent: 0,
  money_multiplier: 0
});

const FIELDS = [
  { key: 'luck_percent', label: '幸運倍率', suffix: '%', rangeId: 'adminMultiplierLuckRange', numberId: 'adminMultiplierLuckValue', outputId: 'adminMultiplierLuckOutput' },
  { key: 'speed_percent', label: '抽骰速度', suffix: '%', rangeId: 'adminMultiplierSpeedRange', numberId: 'adminMultiplierSpeedValue', outputId: 'adminMultiplierSpeedOutput' },
  { key: 'fusion_percent', label: '融合倍率', suffix: '%', rangeId: 'adminMultiplierFusionRange', numberId: 'adminMultiplierFusionValue', outputId: 'adminMultiplierFusionOutput' },
  { key: 'money_multiplier', label: '金錢倍率', suffix: 'x', rangeId: 'adminMultiplierMoneyRange', numberId: 'adminMultiplierMoneyValue', outputId: 'adminMultiplierMoneyOutput' }
];

export function createAdminPlayerMultiplierUI({
  documentRef = document,
  adminApi,
  isAdmin,
  getCurrentUser = () => null,
  refreshCoinBoosts = async () => false,
  restartAutoInterval = () => {},
  render = () => {},
  toast = () => {},
  confirmAction = message => globalThis.confirm(message),
  escapeHTML = value => String(value ?? '').replace(/[&<>"']/g, char => ({
    '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;'
  }[char]))
}) {
  const byId = id => documentRef?.getElementById(id);
  const target = byId('adminMultiplierTarget');
  const search = byId('adminMultiplierSearch');
  const status = byId('adminMultiplierStatus');
  const history = byId('adminMultiplierHistory');
  const duration = byId('adminMultiplierDuration');
  const saveButton = byId('adminMultiplierSave');
  const resetButton = byId('adminMultiplierReset');
  let loadedTargetId = '';
  let busy = false;

  function readSettings() {
    const settings = {};
    for (const field of FIELDS) {
      const input = byId(field.numberId);
      const value = Number(input?.value);
      if (!Number.isInteger(value) || value < 0 || value > 600) {
        throw new Error(field.label + '必須介於 0 至 600');
      }
      settings[field.key] = value;
    }
    return settings;
  }

  function setField(field, rawValue) {
    const value = Math.max(0, Math.min(600, Math.round(Number(rawValue) || 0)));
    const range = byId(field.rangeId);
    const number = byId(field.numberId);
    const output = byId(field.outputId);
    if (range) range.value = String(value);
    if (number) number.value = String(value);
    if (output) output.textContent = field.key === 'money_multiplier'
      ? (value === 0 ? '0x（原始收益 x1）' : 'x' + value)
      : value + '%';
  }

  function applySettings(settings = DEFAULTS) {
    for (const field of FIELDS) setField(field, settings[field.key] ?? 0);
  }

  function settingsSummary(settings = {}) {
    return FIELDS.map(field => {
      const value = Number(settings[field.key]) || 0;
      return field.label + ' ' + (field.key === 'money_multiplier' ? (value === 0 ? '0x（原始收益 x1）' : 'x' + value) : value + '%');
    }).join('、');
  }

  function renderHistory(rows) {
    if (!history) return;
    if (!Array.isArray(rows) || rows.length === 0) {
      history.innerHTML = '<div class="empty">尚無倍率修改紀錄。</div>';
      return;
    }
    history.innerHTML = rows.map(row => {
      const when = row.created_at ? new Date(row.created_at).toLocaleString('zh-TW') : '時間未知';
      const before = settingsSummary(row.before_settings || {});
      const after = settingsSummary(row.after_settings || {});
      return '<article class="admin-multiplier-audit-row"><div><strong>' + escapeHTML(when) + '</strong><span class="mini">管理員：' + escapeHTML(row.admin_email || '未知') + '</span></div><div class="mini">修改前：' + escapeHTML(before) + '</div><div class="mini">修改後：' + escapeHTML(after) + '</div></article>';
    }).join('');
  }

  async function load() {
    if (!isAdmin?.()) {
      if (status) status.textContent = '沒有管理員權限。';
      return false;
    }
    const targetUserId = String(target?.value || '').trim();
    if (!targetUserId) {
      loadedTargetId = '';
      applySettings(DEFAULTS);
      renderHistory([]);
      if (status) status.textContent = '請先選擇玩家。';
      return false;
    }
    if (targetUserId === '__all__') {
      loadedTargetId = '__all__';
      applySettings(DEFAULTS);
      renderHistory([]);
      if (status) status.textContent = '目前模式：全部玩家。儲存時會套用到目前所有已註冊帳號；此處數值不代表每位玩家原有設定。';
      return true;
    }
    loadedTargetId = '';
    if (status) status.textContent = '正在讀取玩家倍率…';
    try {
      const result = await adminApi({ action: 'player_multipliers_get', targetUserId });
      if (result?.success !== true) throw new Error(result?.error || '讀取玩家倍率失敗');
      if (String(target?.value || '') !== targetUserId) return false;
      applySettings(result.settings || DEFAULTS);
      renderHistory(result.history || []);
      loadedTargetId = targetUserId;
      const expiryText = result.expires_at
        ? '；到期時間：' + new Date(result.expires_at).toLocaleString('zh-TW')
        : '；永久生效';
      if (status) status.textContent = '目前玩家：' + (result.username || '玩家') + '。四項設定已載入' + expiryText + '。';
      return true;
    } catch (error) {
      if (status) status.textContent = error?.message || '讀取玩家倍率失敗';
      toast(error?.message || '讀取玩家倍率失敗');
      return false;
    }
  }

  async function save() {
    if (busy) return false;
    if (!isAdmin?.()) {
      if (status) status.textContent = '沒有管理員權限。';
      return false;
    }
    const targetUserId = String(target?.value || '').trim();
    if (!targetUserId) {
      if (status) status.textContent = '請先選擇玩家。';
      return false;
    }
    if (loadedTargetId !== targetUserId) {
      if (status) status.textContent = '玩家已切換，請先重新載入設定。';
      return false;
    }
    let settings;
    try { settings = readSettings(); }
    catch (error) {
      if (status) status.textContent = error.message;
      return false;
    }
    const durationHours = Number(duration?.value ?? 0);
    if (!Number.isInteger(durationHours) || durationHours < 0 || durationHours > 720) {
      if (status) status.textContent = '請選擇有效的生效時間。';
      return false;
    }
    busy = true;
    if (saveButton) saveButton.disabled = true;
    if (resetButton) resetButton.disabled = true;
    if (status) status.textContent = '正在儲存倍率設定…';
    try {
      const allPlayers = targetUserId === '__all__';
      const result = await adminApi(allPlayers
        ? { action: 'player_multipliers_set_all', settings, durationHours }
        : { action: 'player_multipliers_set', targetUserId, settings, durationHours });
      if (result?.success !== true) throw new Error(result?.error || '伺服器未確認倍率設定');
      applySettings(result.settings || settings);
      loadedTargetId = targetUserId;
      const expiryText = result.expires_at
        ? '；到期時間：' + new Date(result.expires_at).toLocaleString('zh-TW')
        : '；永久生效';
      if (status) status.textContent = allPlayers
        ? '已套用到 ' + Number(result.affected_count || 0).toLocaleString('zh-TW') + ' 位玩家：' + settingsSummary(result.settings || settings) + expiryText
        : '已儲存：' + settingsSummary(result.settings || settings) + expiryText;
      const currentUserId = String(getCurrentUser()?.id || '');
      if (allPlayers || currentUserId === targetUserId) {
        await refreshCoinBoosts(true);
        restartAutoInterval();
        render();
      }
      if (!allPlayers) await load();
      toast(allPlayers ? '已套用全部玩家倍率設定' : '玩家倍率設定已儲存');
      return true;
    } catch (error) {
      if (status) status.textContent = error?.message || '儲存倍率失敗';
      toast(error?.message || '儲存倍率失敗');
      return false;
    } finally {
      busy = false;
      if (saveButton) saveButton.disabled = false;
      if (resetButton) resetButton.disabled = false;
    }
  }

  for (const field of FIELDS) {
    byId(field.rangeId)?.addEventListener('input', event => setField(field, event.currentTarget.value));
    byId(field.numberId)?.addEventListener('input', event => {
      const input = event.currentTarget;
      if (input.value === '') return;
      const value = Number(input.value);
      if (Number.isFinite(value)) setField(field, value);
    });
    byId(field.numberId)?.addEventListener('change', event => setField(field, event.currentTarget.value));
  }

  target?.addEventListener('change', () => { loadedTargetId = ''; load(); });
  byId('adminMultiplierAllPlayers')?.addEventListener('click', () => {
    if (!isAdmin?.() || !target) return;
    target.value = '__all__';
    loadedTargetId = '';
    load();
  });
  search?.addEventListener('input', () => {
    const needle = String(search.value || '').trim().toLocaleLowerCase();
    for (const option of Array.from(target?.options || [])) {
      if (!option.value) continue;
      option.hidden = Boolean(needle) && !((option.textContent || '').toLocaleLowerCase().includes(needle) || option.value.toLocaleLowerCase().includes(needle));
    }
  });
  byId('adminPlayerMultiplierFold')?.addEventListener('toggle', () => {
    if (byId('adminPlayerMultiplierFold')?.open) load();
  });
  saveButton?.addEventListener('click', save);
  resetButton?.addEventListener('click', async () => {
    if (!isAdmin?.()) {
      if (status) status.textContent = '沒有管理員權限。';
      return;
    }
    const allPlayers = String(target?.value || '') === '__all__';
    if (!confirmAction(allPlayers
      ? '確定將目前所有已註冊玩家的四項倍率永久恢復為 0（原始遊戲設定）？'
      : '確定將這位玩家的四項倍率永久恢復為 0（原始遊戲設定）？')) return;
    if (duration) duration.value = '0';
    applySettings(DEFAULTS);
    await save();
  });

  return { load, save, applySettings, readSettings };
}
