/** Cloud leaderboard snapshot and rendering. */
export function createLeaderboardSystem({ supabaseClient, getCurrentUser, escapeHTML, format, compactNum }) {
  let refreshInFlight = null;
  let cachedAt = 0;
  let cachedUserId = null;
  let cachedSnapshot = null;
  const CACHE_TTL = 30000;

  function renderSnapshot(snapshot) {
    const local = document.getElementById('localRank');
    const rare = document.getElementById('rareRank');
    const money = document.getElementById('moneyRank');
    const mine = document.getElementById('myRankStrip');
    const rolls = Array.isArray(snapshot?.roll) ? snapshot.roll : [];
    const rares = Array.isArray(snapshot?.rare) ? snapshot.rare : [];
    const incomes = Array.isArray(snapshot?.income) ? snapshot.income : [];
    const myRank = snapshot?.my_rank || null;
    const name = x => escapeHTML(x.username || '玩家');
    const medal = i => i < 3 ? ['🥇', '🥈', '🥉'][i] : '#' + (i + 1);

    if (local) local.innerHTML = rolls.map((x, i) => `<div class="recipe"><div style="min-width:0;flex:1"><h3>${medal(i)} ${name(x)}</h3><p>已發現 ${format(x.unique_dice || 0)} 種骰子</p></div><span class="pill">${format(x.total_rolls || 0)} 次</span></div>`).join('') || '<div class="empty">目前還沒有排行榜資料，登入並擲骰後就會出現。</div>';
    if (rare) rare.innerHTML = rares.map((x, i) => `<div class="recipe"><div style="min-width:0;flex:1"><h3>${medal(i)} ${name(x)}</h3><p>累積擲骰 ${format(x.total_rolls || 0)} 次</p></div><span class="pill">1/${compactNum(x.rarest_den)}</span></div>`).join('') || '<div class="empty">還沒有人上傳稀有骰子紀錄。</div>';
    if (money) money.innerHTML = incomes.map((x, i) => `<div class="recipe"><div style="min-width:0;flex:1"><h3>${medal(i)} ${name(x)}</h3><p>每秒寵物收益</p></div><span class="pill">${format(x.pet_income_per_second || 0)}$/s</span></div>`).join('') || '<div class="empty">目前還沒有收益排行榜資料。</div>';

    if (mine) {
      const me = getCurrentUser()?.id;
      const rank = value => !me ? '登入後顯示' : Number(value) > 0 ? '第 ' + format(value) + ' 名' : '尚未上榜';
      mine.innerHTML = `<div class="my-rank-card"><span class="my-rank-label">🎲 累積擲骰</span><div class="my-rank-value">${rank(myRank?.roll_rank)}</div></div><div class="my-rank-card"><span class="my-rank-label">✦ 最稀有骰子</span><div class="my-rank-value">${rank(myRank?.rare_rank)}</div></div><div class="my-rank-card"><span class="my-rank-label">💸每秒收益</span><div class="my-rank-value">${rank(myRank?.income_rank)}</div></div>`;
    }
  }

  async function refreshLeaderboards(force = false) {
    const local = document.getElementById('localRank');
    const rare = document.getElementById('rareRank');
    const money = document.getElementById('moneyRank');
    if (!local || !rare || !money) return;
    if (!supabaseClient) {
      local.innerHTML = rare.innerHTML = money.innerHTML = '<div class="empty">雲端服務尚未載入，請重新整理。</div>';
      return;
    }

    const userId = getCurrentUser()?.id || null;
    if (refreshInFlight) return refreshInFlight;
    if (!force && cachedSnapshot && cachedUserId === userId && Date.now() - cachedAt < CACHE_TTL) {
      renderSnapshot(cachedSnapshot);
      return;
    }

    local.innerHTML = rare.innerHTML = money.innerHTML = '<div class="empty">正在更新排行榜…</div>';
    refreshInFlight = (async () => {
      try {
        const { data, error } = await supabaseClient.rpc('get_player_leaderboard_snapshot');
        if (error) throw error;
        if (!data || typeof data !== 'object') throw new Error('排行榜資料格式錯誤');
        if ((getCurrentUser()?.id || null) !== userId) return;
        cachedSnapshot = data;
        cachedUserId = userId;
        cachedAt = Date.now();
        renderSnapshot(data);
      } catch (error) {
        console.error('Leaderboard load failed', error);
        const message = error?.message ? `排行榜載入失敗：${escapeHTML(error.message)}` : '雲端排行榜暫時無法載入。';
        local.innerHTML = rare.innerHTML = money.innerHTML = `<div class="empty">${message}</div>`;
        const mine = document.getElementById('myRankStrip');
        if (mine) mine.querySelectorAll('.my-rank-value').forEach(x => x.textContent = '—');
      } finally {
        refreshInFlight = null;
      }
    })();
    return refreshInFlight;
  }

  return { refreshLeaderboards };
}
