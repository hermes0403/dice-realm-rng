import test from 'node:test';
import assert from 'node:assert/strict';
import { createCoinBoostService } from '../systems/coin-boost.js';
import { createGlobalBoostSystem } from '../systems/global-boost.js';
import { readFileSync } from 'node:fs';

const EVENT = 'dice-realm:cloud-lifecycle';

function dispatchLifecycle(status, userId = null) {
  const detail = { status, userId, reason: status === 'blocked' ? 'egress-restriction' : null };
  globalThis.window.__diceRealmCloudLifecycleState = detail;
  const event = new Event(EVENT);
  Object.defineProperty(event, 'detail', { value: detail });
  globalThis.window.dispatchEvent(event);
}

test('coin boost makes no request before cloud save is ready and broadcasts an Egress 402 block', async () => {
  const previousWindow = globalThis.window;
  const previousFetch = globalThis.fetch;
  const previousCustomEvent = globalThis.CustomEvent;
  globalThis.window = new EventTarget();
  globalThis.CustomEvent = class extends Event {
    constructor(type, options = {}) { super(type); this.detail = options.detail; }
  };
  globalThis.window.__diceRealmCloudLifecycleState = { status: 'signed_out', userId: null };
  let fetchCount = 0;
  globalThis.fetch = async () => {
    fetchCount += 1;
    return {
      ok: false,
      status: 402,
      async json() { return { error: 'exceed_egress_quota' }; }
    };
  };
  try {
    const service = createCoinBoostService({
      getCurrentUser: () => ({ id: 'player-1' }),
      supabaseClient: { auth: { async getSession() { return { data: { session: { access_token: 'test' } } }; } } },
      SUPABASE_URL: 'https://example.invalid',
      SUPABASE_KEY: 'test-key'
    });
    assert.equal(await service.refreshCoinBoosts(true), false);
    assert.equal(fetchCount, 0);

    dispatchLifecycle('ready', 'player-1');
    assert.equal(await service.refreshCoinBoosts(true), false);
    assert.equal(fetchCount, 1);
    assert.equal(globalThis.window.__diceRealmCloudLifecycleState.status, 'blocked');
    assert.equal(globalThis.window.__diceRealmCloudLifecycleState.userId, 'player-1');
  } finally {
    globalThis.fetch = previousFetch;
    if (previousWindow === undefined) delete globalThis.window;
    else globalThis.window = previousWindow;
    if (previousCustomEvent === undefined) delete globalThis.CustomEvent;
    else globalThis.CustomEvent = previousCustomEvent;
  }
});

test('global boost Realtime and fallback polling stop on sign-out or Egress restriction', async () => {
  const previousWindow = globalThis.window;
  globalThis.window = new EventTarget();
  globalThis.window.__diceRealmCloudLifecycleState = { status: 'signed_out', userId: null };
  let channels = 0;
  let removed = 0;
  let queries = 0;
  const timers = [];
  const supabaseClient = {
    channel() {
      channels += 1;
      return { on() { return this; }, subscribe(callback) { callback?.('SUBSCRIBED'); return this; } };
    },
    removeChannel() { removed += 1; return Promise.resolve('ok'); },
    from() {
      return {
        select() { return this; },
        eq() { return this; },
        async maybeSingle() { queries += 1; return { data: null, error: null }; }
      };
    }
  };
  try {
    const system = createGlobalBoostSystem({
      supabaseClient,
      getBoostState: () => null,
      setBoostState() {},
      render() {},
      restartAutoInterval() {},
      loadAdminIncomeMonitor() {},
      documentRef: { addEventListener() {}, getElementById() { return null; } },
      timerManager: {
        clearScope() {},
        setInterval(callback, delay, scope) { timers.push({ callback, delay, scope }); return timers.length; }
      }
    });

    system.setupGlobalBoostUI();
    assert.equal(channels, 0);
    assert.equal(queries, 0);

    dispatchLifecycle('ready', 'player-1');
    await new Promise(resolve => setImmediate(resolve));
    assert.equal(channels, 1);
    assert.equal(queries, 1);
    assert.ok(timers.some(timer => timer.scope === 'global-boost-refresh' && timer.delay === 60000));

    dispatchLifecycle('blocked', 'player-1');
    assert.equal(removed, 1);
    await system.refreshGlobalBoost();
    assert.equal(queries, 1);
  } finally {
    if (previousWindow === undefined) delete globalThis.window;
    else globalThis.window = previousWindow;
  }
});

test('auth, weather, polls, and announcements share the same ready/blocked lifecycle contract', () => {
  const auth = readFileSync(new URL('../services/auth.js', import.meta.url), 'utf8');
  const weather = readFileSync(new URL('../systems/weather.js', import.meta.url), 'utf8');
  const polls = readFileSync(new URL('../systems/realm-polls.js', import.meta.url), 'utf8');
  const announcements = readFileSync(new URL('../systems/global-announcements.js', import.meta.url), 'utf8');

  for (const status of ['initializing', 'ready', 'blocked', 'signed_out']) {
    assert.ok(auth.includes(`publishCloudLifecycle('${status}'`), 'auth must publish ' + status);
  }
  assert.match(weather, /function ensureCloudLifecycleListener/);
  assert.match(weather, /function startCloudWeatherServices/);
  assert.match(polls, /state\.status === 'ready'/);
  assert.match(announcements, /state\.status === 'ready'/);
  assert.doesNotMatch(polls, /supabaseClient\?\.auth\?\.onAuthStateChange/);
});
