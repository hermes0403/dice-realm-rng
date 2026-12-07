import test from 'node:test';
import './dice-sale-service.test.mjs';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { createAuthTimeoutFetch } from '../services/auth-fetch.js';
import {
  getAuthEmailRateLimitMessage,
  getEdgeFunctionFailureMessage,
  getLoginFailureMessage,
  runCloudSessionInitialization,
  shouldReuseReadySessionInitialization
} from '../services/auth.js';

test('Edge Function 409 response shows the server Chinese duplicate-name message and preserves the response body', async () => {
  const response = new Response(JSON.stringify({ error: '這個玩家名稱已被使用，請換一個名稱。' }), {
    status: 409,
    headers: { 'Content-Type': 'application/json' }
  });
  const message = await getEdgeFunctionFailureMessage({
    message: 'Edge Function returned a non-2xx status code',
    context: response
  });

  assert.equal(message, '這個玩家名稱已被使用，請換一個名稱。');
  assert.equal((await response.json()).error, '這個玩家名稱已被使用，請換一個名稱。');
});

test('Edge Function 400 response displays its Chinese input validation reason', async () => {
  const response = new Response(JSON.stringify({ error: '玩家名稱需為 3 至 20 個字元。' }), {
    status: 400,
    headers: { 'Content-Type': 'application/json' }
  });
  assert.equal(await getEdgeFunctionFailureMessage({ context: response }), '玩家名稱需為 3 至 20 個字元。');
});

test('Edge Function 429 response displays the server Chinese rate limit message', async () => {
  const response = new Response(JSON.stringify({ error: '註冊操作太頻繁，請稍後再試。' }), {
    status: 429,
    headers: { 'Content-Type': 'application/json' }
  });
  assert.equal(await getEdgeFunctionFailureMessage({ context: response }), '註冊操作太頻繁，請稍後再試。');
});

test('Edge Function status fallbacks remain localized when no JSON response body exists', async () => {
  assert.match(await getEdgeFunctionFailureMessage({ context: new Response('', { status: 401 }) }), /帳號或密碼不正確/);
  assert.match(await getEdgeFunctionFailureMessage({ context: new Response('', { status: 409 }) }), /玩家名稱已被使用/);
  assert.match(await getEdgeFunctionFailureMessage({ context: new Response('', { status: 429 }) }), /操作太頻繁/);
  assert.match(await getEdgeFunctionFailureMessage({ context: new Response('', { status: 503 }) }), /稍後再試/);
});

test('invalid credentials guide first-time players without revealing account existence', () => {
  const message = getLoginFailureMessage({ message: 'Invalid login credentials' });
  assert.match(message, /帳號或密碼不正確/);
  assert.match(message, /建立新帳號/);
  assert.match(message, /忘記密碼/);
});

test('login rate limits tell players to stop retrying', () => {
  const message = getLoginFailureMessage({ status: 429, message: 'Too many requests' });
  assert.match(message, /登入嘗試太頻繁/);
  assert.match(message, /停止重複操作/);
});

test('signup rate limit reports the server supplied cooldown and confirms no email was sent', () => {
  const message = getAuthEmailRateLimitMessage('signup', {
    status: 429,
    message: 'For security purposes, you can only request this after 19 seconds.'
  });
  assert.match(message, /等待 19 秒/);
  assert.match(message, /沒有寄出註冊驗證信/);
});

test('password reset rate limit names the correct email type', () => {
  const message = getAuthEmailRateLimitMessage('reset', {
    status: 429,
    message: 'email rate limit exceeded'
  });
  assert.match(message, /沒有寄出密碼重設信/);
});

test('cloud initialization waits for cloud save before starting dependent services', async () => {
  const calls = [];
  let ready = false;
  const result = await runCloudSessionInitialization({
    userId: 'player-1',
    loadCloudSave: async () => { calls.push('cloud-save'); ready = true; },
    isCloudSaveReady: () => ready,
    isCurrentUser: () => true,
    applyPetLoginSkill: async () => calls.push('pet-skill'),
    loadPetFusionOdds: async () => calls.push('pet-odds'),
    heartbeat: async () => calls.push('heartbeat'),
    loadWeatherSummonData: async refresh => { assert.equal(refresh, false); calls.push('weather'); },
    recordGameVisit: async () => calls.push('visit'),
    setupPlayerWeatherSubscription: () => calls.push('personal-weather'),
    onboardingMaybeShow: () => calls.push('onboarding')
  });

  assert.equal(result, true);
  assert.deepEqual(calls, [
    'cloud-save', 'pet-skill', 'pet-odds', 'heartbeat', 'weather',
    'visit', 'personal-weather', 'onboarding'
  ]);
});

test('cloud save egress restriction is reported to auth and stops initialization', async () => {
  const calls = [];
  let restricted = false;
  const result = await runCloudSessionInitialization({
    userId: 'player-1',
    loadCloudSave: async () => calls.push('cloud-save'),
    isCloudSaveReady: () => false,
    getCloudLoadError: () => Object.assign(new Error('exceed_egress_quota'), { status: 402 }),
    isCurrentUser: () => true,
    loadPetFusionOdds: async () => calls.push('pet-odds'),
    onCloudRestriction: () => { restricted = true; }
  });

  assert.equal(result, false);
  assert.equal(restricted, true);
  assert.deepEqual(calls, ['cloud-save']);
});

test('cloud save failure prevents all post-login cloud requests', async () => {
  const calls = [];
  const result = await runCloudSessionInitialization({
    userId: 'player-1',
    loadCloudSave: async () => calls.push('cloud-save'),
    isCloudSaveReady: () => false,
    isCurrentUser: () => true,
    loadPetFusionOdds: async () => calls.push('pet-odds'),
    heartbeat: async () => calls.push('heartbeat'),
    loadWeatherSummonData: async () => calls.push('weather')
  });

  assert.equal(result, false);
  assert.deepEqual(calls, ['cloud-save']);
});

test('an egress restriction stops later initialization requests', async () => {
  const calls = [];
  let restricted = false;
  const result = await runCloudSessionInitialization({
    userId: 'player-1',
    loadCloudSave: async () => { calls.push('cloud-save'); },
    isCloudSaveReady: () => true,
    isCurrentUser: () => true,
    applyPetLoginSkill: async () => calls.push('pet-skill'),
    loadPetFusionOdds: async () => {
      calls.push('pet-odds');
      throw Object.assign(new Error('exceed_egress_quota'), { status: 402 });
    },
    heartbeat: async () => calls.push('heartbeat'),
    onCloudRestriction: () => { restricted = true; }
  });

  assert.equal(result, false);
  assert.equal(restricted, true);
  assert.deepEqual(calls, ['pet-skill', 'pet-odds']);
});

test('already-loaded account reuses its session without reopening login or reloading cloud save', () => {
  let readinessChecks = 0;
  const isCloudSaveReady = userId => { readinessChecks++; return userId === 'player-1'; };
  assert.equal(shouldReuseReadySessionInitialization({
    attemptedUserId: 'player-1', userId: 'player-1', isCloudSaveReady
  }), true);
  assert.equal(shouldReuseReadySessionInitialization({
    attemptedUserId: 'player-1', userId: 'player-2', isCloudSaveReady
  }), false);
  assert.equal(shouldReuseReadySessionInitialization({
    force: true, attemptedUserId: 'player-1', userId: 'player-1', isCloudSaveReady
  }), false);
  assert.equal(readinessChecks, 1);
});


test('authentication controls bootstrap before optional game UI and use the same service-worker script version', async () => {
  const { readFileSync } = await import('node:fs');
  const script = readFileSync(new URL('../script.js', import.meta.url), 'utf8');
  const html = readFileSync(new URL('../index.html', import.meta.url), 'utf8');
  const serviceWorker = readFileSync(new URL('../sw.js', import.meta.url), 'utf8');

  const authBootstrap = script.indexOf('authService=createAuthService({');
  const authListener = script.indexOf('authService.registerAuthStateListener();');
  const optionalUiSetup = script.indexOf('setupGlobalAnnouncements();weatherSystem.setupServerWeatherSubscription();loadWeatherSummonData(false);');

  assert.notEqual(authBootstrap, -1, 'auth service should be created');
  assert.notEqual(authListener, -1, 'auth state listener should be registered');
  assert.notEqual(optionalUiSetup, -1, 'optional UI setup marker should exist');
  assert.ok(authBootstrap < optionalUiSetup, 'auth service must initialize before optional UI setup');
  assert.ok(authListener < optionalUiSetup, 'auth state listener must register before optional UI setup');
  assert.match(html, /id="authLoginBtn"[^>]*onclick="[^"]*__diceRealmAuthAction\('login'\)/, 'login button should have an inline bootstrap fallback');
  assert.doesNotMatch(script, /document\.getElementById\('authLoginBtn'\)\.onclick/, 'legacy late binding should be removed');

  const htmlVersion = html.match(/script\.js\?v=([^'"]+)/)?.[1];
  const workerVersion = serviceWorker.match(/\.\/script\.js\?v=([^'"]+)/)?.[1];
  assert.ok(htmlVersion, 'index.html should declare the script version');
  assert.equal(workerVersion, htmlVersion, 'service worker must precache the same script URL');
  assert.match(serviceWorker, /CACHE_NAME = 'dice-realm-shell-v\d+\.\d+'/);
});


test('optional guild module is dynamically loaded and cannot block core authentication bootstrap', async () => {
  const { readFileSync } = await import('node:fs');
  const script = readFileSync(new URL('../script.js', import.meta.url), 'utf8');
  const serviceWorker = readFileSync(new URL('../sw.js', import.meta.url), 'utf8');
  assert.doesNotMatch(script, /^import\s+\{\s*createGuildSystem\s*\}\s+from\s+['"]\.\/ui\/guild\.js/m);
  const guildModuleVersion = script.match(/await import\(['"]\.\/ui\/guild\.js\?v=([^'"]+)['"]\)/)?.[1];
  const workerGuildModuleVersion = serviceWorker.match(/\.\/ui\/guild\.js\?v=([^'"]+)/)?.[1];
  assert.ok(guildModuleVersion);
  assert.equal(workerGuildModuleVersion, guildModuleVersion);
  assert.match(script, /loadGuildPage, refreshWeeklyEvent:/);
});

test('auth service declaration and deferred dependencies are initialized without temporal-dead-zone access', async () => {
  const { readFileSync } = await import('node:fs');
  const script = readFileSync(new URL('../script.js', import.meta.url), 'utf8');
  const declaration = script.indexOf('let authService=null;');
  const assignment = script.indexOf('authService=createAuthService({');
  const listener = script.indexOf('authService.registerAuthStateListener();');
  const leaderboardInitialization = script.indexOf('const { refreshLeaderboards } = createLeaderboardSystem(');

  assert.notEqual(declaration, -1, 'authService must be declared');
  assert.notEqual(assignment, -1, 'auth service must be created');
  assert.notEqual(listener, -1, 'auth listener must register');
  assert.ok(declaration < assignment, 'authService declaration must precede assignment');
  assert.ok(assignment < leaderboardInitialization, 'auth service setup currently precedes leaderboard module setup');
  assert.ok(script.includes("refreshLeaderboards:(...args)=>{try{return refreshLeaderboards(...args)}"), 'leaderboard dependency must be deferred until it is initialized');
  assert.ok(listener < leaderboardInitialization, 'auth listener is installed before later game services initialize');
});


test('guild page shows loading and a working retry when its optional module fails, without changing auth button bootstrap', async () => {
  const { readFileSync } = await import('node:fs');
  const script = readFileSync(new URL('../script.js', import.meta.url), 'utf8');
  const html = readFileSync(new URL('../index.html', import.meta.url), 'utf8');
  const start = script.indexOf('async function loadGuildPage(){');
  const end = script.indexOf('\nfunction isAdmin()', start);
  assert.notEqual(start, -1, 'guild page loader should exist');
  assert.ok(end > start, 'guild page loader should end before admin check');
  const loader = script.slice(start, end);
  assert.ok(loader.indexOf("正在啟動公會功能") < loader.indexOf("await import('./ui/guild.js"), 'loading state must appear before importing guild module');
  assert.match(loader, /catch\(error\)/, 'module startup failures must be caught');
  assert.match(loader, /guildBootRetryBtn/, 'startup failure must provide a retry button');
  assert.match(loader, /void loadGuildPage\(\)/, 'retry button must invoke the loader again');
  assert.match(html, /id="authLoginBtn"[^>]*onclick="[^"]*__diceRealmAuthAction\('login'\)/, 'login button bootstrap fallback must remain intact');
  assert.match(script, /bindAuthClick\('authSignupBtn'/, 'signup button binding must remain intact');
});

test('auth request fetch aborts stalled Auth requests and returns a localized timeout code', async () => {
  const timedFetch = createAuthTimeoutFetch({
    timeoutMs: 5,
    fetchImpl: (_input, init) => new Promise((_resolve, reject) => {
      init.signal.addEventListener('abort', () => reject(new DOMException('Aborted', 'AbortError')), { once: true });
    })
  });

  await assert.rejects(
    timedFetch('https://example.supabase.co/auth/v1/token?grant_type=password'),
    error => error.code === 'AUTH_REQUEST_TIMEOUT' && /登入請求逾時/.test(error.message)
  );
});

test('username login Edge Function requests also receive the timeout guard', async () => {
  const timedFetch = createAuthTimeoutFetch({
    timeoutMs: 5,
    fetchImpl: (_input, init) => new Promise((_resolve, reject) => {
      init.signal.addEventListener('abort', () => reject(new DOMException('Aborted', 'AbortError')), { once: true });
    })
  });

  await assert.rejects(
    timedFetch('https://example.supabase.co/functions/v1/dice-rng-auth'),
    error => error.code === 'AUTH_REQUEST_TIMEOUT'
  );
});

test('non-auth Supabase requests keep the original fetch behavior', async () => {
  const response = new Response('ok');
  const timedFetch = createAuthTimeoutFetch({
    timeoutMs: 1,
    fetchImpl: async () => response
  });

  assert.equal(await timedFetch('https://example.supabase.co/rest/v1/player_profiles'), response);
});

test('caller cancellation is preserved and is not mislabeled as a timeout', async () => {
  const caller = new AbortController();
  const timedFetch = createAuthTimeoutFetch({
    timeoutMs: 1000,
    fetchImpl: (_input, init) => new Promise((_resolve, reject) => {
      init.signal.addEventListener('abort', () => reject(new DOMException('Aborted', 'AbortError')), { once: true });
    })
  });
  const request = timedFetch('https://example.supabase.co/auth/v1/token', { signal: caller.signal });
  caller.abort();

  await assert.rejects(request, error => error.name === 'AbortError' && error.code !== 'AUTH_REQUEST_TIMEOUT');
});


test('username auth Edge Function bounds database and Auth upstream requests', () => {
  const source = readFileSync(new URL('../docs/edge-functions/dice-rng-auth/index.ts', import.meta.url), 'utf8');
  assert.match(source, /EDGE_UPSTREAM_TIMEOUT_MS = 3500/);
  assert.match(source, /global: \{ fetch: timeoutFetch \}/);
  assert.match(source, /await timeoutFetch\(supabaseUrl \+ "\/auth\/v1\/token/);
  assert.match(source, /controller\.abort\(new DOMException\("Upstream request timed out"/);
});


test('presence migration follows the roll/save guild-before-profile lock order', () => {
  const migration = readFileSync(new URL('../docs/migrations/20261207082730_t0229_presence_guild_lock_order.sql', import.meta.url), 'utf8');
  const presence = migration.slice(migration.indexOf('create or replace function public.touch_player_presence()'));
  assert.ok(presence.indexOf('perform private.record_guild_presence') < presence.indexOf('update public.player_profiles'));
  assert.match(presence, /security definer/i);
  assert.match(presence, /set search_path to ''/i);
});
