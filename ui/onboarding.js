/** Short first-login guide; the extra-systems index is read from live navigation. */
const STEPS = [
  {
    title: '開始擲骰',
    kicker: '01 · ROLL',
    body: '按「擲骰」獲得骰子，也能開啟「自動擲骰」。運氣會影響部分稀有骰的抽取權重。',
    tip: '留意目前天氣、運氣加成與背包容量。'
  },
  {
    title: '管理背包',
    kicker: '02 · INVENTORY',
    body: '在背包鎖定收藏或出售骰子，也能擴充容量；自動出售可在大廳設定。',
    tip: '重要收藏先鎖定，避免誤售。'
  },
  {
    title: '圖鑑與工坊',
    kicker: '03 · COLLECTION',
    body: '圖鑑記錄骰子、天氣與寵物收藏；工坊可製作手套、藥水及道具。',
    tip: '材料需求與效果以各系統頁面顯示為準。'
  },
  {
    title: '探索其他系統',
    kicker: '04 · EXPLORE',
    body: '從「更多」進入其他玩法與功能。',
    tip: '新功能會自動列在這裡；詳細規則以遊戲內最新說明為準。'
  }
];

const CORE_PAGES = new Set(['roll', 'inventory', 'codex', 'workshop', 'admin']);

export function setupOnboardingUI({ documentRef = document, getCurrentUser, isAdmin, toast }) {
  let index = 0;
  let previewMode = false;
  const overlay = documentRef.getElementById('onboardingOverlay');
  const el = id => documentRef.getElementById(id);

  function markSeen() {
    const user = getCurrentUser();
    if (!previewMode && user?.id) {
      try { localStorage.setItem('diceRealmTutorialSeen_v2_' + user.id, '1'); } catch {}
    }
  }

  function close() {
    if (!overlay) return;
    markSeen();
    overlay.hidden = true;
    documentRef.body.classList.remove('tutorial-open');
    previewMode = false;
  }

  function getExtraSystemNames() {
    const seen = new Set();
    return [...documentRef.querySelectorAll('#mobileNav [data-page], #sideNav [data-page]')]
      .filter(button => !button.hidden && !CORE_PAGES.has(button.dataset.page))
      .map(button => ({ id: button.dataset.page, name: button.querySelector('.nav-item-label')?.textContent?.trim() || button.textContent.trim() }))
      .filter(item => item.name && !seen.has(item.id) && seen.add(item.id))
      .map(item => item.name);
  }

  function render() {
    const step = STEPS[index];
    el('onboardingKicker').textContent = step.kicker;
    el('onboardingTitle').textContent = step.title;
    const extraNames = index === STEPS.length - 1 ? getExtraSystemNames() : [];
    el('onboardingBody').textContent = index === STEPS.length - 1 && extraNames.length
      ? step.body + ' 可用功能：' + extraNames.join('、') + '。'
      : step.body;
    el('onboardingTip').textContent = step.tip;
    el('onboardingCounter').textContent = (index + 1) + ' / ' + STEPS.length;
    el('onboardingProgress').style.width = ((index + 1) / STEPS.length * 100) + '%';
    el('onboardingPrevious').disabled = index === 0;
    el('onboardingNext').textContent = index === STEPS.length - 1 ? '開始探索' : '下一步';
  }

  function show({ preview = false } = {}) {
    if (!getCurrentUser()) {
      toast('請先登入再查看新手教學');
      return false;
    }
    if (preview && !isAdmin()) {
      toast('沒有管理員權限');
      return false;
    }
    previewMode = preview;
    index = 0;
    render();
    overlay.hidden = false;
    documentRef.body.classList.add('tutorial-open');
    return true;
  }

  function maybeShowForCurrentUser() {
    const user = getCurrentUser();
    if (!user?.id || !overlay) return false;
    try {
      if (localStorage.getItem('diceRealmTutorialSeen_v2_' + user.id) === '1') return false;
    } catch {}
    return show();
  }

  el('onboardingPrevious').addEventListener('click', () => {
    if (index > 0) { index--; render(); }
  });
  el('onboardingNext').addEventListener('click', () => {
    if (index === STEPS.length - 1) { close(); return; }
    index++;
    render();
  });
  el('onboardingClose').addEventListener('click', close);
  el('onboardingSkip').addEventListener('click', close);
  const replayTutorialButton = el('replayTutorialBtn');
  const replayTutorialHandler = () => { show(); toast('新手教學已開啟'); };
  replayTutorialButton.addEventListener('click', replayTutorialHandler);
  const onDocumentClick = event => {
    const target = event.target?.closest?.('#replayTutorialBtn');
    if (!target || target === replayTutorialButton) return;
    event.preventDefault();
    replayTutorialHandler();
  };
  documentRef.addEventListener?.('click', onDocumentClick, true);
  el('adminTutorialTestBtn').addEventListener('click', () => show({ preview: true }));

  return { show, close, maybeShowForCurrentUser };
}
