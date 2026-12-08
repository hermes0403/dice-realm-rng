const RARITY_MULTIPLIERS = [
  ['初始', 1], ['稀有', 1.2], ['傳奇', 1.4],
  ['神話', 2], ['秘密', 3], ['永恆', 5]
];

const REWARD_PACKAGES = [
  { rank: '第 1 名', rankClass: 'rank-1', items: [['獅子王（黃金）', 'lion_king_mythic', 'golden'], ['天堂藥水 II', 'assets/items/potion-heaven-ii.svg', ''], ['幸運藥水 III', 'assets/items/potion-luck-iii.svg', '']] },
  { rank: '第 2 名', rankClass: 'rank-2', items: [['獅子王', 'lion_king_mythic', ''], ['天堂藥水 II', 'assets/items/potion-heaven-ii.svg', ''], ['幸運藥水 III', 'assets/items/potion-luck-iii.svg', '']] },
  { rank: '第 3 名', rankClass: 'rank-3', items: [['天堂藥水 II', 'assets/items/potion-heaven-ii.svg', ''], ['幸運藥水 III', 'assets/items/potion-luck-iii.svg', '']] },
  { rank: '第 4 名起', rankClass: 'rank-4plus', items: [['天堂藥水 I', 'assets/items/potion-heaven-i.svg', ''], ['幸運藥水 III', 'assets/items/potion-luck-iii.svg', '']] }
];

export function createGuildCompetitionUI({ supabaseClient, getCurrentUser, getPetImage = () => null, isAdmin = () => false, refreshCloudSave = async () => {}, refreshHeavenPotionState = async () => {}, documentRef = document, toast = () => {} }) {
  const page = () => documentRef.getElementById('page-guild-competition');
  const mobileNav = () => documentRef.getElementById('mobileNav');
  const sideNav = () => documentRef.getElementById('sideNav');
  let originalMobileNav = '';
  let originalSideNav = '';
  let activeTab = 'activity';
  let loading = false;
  let isOpen = false;
  let previousPageId = 'page-roll';
  let previousNavPage = 'roll';
  let scoreChannel = null;
  let scoreRefreshBusy = false;
  let scoreRefreshQueued = false;

  async function rpc(name, args = {}) {
    if (!supabaseClient) throw new Error('雲端服務暫時無法使用');
    const { data, error } = await supabaseClient.rpc(name, args);
    if (error) throw error;
    return data;
  }

  function escape(value) {
    return String(value ?? '').replace(/[&<>"']/g, char => ({
      '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;'
    })[char]);
  }

  function switchNavigation() {
    if (isOpen) return;
    if (mobileNav()) {
      originalMobileNav = mobileNav().innerHTML;
      mobileNav().innerHTML = navMarkup(true);
    }
    if (sideNav()) {
      originalSideNav = sideNav().innerHTML;
      sideNav().innerHTML = navMarkup(false);
    }
  }

  function navMarkup(mobile) {
    return '<div class="guild-competition-nav" aria-label="公會競賽導覽">' +
      '<button type="button" data-guild-competition-tab="activity" class="' + (activeTab === 'activity' ? 'active' : '') + '">活動主頁</button>' +
      '<button type="button" data-guild-competition-tab="ranking" class="' + (activeTab === 'ranking' ? 'active' : '') + '">排行榜</button>' +
      '<button type="button" data-guild-competition-tab="gameplay" class="' + (activeTab === 'gameplay' ? 'active' : '') + '">玩法</button>' +
      '<button type="button" data-guild-competition-close>返回</button>' +
      '</div>';
  }

  function setPage(id) {
    documentRef.querySelectorAll('.page').forEach(node => node.classList.toggle('active', node.id === id));
    documentRef.querySelectorAll('[data-page]').forEach(node => node.classList.remove('active'));
    documentRef.getElementById('page-guild-competition')?.classList.add('active');
  }

  function close() {
    if (!isOpen) return;
    unsubscribeScoreUpdates();
    if (mobileNav()) mobileNav().innerHTML = originalMobileNav;
    if (sideNav()) sideNav().innerHTML = originalSideNav;
    documentRef.querySelectorAll('.page').forEach(node => node.classList.toggle('active', node.id === previousPageId));
    documentRef.querySelectorAll('#mobileNav [data-page], #sideNav [data-page]').forEach(node => {
      node.classList.toggle('active', node.dataset.page === previousNavPage);
    });
    documentRef.getElementById('page-guild-competition')?.classList.remove('active');
    isOpen = false;
    window.scrollTo({ top: 0, behavior: 'smooth' });
  }

  function rewardMarkup(competitionType = 'weight') {
    if (competitionType === 'rarest_dice') {
      const rewards = [
        { rank: '第 1 名', rankClass: 'rank-1', items: [['黃金餘燼龍', 'guild_rarest_gold_a'], ['天堂藥水 II', 'assets/items/potion-heaven-ii.svg'], ['天堂藥水 I', 'assets/items/potion-heaven-i.svg'], ['1500 XP', 'xp']] },
        { rank: '第 2 名', rankClass: 'rank-2', items: [['黃金餘燼龍', 'guild_rarest_gold_a'], ['天堂藥水 II', 'assets/items/potion-heaven-ii.svg'], ['天堂藥水 I', 'assets/items/potion-heaven-i.svg'], ['1000 XP', 'xp']] },
        { rank: '第 3 名', rankClass: 'rank-3', items: [['餘燼龍', 'guild_rarest_a'], ['天堂藥水 II', 'assets/items/potion-heaven-ii.svg'], ['700 XP', 'xp']] },
        { rank: '第 4 名', rankClass: 'rank-4plus', items: [['天堂藥水 II', 'assets/items/potion-heaven-ii.svg'], ['400 XP', 'xp']] },
        { rank: '第 5 名起', rankClass: 'rank-4plus', items: [['天堂藥水 I', 'assets/items/potion-heaven-i.svg'], ['100 XP', 'xp']] }
      ];
      return rewards.map(pack =>
        '<article class="guild-competition-reward"><div class="guild-competition-reward-rank ' + pack.rankClass + '">' + pack.rank + '</div>' +
        '<div class="guild-competition-reward-items">' + pack.items.map(([name, icon]) => {
          const isEmberDragonReward = icon === 'guild_rarest_gold_a' || icon === 'guild_rarest_a' || icon === 'guild_rarest_diamond_a';
          const emberDragonFilter = icon === 'guild_rarest_gold_a'
            ? 'sepia(1) saturate(1.8) hue-rotate(350deg) brightness(1.12) contrast(1.06)'
            : icon === 'guild_rarest_diamond_a'
              ? 'hue-rotate(165deg) saturate(1.5) brightness(1.16) contrast(1.08)'
              : 'none';
          const image = icon === 'xp'
            ? '<span class="guild-competition-reward-xp" aria-label="' + escape(name) + '">XP</span>'
            : '<img class="guild-competition-reward-image" src="' + escape(isEmberDragonReward ? './assets/pets/ember-dragon.webp?v=20261208-ember-dragon-art-v2' : icon) + '" style="' + (isEmberDragonReward ? 'filter:' + emberDragonFilter : '') + '" alt="" aria-hidden="true" loading="lazy">';
          return '<div class="guild-competition-reward-item">' + image + '<small>' + escape(name) + '</small></div>';
        }).join('') + '</div></article>'
      ).join('');
    }
    return REWARD_PACKAGES.map(pack =>
      '<article class="guild-competition-reward"><div class="guild-competition-reward-rank ' + pack.rankClass + '">' + pack.rank + '</div>' +
      '<div class="guild-competition-reward-items">' + pack.items.map(([name, icon, variant]) => {
        const isLion = icon === 'lion_king_mythic';
        const income = variant === 'golden' ? 4800 : 4000;
        const imageSrc = isLion ? (getPetImage?.(variant === 'golden' ? 'lion_king_golden' : icon) || 'assets/pets/lion-king.svg') : icon;
        const image = isLion
          ? '<button type="button" class="guild-competition-reward-pet" data-guild-reward-income="' + income + '" data-guild-reward-name="' + escape(name) + '" aria-label="查看' + escape(name) + '每秒收益"><img class="guild-competition-reward-image" src="' + escape(imageSrc) + '" data-pet-fallback="lion-king" alt="" aria-hidden="true" loading="lazy"></button>'
          : '<img class="guild-competition-reward-image" src="' + icon + '" alt="" aria-hidden="true" loading="lazy">';
        return '<div class="guild-competition-reward-item' + (isLion ? ' is-lion' : '') + (variant === 'golden' ? ' is-golden' : '') + '">' +
          image + '<small>' + escape(name) + '</small></div>';
      }).join('') + '</div></article>'
    ).join('');
  }

  function isRarestDiceCompetition(eventOrData) {
    const event = eventOrData?.event || eventOrData || {};
    const type = event.competition_type || event.event_type || event.type;
    if (['rarest_dice', 'guild_rarest_dice'].includes(type)) return true;
    // A settled/cancelled legacy weight event is history, not the current competition.
    // When there is no current event, the competition hub defaults to rarest dice.
    return !['active', 'scheduled', 'ended'].includes(event.status);
  }

  function isLegacySettledWeightEvent(event) {
    const type = event?.competition_type || event?.event_type || event?.type;
    return ['settled', 'cancelled'].includes(event?.status) && !['rarest_dice', 'guild_rarest_dice'].includes(type);
  }

  function memberRowsMarkup(members, competitionType) {
    return members.map(member => {
      const score = Number(member.best_denominator ?? member.best_score) || 0;
      const detail = competitionType === 'rarest_dice'
        ? '<small>' + escape(member.best_dice_name || member.dice_name || (score ? '稀有骰子' : '尚無紀錄')) +
          (score ? '・1/' + score.toLocaleString('en-US') : '') + '</small>'
        : '';
      return '<div class="guild-competition-member"><span>' + escape(member.username || '玩家') + detail + '</span><b>' +
        score.toLocaleString('en-US') + ' 分</b></div>';
    }).join('');
  }

  function renderActivity(data) {
    const event = data?.event || {};
    const isLegacySettledWeight = isLegacySettledWeightEvent(event);
    const displayEvent = isLegacySettledWeight ? {} : event;
    const competitionType = isRarestDiceCompetition(event) ? 'rarest_dice' : 'weight';
    const isRarestDice = competitionType === 'rarest_dice';
    const personal = isLegacySettledWeight ? {} : (data?.personal || {});
    const members = isLegacySettledWeight ? [] : (Array.isArray(data?.members) ? data.members : []);
    const guild = data?.guild || null;
    const pendingRewards = Math.max(0, Number(data?.pending_rewards_count) || 0);
    const stateText = displayEvent.status === 'active' ? '競賽進行中'
      : displayEvent.status === 'scheduled' ? '即將開始'
        : displayEvent.status === 'settled' ? '競賽已結算' : displayEvent.status === 'ended' ? '競賽已結束，等待結算' : '尚未開放';
    const endDate = displayEvent.ends_at ? new Date(displayEvent.ends_at) : null;
    const endTimeText = endDate && Number.isFinite(endDate.getTime())
      ? new Intl.DateTimeFormat('zh-TW', {
          timeZone: 'Asia/Taipei', month: 'numeric', day: 'numeric',
          hour: '2-digit', minute: '2-digit', hour12: false
        }).format(endDate)
      : '';
    const endTimeMarkup = endTimeText
      ? '<small class="guild-competition-end-time">結束時間：' + escape(endTimeText) + '</small>'
      : '';
    const score = Number(personal.best_denominator ?? personal.best_score) || 0;
    const guildScore = isLegacySettledWeight ? 0 : (Number(data?.guild_total_score) || 0);
    const bestDiceName = personal.best_dice_name || personal.dice_name || '';
    const memberRows = memberRowsMarkup(members, competitionType);
    const heading = isRarestDice ? '公會稀有骰子競賽' : '公會重量競賽';
    page().innerHTML = '<div class="guild-competition-heading"><div><div class="eyebrow">' +
      (isRarestDice ? 'GUILD RAREST DICE COMPETITION' : 'GUILD WEIGHT COMPETITION') + '</div>' +
      '<h2>活動主頁</h2><p>' + heading + '・' + stateText + '</p>' + endTimeMarkup + '</div><span class="guild-competition-status">' + stateText + '</span></div>' +
      '<section class="card guild-competition-panel"><h3>我的競賽紀錄</h3>' +
      (guild ? '<div class="guild-competition-stats"><div><small>' + (isRarestDice ? '個人最高分母' : '個人最高分') + '</small><b data-guild-personal-score>' + score.toLocaleString('en-US') + '</b>' +
        (isRarestDice ? '<small data-guild-personal-dice>' + (score ? escape(bestDiceName || '稀有骰子') + '・1/' + score.toLocaleString('en-US') : '尚無紀錄') + '</small>' : '') + '</div>' +
        '<div><small>公會總分</small><b data-guild-total-score>' + guildScore.toLocaleString('en-US') + '</b></div></div>' +
        '<div class="guild-competition-member-list" data-guild-member-list>' + (memberRows || '<p class="mini">目前沒有成員成績。</p>') + '</div>'
        : '<p class="mini">目前尚未加入公會，加入公會後即可參與競賽。</p><button type="button" class="primary" data-guild-find>尋找／建立公會</button>') +
      (pendingRewards ? '<div class="guild-competition-claim"><button type="button" class="primary" data-guild-competition-claim>領取競賽獎勵（' + pendingRewards + '）</button></div>' : '') +
      adminControlsMarkup(event, data) +
      '</section>';
  }

  function renderGameplay(competitionType = 'rarest_dice') {
    if (competitionType === 'rarest_dice') {
      page().innerHTML = '<div class="guild-competition-heading"><div><div class="eyebrow">HOW TO PLAY</div>' +
        '<h2>競賽玩法</h2><p>公會稀有骰子競賽規則</p></div></div>' +
        '<section class="card guild-competition-panel"><h3>活動規則</h3><div class="guild-competition-rule-list">' +
        '<p><b>1. 僅計算活動期間的擲骰</b><span>活動正式開始後成功擲出的骰子才符合紀錄時間。</span></p>' +
        '<p><b>2. 天堂藥水 I、II、III 不列入計分</b><span>擲骰當下啟用任一種天堂藥水，該次結果不計分。</span></p>' +
        '<p><b>3. 每人只保留最稀有紀錄</b><span>以骰子正式機率分母作為分數，例如 1/16,384 得 16,384 分；新紀錄必須高於個人原紀錄。</span></p>' +
        '<p><b>4. 公會總分累加</b><span>公會總分為目前有效成員個人最高分的總和，依總分由高至低排名。</span></p>' +
        '<p><b>5. 成員異動會重新計算</b><span>成員退出公會後，該成員對原公會的有效分數歸零。</span></p>' +
        '</div></section>' +
        '<section class="card guild-competition-panel"><h3>計分範例</h3>' +
        '<p>玩家 A 擲出 1/2,048 得 2,048 分；玩家 B 擲出 1/16,384 得 16,384 分；玩家 C 擲出 1/1,024 得 1,024 分。</p>' +
        '<p class="mini">公會總分為 2,048 + 16,384 + 1,024 = 19,456 分。</p></section>';
      return;
    }
    const multipliers = RARITY_MULTIPLIERS.map(([name, value]) =>
      '<div class="guild-competition-multiplier"><span>' + name + '</span><b>×' + value + '</b></div>'
    ).join('');
    page().innerHTML = '<div class="guild-competition-heading"><div><div class="eyebrow">HOW TO PLAY</div>' +
      '<h2>競賽玩法</h2><p>了解計分方式與參賽規則</p></div></div>' +
      '<section class="card guild-competition-panel"><h3>活動規則</h3>' +
      '<div class="guild-competition-rule-list">' +
      '<p><b>1. 舊制成績依重量規則計算</b><span>競賽頁僅顯示既有紀錄與排名，不提供融合機操作。</span></p>' +
      '<p><b>2. 只計算個人最高分</b><span>每位成員只保留活動期間的最高成績，較低分數不會覆蓋原紀錄。</span></p>' +
      '<p><b>3. 公會分數累加</b><span>公會總分為目前有效成員的個人最高分加總，每個公會最多 4 人。</span></p>' +
      '<p><b>4. 成員異動會重新計算</b><span>成員退出公會後，該成員對原公會的競賽分數會歸零。</span></p>' +
      '<p><b>5. 自動出售不影響紀錄</b><span>寵物即使被自動出售，已保存的競賽最高分仍會保留。</span></p>' +
      '</div></section>' +
      '<section class="card guild-competition-panel"><h3>分數計算</h3>' +
      '<p>競賽分數 = 寵物重量（KG）× 稀有度倍率。</p>' +
      '<div class="guild-competition-multipliers">' + multipliers + '</div>' +
      '<p class="mini">例如：100 KG 的神話寵物，分數為 100 × 2 = 200 分。</p></section>';
  }

  function adminControlsMarkup(event, data) {
    if (!isAdmin()) return '';
    if (!event?.id || event.status === 'settled' || event.status === 'cancelled') {
      const scoringReady = data?.rarest_dice_scoring_ready === true;
      return '<div class="guild-competition-admin"><h4>管理員活動控制</h4>' +
        (scoringReady
          ? '<label>競賽結束時間<input type="datetime-local" data-guild-competition-end required></label><button type="button" class="primary" data-guild-competition-start>開始稀有骰子競賽</button>'
          : '<p class="mini">伺服器權威擲骰與藥水資格驗證尚未就緒，暫時不能開始稀有骰子競賽。</p>') +
        '</div>';
    }
    if (event.status === 'ended') return '<div class="guild-competition-admin"><h4>管理員活動控制</h4><button type="button" class="primary" data-guild-competition-settle="' + escape(event.id) + '">結算競賽並發放獎勵</button></div>';
    return '';
  }

  function renderRanking(payload) {
    const data = Array.isArray(payload) ? { guilds: payload } : (payload || {});
    const hasRarestDiceEvent = ['rarest_dice', 'guild_rarest_dice'].includes(
      data.competition_type || data.event_type || data.type
    );
    const competitionType = 'rarest_dice';
    const isRarestDice = true;
    // The ranking RPC can still return the last settled weight event. Keep those
    // records untouched in the database, but do not present them as a new dice ranking.
    const rows = hasRarestDiceEvent && Array.isArray(data.guilds) ? data.guilds : [];
    const items = rows.map((row, index) =>
      '<article class="guild-competition-rank-row' + (row.is_my_guild ? ' is-my-guild' : '') + '"><span class="guild-competition-rank-number">#' + (index + 1) + '</span>' +
      '<div><b>' + escape(row.guild_name || '未命名公會') + (row.is_my_guild ? ' <small class="guild-competition-my-label">我的公會</small>' : '') + '</b><small>' + Math.max(0, Number(row.member_count) || 0) + ' / 4 人</small></div>' +
      '<strong>' + (Number(row.total_score) || 0).toLocaleString('en-US') + ' 分</strong></article>'
    ).join('');
    const members = hasRarestDiceEvent && Array.isArray(data.my_guild_members) ? data.my_guild_members : [];
    const memberRows = memberRowsMarkup(members, competitionType);
    page().innerHTML = '<div class="guild-competition-heading"><div><div class="eyebrow">' +
      (isRarestDice ? 'GUILD RAREST DICE LEADERBOARD' : 'GUILD LEADERBOARD') + '</div>' +
      '<h2>公會稀有骰子競賽排行榜</h2><p>依公會有效成員的個人最高稀有骰子分母加總，由高至低排名</p></div></div>' +
      '<div class="guild-competition-ranking-layout"><div class="guild-competition-ranking-main">' +
      '<section class="card guild-competition-panel"><div class="guild-competition-ranking-list">' +
      (items || '<p class="mini">目前沒有競賽排名資料。</p>') + '</div></section>' +
      (data.my_guild_id ? '<section class="card guild-competition-panel"><h3>我的公會・成員貢獻</h3>' + (memberRows || '<p class="mini">目前沒有成員成績。</p>') + '</section>' : '') +
      '</div><aside class="card guild-competition-panel guild-competition-reward-sidebar"><h3>活動獎勵</h3>' +
      '' +
      '<div class="guild-competition-rewards">' + rewardMarkup(competitionType) + '</div></aside></div>';
  }

  async function refreshActivityScores() {
    if (!isOpen || activeTab !== 'activity') return;
    if (scoreRefreshBusy) { scoreRefreshQueued = true; return; }
    scoreRefreshBusy = true;
    try {
      const data = await rpc('guild_competition_get_overview');
      if (!isOpen || activeTab !== 'activity') return;
      const legacyWeightHistory = isLegacySettledWeightEvent(data?.event);
      const personal = page()?.querySelector('[data-guild-personal-score]');
      const guildTotal = page()?.querySelector('[data-guild-total-score]');
      const memberList = page()?.querySelector('[data-guild-member-list]');
      const personalScore = legacyWeightHistory ? 0 : (Number(data?.personal?.best_denominator ?? data?.personal?.best_score) || 0);
      const totalScore = legacyWeightHistory ? 0 : (Number(data?.guild_total_score) || 0);
      if (personal) personal.textContent = personalScore.toLocaleString('en-US');
      if (guildTotal) guildTotal.textContent = totalScore.toLocaleString('en-US');
      const personalDice = page()?.querySelector('[data-guild-personal-dice]');
      if (personalDice) {
        const denominator = legacyWeightHistory ? 0 : (Number(data?.personal?.best_denominator ?? data?.personal?.best_score) || 0);
        const name = data?.personal?.best_dice_name || data?.personal?.dice_name || '稀有骰子';
        personalDice.textContent = denominator ? name + '・1/' + denominator.toLocaleString('en-US') : '尚無紀錄';
      }
      if (memberList) {
        const members = legacyWeightHistory ? [] : (Array.isArray(data?.members) ? data.members : []);
        memberList.innerHTML = members.length
          ? memberRowsMarkup(members, 'rarest_dice')
          : '<p class="mini">目前沒有成員成績。</p>';
      }
    } catch (error) {
      console.debug('競賽即時成績更新失敗', error);
    } finally {
      scoreRefreshBusy = false;
      if (scoreRefreshQueued) {
        scoreRefreshQueued = false;
        void refreshActivityScores();
      }
    }
  }

  function subscribeScoreUpdates() {
    if (scoreChannel || !supabaseClient?.channel) return;
    try {
      scoreChannel = supabaseClient.channel('guild-competition-scores', {
        config: { private: false, broadcast: { self: false } }
      }).on('broadcast', { event: 'guild_score_changed' }, () => {
        void refreshActivityScores();
      }).subscribe(status => {
        if (status === 'CHANNEL_ERROR' || status === 'TIMED_OUT') {
          console.debug('競賽即時成績頻道暫時中斷');
        }
      });
    } catch (error) {
      scoreChannel = null;
      console.debug('競賽即時成績頻道無法建立', error);
    }
  }

  function unsubscribeScoreUpdates() {
    if (!scoreChannel) return;
    const channel = scoreChannel;
    scoreChannel = null;
    try { void supabaseClient.removeChannel(channel); }
    catch (error) { console.debug('競賽即時成績頻道關閉失敗', error); }
  }

  async function loadTab(tab) {
    if (loading) return;
    activeTab = tab;
    loading = true;
    page().innerHTML = '<section class="card"><p class="muted">正在載入競賽資料…</p></section>';
    try {
      if (tab === 'activity') {
        const data = await rpc('guild_competition_get_overview');
        if (!isOpen) return;
        renderActivity(data);
      } else if (tab === 'ranking') {
        const rows = await rpc('guild_competition_get_ranking');
        if (!isOpen) return;
        renderRanking(rows);
      } else {
        if (!isOpen) return;
        const overview = await rpc('guild_competition_get_overview');
        if (!isOpen) return;
        renderGameplay(isRarestDiceCompetition(overview?.event) ? 'rarest_dice' : 'weight');
      }
    } catch (error) {
      page().innerHTML = '<section class="card guild-competition-panel"><h3>競賽資料暫時無法載入</h3>' +
        '<p class="mini">' + escape(error?.message || '請稍後重試。') + '</p><button type="button" data-guild-competition-retry>重新載入</button></section>';
    } finally {
      loading = false;
      mobileNav()?.querySelectorAll('[data-guild-competition-tab]').forEach(button =>
        button.classList.toggle('active', button.dataset.guildCompetitionTab === activeTab));
      sideNav()?.querySelectorAll('[data-guild-competition-tab]').forEach(button =>
        button.classList.toggle('active', button.dataset.guildCompetitionTab === activeTab));
    }
  }

  async function open() {
    if (!getCurrentUser()) {
      toast('請先登入帳號才能參與公會競賽');
      return;
    }
    if (!isOpen) {
      previousPageId = documentRef.querySelector('.page.active')?.id || 'page-roll';
      previousNavPage = documentRef.querySelector('#mobileNav [data-page].active, #sideNav [data-page].active')?.dataset.page || 'roll';
      switchNavigation();
      isOpen = true;
    }
    setPage('page-guild-competition');
    subscribeScoreUpdates();
    await loadTab('activity');
  }

  function setup() {
    documentRef.addEventListener('click', event => {
      if (event.target.closest('[data-open-guild-competition]')) { void open(); return; }
      if (event.target.closest('[data-guild-competition-close]')) { close(); return; }
      const rewardPet = event.target.closest('[data-guild-reward-income]');
      if (rewardPet) {
        toast((rewardPet.dataset.guildRewardName || '獅子王') + '：' + (Number(rewardPet.dataset.guildRewardIncome) || 0) + '/s');
        return;
      }
      const tab = event.target.closest('[data-guild-competition-tab]');
      if (tab) { void loadTab(tab.dataset.guildCompetitionTab); return; }
      if (event.target.closest('[data-guild-competition-retry]')) { void loadTab(activeTab); return; }
      if (event.target.closest('[data-guild-competition-claim]')) {
        void rpc('guild_competition_claim_rewards').then(async result => {
          await refreshCloudSave();
          await refreshHeavenPotionState();
          toast('已領取 ' + (Number(result?.claimed_count) || 0) + ' 項競賽獎勵');
          return loadTab('activity');
        }).catch(error => toast(error?.message || '獎勵領取失敗'));
        return;
      }
      if (event.target.closest('[data-guild-competition-start]')) {
        const input = page().querySelector('[data-guild-competition-end]');
        if (!input?.value || !Number.isFinite(new Date(input.value).getTime())) { toast('請先設定競賽結束時間'); return; }
        void rpc('admin_start_guild_competition', {
          p_ends_at: new Date(input.value).toISOString(),
          p_competition_type: 'rarest_dice'
        })
          .then(() => { toast('公會稀有骰子競賽已開始'); return loadTab('activity'); })
          .catch(error => toast(error?.message || '競賽開始失敗'));
        return;
      }
      const settle = event.target.closest('[data-guild-competition-settle]');
      if (settle) {
        void rpc('admin_settle_guild_competition', { p_event_id: settle.dataset.guildCompetitionSettle })
          .then(() => { toast('競賽已結算，獎勵已送入領取清單'); return loadTab('activity'); })
          .catch(error => toast(error?.message || '競賽結算失敗'));
        return;
      }
      if (event.target.closest('[data-guild-find]')) {
        close();
        documentRef.querySelector('#mobileNav [data-page="guild"], #sideNav [data-page="guild"]')?.click();
      }
    });
    return true;
  }

  return { setup, open, close };
}
