import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile, readdir } from 'node:fs/promises';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { setupDisplayControls } from '../ui/display-controls.js';

function createFixture({ requestFullscreen, exitFullscreen, pwaFullscreen = false, secure = true, serviceWorker = true } = {}) {
  const buttonListeners = new Map();
  const documentListeners = new Map();
  const messages = [];
  const registrations = [];
  const button = {
    textContent: '',
    disabled: false,
    attributes: {},
    addEventListener(name, callback) { buttonListeners.set(name, callback); },
    removeEventListener(name) { buttonListeners.delete(name); },
    setAttribute(name, value) { this.attributes[name] = value; }
  };
  const documentRef = {
    documentElement: { requestFullscreen },
    fullscreenElement: null,
    exitFullscreen,
    getElementById(id) { return id === 'fullscreenToggleBtn' ? button : null; },
    addEventListener(name, callback) { documentListeners.set(name, callback); },
    removeEventListener(name) { documentListeners.delete(name); }
  };
  const windowRef = {
    isSecureContext: secure,
    navigator: {},
    matchMedia() { return { matches: pwaFullscreen }; }
  };
  const navigatorRef = serviceWorker ? {
    serviceWorker: {
      register: async (url, options) => {
        registrations.push({ url, options });
        return { scope: options.scope };
      }
    }
  } : {};
  return { button, buttonListeners, documentListeners, documentRef, windowRef, navigatorRef, messages, registrations, toast: message => messages.push(message) };
}

test('全螢幕按鈕可進入與退出原生全螢幕', async () => {
  const fixture = createFixture({
    requestFullscreen: async function(options) {
      this.options = options;
      fixture.documentRef.fullscreenElement = {};
    },
    exitFullscreen: async () => { fixture.documentRef.fullscreenElement = null; }
  });
  setupDisplayControls(fixture);
  assert.equal(fixture.button.textContent, '全螢幕');
  await fixture.buttonListeners.get('click')();
  assert.deepEqual(fixture.documentRef.documentElement.options, { navigationUI: 'hide' });
  assert.equal(fixture.button.textContent, '退出全螢幕');
  assert.equal(fixture.button.attributes['aria-pressed'], 'true');
  await fixture.buttonListeners.get('click')();
  assert.equal(fixture.button.textContent, '全螢幕');
  assert.equal(fixture.button.attributes['aria-pressed'], 'false');
});

test('瀏覽器不接受 navigationUI 選項時會重試一般全螢幕 API', async () => {
  let calls = 0;
  const fixture = createFixture({
    requestFullscreen: async function(options) {
      calls += 1;
      if (options) throw new TypeError('unsupported option');
      fixture.documentRef.fullscreenElement = {};
    }
  });
  setupDisplayControls(fixture);
  await fixture.buttonListeners.get('click')();
  assert.equal(calls, 2);
  assert.equal(fixture.button.textContent, '退出全螢幕');
});

test('不支援 Fullscreen API 時不會阻斷頁面，並提供簡短提示', async () => {
  const fixture = createFixture();
  setupDisplayControls(fixture);
  await fixture.buttonListeners.get('click')();
  assert.deepEqual(fixture.messages, ['此瀏覽器不支援全螢幕']);
});

test('PWA 已以 fullscreen 顯示時按鈕標示已啟用且不重複要求全螢幕', () => {
  const fixture = createFixture({ pwaFullscreen: true });
  setupDisplayControls(fixture);
  assert.equal(fixture.button.disabled, true);
  assert.equal(fixture.button.attributes['aria-pressed'], 'true');
});

test('僅在安全來源註冊 Service Worker，並使用專案根目錄 scope', async () => {
  const fixture = createFixture();
  const controls = setupDisplayControls(fixture);
  await controls.serviceWorkerReady;
  assert.equal(fixture.registrations.length, 1);
  assert.ok(fixture.registrations[0].url.includes('/sw.js?v=20261130-t0173-fusion-authoritative-sync'));
  assert.ok(fixture.registrations[0].options.scope.endsWith('/'));
  const insecure = createFixture({ secure: false });
  const blocked = setupDisplayControls(insecure);
  await blocked.serviceWorkerReady;
  assert.equal(insecure.registrations.length, 0);
});

test('PWA manifest 使用專案相對路徑、fullscreen 優先顯示模式與安裝圖示', async () => {
  const manifest = JSON.parse(await readFile(new URL('../manifest.webmanifest', import.meta.url), 'utf8'));
  assert.equal(manifest.start_url, './');
  assert.equal(manifest.scope, './');
  assert.equal(manifest.display, 'standalone');
  assert.deepEqual(manifest.display_override, ['fullscreen', 'standalone', 'minimal-ui']);
  assert.equal(manifest.orientation, 'any');
  assert.ok(manifest.icons.some(icon => icon.sizes === '192x192'));
  assert.ok(manifest.icons.some(icon => icon.sizes === '512x512'));
  for (const size of [192, 512]) {
    const png = await readFile(new URL(`../assets/pwa-icon-${size}.png`, import.meta.url));
    assert.equal(png.subarray(0, 8).toString('hex'), '89504e470d0a1a0a');
  }
});

test('缺少可選的驗證信按鈕不會中斷設定頁與寵物出售 UI 初始化', async () => {
  const script = await readFile(new URL('../script.js', import.meta.url), 'utf8');
  const worker = await readFile(new URL('../sw.js', import.meta.url), 'utf8');
  assert.match(script, /bindAuthClick\('authResendBtn'/);
  assert.match(script, /bindAuthClick\('authResetBtn'/);
  assert.match(script, /setupAccountActions\(\{/);
  assert.match(script, /setupDisplayControls\(\{/);
  assert.match(script, /setupPetSellingUI\(\{/);
  assert.match(worker, /ui\/pet-selling\.js\?v=20261129-t0167-pet-sale-selection-reset/);
});

test('首頁啟用 viewport-fit、安全區與設定頁全螢幕按鈕', async () => {
  const html = await readFile(new URL('../index.html', import.meta.url), 'utf8');
  assert.match(html, /viewport-fit=cover/);
  assert.match(html, /manifest\.webmanifest/);
  assert.match(html, /id="fullscreenToggleBtn"/);
  assert.match(html, /for="authUsernameSignupName">建立帳號名稱（3–20 字）/);
  const htmlScriptVersion = html.match(/script\.js\?v=([^'"]+)/)?.[1];
  const worker = await readFile(new URL('../sw.js', import.meta.url), 'utf8');
  const workerScriptVersion = worker.match(/\.\/script\.js\?v=([^'"]+)/)?.[1];
  assert.ok(htmlScriptVersion);
  assert.equal(workerScriptVersion, htmlScriptVersion);
  assert.match(html, /V1\.\d+/);
});

test('Service Worker 僅處理同源靜態資源與頁面導覽，不攔截 Supabase API', async () => {
  const worker = await readFile(new URL('../sw.js', import.meta.url), 'utf8');
  assert.match(worker, /url\.origin !== self\.location\.origin/);
  assert.match(worker, /request\.method !== 'GET'/);
  assert.match(worker, /request\.destination/);
  assert.match(worker, /\/rest\/v1\//);
  assert.match(worker, /\/auth\/v1\//);
  assert.match(worker, /\/functions\/v1\//);
});


test('手機版頂部額外避開狀態列，背包依可用寬度增加每行格數', async () => {
  const css = await readFile(new URL('../style.css', import.meta.url), 'utf8');
  assert.match(css, /padding-top:\s*calc\(env\(safe-area-inset-top, 0px\) \+ 18px\)/);
  assert.match(css, /#inventoryGrid\s*\{[\s\S]*?repeat\(auto-fill, minmax\(clamp\(64px, 12vw, 92px\), 1fr\)\)/);
  assert.match(css, /@media \(orientation: landscape\) and \(max-width: 1024px\)/);
  const withoutComments = css.replace(/\/\*[\s\S]*?\*\//g, '');
  let depth = 0;
  for (const char of withoutComments) {
    if (char === '{') depth += 1;
    if (char === '}') depth -= 1;
    assert.ok(depth >= 0, 'CSS closing brace must have a matching opening brace');
  }
  assert.equal(depth, 0, 'CSS blocks must all be closed');
});


test('橫向模式全頁縮放且保留歡迎文字，直向不套用全頁縮放', async () => {
  const css = await readFile(new URL('../style.css', import.meta.url), 'utf8');
  const landscape = css.slice(css.indexOf('T-0085 landscape correction: scale the entire game surface'));
  assert.match(landscape, /@media \(orientation: landscape\) and \(max-width: 1024px\) and \(max-height: 620px\)/);
  assert.match(landscape, /\.shell\s*\{[\s\S]*?zoom:\s*var\(--landscape-scale\)/);
  assert.match(landscape, /body\s*\{[\s\S]*?padding-top:\s*max\(42px, env\(safe-area-inset-top, 0px\)\)/);
  assert.match(landscape, /#page-roll\s*>\s*\.hero\s+#realmHeroWelcome\s*\{\s*display:\s*block !important/);
  assert.match(landscape, /--landscape-scale:\s*\.64/);
  assert.match(landscape, /--landscape-scale:\s*\.84/);
});


test('翡翠綠主題說明面板保留區塊配色，主頁骰子底框降低綠色飽和度', async () => {
  const css = await readFile(new URL('../style.css', import.meta.url), 'utf8');
  assert.match(css, /#page-roll\s*>\s*#realmHero\s*\{[\s\S]*?background:[\s\S]*?!important/);
  assert.match(css, /#page-codex\s*>\s*\.hero\s*\{[\s\S]*?background:[\s\S]*?!important/);
  assert.match(css, /#page-pets\s*>\s*\.hero\s*\{[\s\S]*?background:[\s\S]*?!important/);
  assert.match(css, /#page-event\s+#eventLockedPanel\s*\{[\s\S]*?background:[\s\S]*?!important/);
  assert.match(css, /#workshop-potions-panel\s+\.hero\s*\{[\s\S]*?background:[\s\S]*?!important/);
  assert.match(css, /#page-weather-summon\s+\.weather-summon-card\s*\{[\s\S]*?background:[\s\S]*?!important/);
  assert.match(css, /#page-roll\s*>\s*\.rollbox\s*>\s*\.dice\s*\{[\s\S]*?background:[\s\S]*?border-color:[\s\S]*?box-shadow:[\s\S]*?!important/);
});


test('V1.64 PWA 快取殼同步更新', async () => {
  const html = await readFile(new URL('../index.html', import.meta.url), 'utf8');
  const worker = await readFile(new URL('../sw.js', import.meta.url), 'utf8');
  const script = await readFile(new URL('../script.js', import.meta.url), 'utf8');
  assert.match(html, /V1.64/);
  const htmlScriptVersion = html.match(/script\.js\?v=([^'"]+)/)?.[1];
  const workerScriptVersion = worker.match(/\.\/script\.js\?v=([^'"]+)/)?.[1];
  assert.ok(htmlScriptVersion);
  assert.equal(workerScriptVersion, htmlScriptVersion);
  assert.match(worker, /CACHE_NAME = 'dice-realm-shell-v\d+\.\d+'/);
  assert.match(worker, /systems\/glitch-weather-drops\.js\?v=20261114-t0089-glitch-potion-drops/);
  assert.match(worker, /systems\/secret-pet-skills\.js\?v=20261122-secret-skill-swap-v1/);
  assert.match(worker, /data\/eternal-update\.js\?v=20261122-eternal-income-v1/);
  assert.match(worker, /assets\/pets\/eternal-dawn-guardian\.svg/);
  assert.match(worker, /assets\/pets\/eternal-starwish-deer\.svg/);
});

test('T-0093 道具工坊收納天氣轉換器，保留舊持有資料與每小時能力', async () => {
  const html = await readFile(new URL('../index.html', import.meta.url), 'utf8');
  const dice = await readFile(new URL('../data/dice.js', import.meta.url), 'utf8');
  const gloves = await readFile(new URL('../ui/gloves.js', import.meta.url), 'utf8');
  const navigation = await readFile(new URL('../ui/navigation.js', import.meta.url), 'utf8');
  const weather = await readFile(new URL('../systems/weather.js', import.meta.url), 'utf8');
  const gameState = await readFile(new URL('../core/game-state.js', import.meta.url), 'utf8');
  const script = await readFile(new URL('../script.js', import.meta.url), 'utf8');

  assert.match(html, /data-workshop-category="items">道具工坊/);
  const glovePanel = html.slice(html.indexOf('id="workshop-gloves-panel"'), html.indexOf('id="workshop-potions-panel"'));
  const itemPanelStart = html.indexOf('id="workshop-items-panel"');
  const itemPanel = html.slice(itemPanelStart, html.indexOf('</section>', itemPanelStart));
  assert.doesNotMatch(glovePanel, /weatherConvertPanel/);
  assert.match(itemPanel, /id="itemWorkshopList"/);
  assert.doesNotMatch(itemPanel, /ITEM WORKSHOP|打造改變天氣的工具|收集特殊天氣骰子/);
  assert.doesNotMatch(itemPanel, /weatherConvertPanel/);
  assert.match(gloves, /weather-converter-card/);
  assert.match(gloves, /itemWorkshopList/);
  assert.match(gloves, /id="weatherConvertBtn"/);
  assert.match(gloves, /data-craft="g7"/);

  assert.match(dice, /id:'g7',name:'天氣轉換器',icon:'🌦️',luck:0,speed:0/);
  assert.match(dice, /recipe:\[\['d39',1\],\['d42',1\],\['d47',1\],\['d51',1\],\['d55',1\]\]/);
  assert.match(gloves, /filter\(item => item\.id !== 'g0' && item\.id !== 'g7'\)/);
  assert.match(gloves, /60 \* 60 \* 1000/);
  assert.match(gloves, /state\.items\?\.g7/);
  assert.match(gloves, /supabaseClient\.rpc\('purchase_glove'/);
  assert.doesNotMatch(gloves, /from\('player_profiles'\)\.upsert/);
  assert.match(navigation, /workshop-items-panel/);
  assert.match(weather, /需要先啟用天氣轉換器/);
  assert.match(gameState, /G\.some\(g=>g\.id===key&&key!=='g7'\)\?key:legacyToCurrent\[key\]/);
  assert.match(gameState, /x\.equipped=\(equipped&&normalized\[equipped\]\)\?equipped:'g0'/);
  assert.match(script, /function currentGlove\(\)\{return S\.equipped==='g7'\?glove\('g0'\):glove\(S\.equipped\)\}/);
});

test('深色背景的次要文字與導覽不再使用深藍前景', async () => {
  const css = await readFile(new URL('../style.css', import.meta.url), 'utf8');
  const finalRules = css.slice(css.lastIndexOf('T-0075 final contrast pass:'));
  assert.match(finalRules, /--text:\s*#edf0ff/i);
  assert.match(finalRules, /--muted:\s*#c5d5e6/i);
  assert.match(finalRules, /color:\s*#c5d5e6\s*!important/i);
  assert.match(finalRules, /\.nav button:not\(\.active\)[\s\S]*?color:\s*#e8edf9\s*!important/i);
  assert.doesNotMatch(finalRules, /color:\s*#(?:0b1433|17203f|303d69)\b/i);
});


test('主頁最新骰子名稱清楚，成就顏色與五種天氣骰子門檻正確', async () => {
  const css = await readFile(new URL('../style.css', import.meta.url), 'utf8');
  const progression = await readFile(new URL('../systems/progression.js', import.meta.url), 'utf8');
  assert.match(css, /#page-roll\s*>\s*\.rollbox\s*>\s*\.result-name[\s\S]*?background:\s*#07111ee8\s*!important[\s\S]*?color:\s*#ffffff\s*!important/);
  assert.match(css, /\.achievement-rainCollect2\s*\{\s*--achievement-accent:\s*#63aaff/i);
  assert.match(css, /\.achievement-snowCollect2\s*\{\s*--achievement-accent:\s*#c7eeff/i);
  assert.match(css, /\.achievement-thunderCollect2\s*\{\s*--achievement-accent:\s*#ffe36b/i);
  assert.match(css, /\.achievement-crystalCollect2\s*\{\s*--achievement-accent:\s*#d59aff/i);
  assert.match(css, /\.achievement-hellCollect2\s*\{\s*--achievement-accent:\s*#ff806d/i);
  for (const weather of ['rain', 'snow', 'thunder', 'crystal', 'hell']) {
    assert.match(progression, new RegExp("weather==='" + weather + "'.*?\\.length>=5,'獲得 5 種"));
    assert.match(progression, new RegExp("weather==='" + weather + "'.*?\\.length,5\\)}/5 種"));
  }
  assert.match(progression, /achievement-\$\{id\}/);
});


test('T-0092 天氣收藏成就以目前進度顯示完成狀態，不顯示歷史完成標籤', async () => {
  const progression = await readFile(new URL('../systems/progression.js', import.meta.url), 'utf8');
  assert.match(progression, /isAchievementCompleteForDisplay\(id,desc,getState\(\)\.achievements\[id\]\)/);
  assert.match(progression, /if\(!a\)\{/);
  assert.doesNotMatch(progression, /已完成（歷史紀錄）/);
});

test('T-0092 自動出售說明縮短且批次按鈕固定同列', async () => {
  const html = await readFile(new URL('../index.html', import.meta.url), 'utf8');
  const css = await readFile(new URL('../style.css', import.meta.url), 'utf8');
  assert.match(html, /勾選擲到後要自動出售的骰子/);
  assert.doesNotMatch(html, /僅列出一般與天氣骰子，依常見到稀有排序/);
  assert.match(css, /#autoSellDiceOptions \.auto-sell-bulk-actions\{grid-column:1\/-1;display:grid;grid-template-columns:repeat\(2,minmax\(0,1fr\)\)/);
});

test('T-0096 管理員發放骰子後立即同步到自己的背包，圖鑑顯示零次抽取', async () => {
  const codex = await readFile(new URL('../ui/codex.js', import.meta.url), 'utf8');
  const admin = await readFile(new URL('../admin/ui-bindings.js', import.meta.url), 'utf8');
  const script = await readFile(new URL('../script.js', import.meta.url), 'utf8');
  assert.ok(codex.includes("discovered ? `抽到 ${format(rolls)} 次` : '???'"));
  assert.match(admin, /type==='aura'&&getCurrentUser\(\)\?\.id===targetUserId\)\{await applyPendingGrants\(true\);save\(\);await flushCloudSave\(\);render\(\);\}/);
  assert.match(script, /applyPendingGrants, save, flushCloudSave/);
});


test('T-0114 稀有骰子揭示會持續顯示，直到玩家確認才繼續', async () => {
  const html = await readFile(new URL('../index.html', import.meta.url), 'utf8');
  const dice = await readFile(new URL('../systems/dice.js', import.meta.url), 'utf8');
  const script = await readFile(new URL('../script.js', import.meta.url), 'utf8');
  const css = await readFile(new URL('../style.css', import.meta.url), 'utf8');
  const worker = await readFile(new URL('../sw.js', import.meta.url), 'utf8');

  assert.match(html, /id="rarityRevealContinue"[^>]*disabled>揭示中…/);
  assert.match(dice, /function waitForRevealDismiss\(overlay\)/);
  assert.match(dice, /button\.addEventListener\('click', finish, \{ once: true \}\)/);
  assert.match(dice, /event\.key !== 'Enter' && event\.key !== 'Escape'/);
  assert.match(dice, /await waitForRevealDismiss\(overlay\)/);
  assert.match(dice, /revealAwaitingDismiss/);
  assert.match(css, /\.rarity-reveal-continue/);
  assert.match(worker, /CACHE_NAME = 'dice-realm-shell-v\d+\.\d+'/);
  const diceModuleVersion = script.match(/from\s+['"]\.\/systems\/dice\.js\?v=([^'"]+)['"]/)?.[1];
  const workerDiceModuleVersion = worker.match(/\.\/systems\/dice\.js\?v=([^'"]+)/)?.[1];
  assert.ok(diceModuleVersion);
  assert.equal(workerDiceModuleVersion, diceModuleVersion);
});


test('T-0114 10,000–99,999 使用紫晶配色，1,000,000 以上先以黑幕中央多芒星揭示', async () => {
  const html = await readFile(new URL('../index.html', import.meta.url), 'utf8');
  const dice = await readFile(new URL('../systems/dice.js', import.meta.url), 'utf8');
  const css = await readFile(new URL('../style.css', import.meta.url), 'utf8');
  const worker = await readFile(new URL('../sw.js', import.meta.url), 'utf8');

  assert.match(html, /class="rarity-starburst" aria-hidden="true"/);
  assert.match(dice, /den >= 10000 && den < 100000 \? '#a98aff'/);
  assert.match(dice, /overlay\.classList\.toggle\('star-reveal', den >= 1000000\)/);
  assert.match(css, /\.rarity-overlay\.star-reveal\.blackout\{background:#000\}/);
  assert.match(css, /\.rarity-starburst::before/);
  assert.match(css, /@keyframes realmStarAppear/);
  assert.match(worker, /CACHE_NAME = 'dice-realm-shell-v\d+\.\d+'/);
  assert.match(worker, /20261126-t0139-account-isolation/);
});


test('T-0117 寵物出售摘要維持高對比，且首頁 HTML／CSS／JS 與 Service Worker 快取版本一致', async () => {
  const html = await readFile(new URL('../index.html', import.meta.url), 'utf8');
  const css = await readFile(new URL('../style.css', import.meta.url), 'utf8');
  const script = await readFile(new URL('../script.js', import.meta.url), 'utf8');
  const worker = await readFile(new URL('../sw.js', import.meta.url), 'utf8');

  assert.match(html, /style\.css\?v=20261129-t0169-compact-rewards-fusion/);
  assert.match(css, /#petSellModal \.pet-sell-dialog #petSellSummary\.pet-sell-summary/);
  assert.match(css, /padding-bottom:calc\(132px \/ var\(--landscape-scale, 1\) \+ env\(safe-area-inset-bottom, 0px\)\)!important/);
  assert.match(css, /-webkit-text-fill-color: #f3f5ff !important/);
  assert.match(css, /mix-blend-mode: normal !important/);
  assert.match(css, /opacity: 1 !important/);
  assert.match(worker, /CACHE_NAME = 'dice-realm-shell-v\d+\.\d+'/);
  assert.match(worker, /style\.css\?v=20261129-t0169-compact-rewards-fusion/);
  const htmlScriptVersion = html.match(/script\.js\?v=([^'"]+)/)?.[1];
  const workerScriptVersion = worker.match(/\.\/script\.js\?v=([^'"]+)/)?.[1];
  const guildModuleVersion = script.match(/await import\(['"]\.\/ui\/guild\.js\?v=([^'"]+)['"]\)/)?.[1];
  const workerGuildModuleVersion = worker.match(/\.\/ui\/guild\.js\?v=([^'"]+)/)?.[1];
  assert.ok(htmlScriptVersion);
  assert.equal(workerScriptVersion, htmlScriptVersion);
  assert.ok(guildModuleVersion);
  assert.equal(workerGuildModuleVersion, guildModuleVersion);
  assert.match(worker, /guild\.css\?v=20261128-guild-name-cosmetics/);
  assert.match(script, /ui\/inventory\.js\?v=20261126-t0142-inventory-selection/);
  assert.match(worker, /ui\/inventory\.js\?v=20261126-t0142-inventory-selection/);
  const displayControlsVersion = script.match(/from\s+['"]\.\/ui\/display-controls\.js\?v=([^'"]+)['"]/)?.[1];
  const workerDisplayControlsVersion = worker.match(/\.\/ui\/display-controls\.js\?v=([^'"]+)/)?.[1];
  const navigationVersion = script.match(/from\s+['"]\.\/ui\/navigation\.js\?v=([^'"]+)['"]/)?.[1];
  const workerNavigationVersion = worker.match(/\.\/ui\/navigation\.js\?v=([^'"]+)/)?.[1];
  assert.ok(displayControlsVersion);
  assert.equal(workerDisplayControlsVersion, displayControlsVersion);
  assert.equal(displayControlsVersion, '20261130-t0173-fusion-authoritative-sync');
  assert.match(script, /systems\/pets\.js\?v=20261130-t0173-fusion-authoritative-sync/);
  assert.match(worker, /systems\/pets\.js\?v=20261130-t0173-fusion-authoritative-sync/);
  assert.ok(navigationVersion);
  assert.equal(navigationVersion, '20261127-t0157-trade-navigation-cache');
  assert.equal(workerNavigationVersion, navigationVersion);
});


test('Service Worker 預先快取所有遊戲模組的完整相對匯入依賴', async () => {
  const root = fileURLToPath(new URL('../', import.meta.url));
  const sourceFiles = [];
  async function collect(directory) {
    for (const entry of await readdir(directory, { withFileTypes: true })) {
      const path = join(directory, entry.name);
      if (entry.isDirectory()) await collect(path);
      else if (/\.m?js$/.test(entry.name)) sourceFiles.push(path);
    }
  }
  for (const directory of ['admin', 'core', 'data', 'services', 'systems', 'ui']) {
    await collect(join(root, directory));
  }
  sourceFiles.push(join(root, 'script.js'), join(root, 'config.js'));
  const worker = await readFile(join(root, 'sw.js'), 'utf8');
  const appShell = worker.match(/const APP_SHELL = \[([\s\S]*?)\n\];/)?.[1] || '';
  const cachedUrls = new Set([...appShell.matchAll(/['"](\.\/[^'"]+)['"]/g)].map(match => match[1]));
  for (const file of sourceFiles) {
    const relativeFile = file.slice(root.length).replaceAll('\\', '/');
    const source = await readFile(file, 'utf8');
    const imports = [...source.matchAll(/(?:\bfrom\s+|\bimport\s*\()\s*['"]((?:\.\/|\.\.\/)[^'"]+)['"]/g)].map(match => match[1]);
    for (const specifier of imports) {
      const resolved = new URL(specifier, 'https://dice-realm.local/' + relativeFile);
      const expectedUrl = './' + resolved.pathname.slice(1) + resolved.search;
      assert.ok(cachedUrls.has(expectedUrl), relativeFile + ' dependency missing from APP_SHELL: ' + expectedUrl);
    }
  }
});
