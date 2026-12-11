const CACHE_PREFIX = 'dice-realm-shell-';
const CACHE_NAME = 'dice-realm-shell-v3.63';
const APP_SHELL = [
  './',
  './index.html',
  './admin/navigation.js?v=20261209-t0246-player-multipliers',
  './manifest.webmanifest',
  './script.js?v=20261209-t0247-sale-fusion-progress',
  './data/dice.js?v=20261202-christmas-roll-pool',
  './data/equipment.js?v=20261130-t0174-heaven-potion-iii',
  './data/pets.js?v=20261206-t0218-fusion-30-zones',
  './data/pets.js?v=20261205-t0211-christmas-pet-income-fix',
  './data/pets.js',
  './data/eternal-update.js?v=20261206-t0218-fusion-30-zones',
  './data/pet-fusion.js?v=20261206-t0218-fusion-30-zones',
  './data/progression.js',
  './config.js?v=20261123-daily-shop-v1',
  './config.js',
  './services/supabase.js',
  './services/auth-fetch.js',
  './core/format.js',
  './ui/navigation.js?v=20261127-t0157-trade-navigation-cache',
  './ui/inventory.js?v=20261209-t0247-sale-progress',
  './systems/pet-income.js?v=20261207-t0223-ember-dragon-codex-art',
  './admin/pet-odds.js?v=20261115-t0100-eternal-odds-db-guard',
  './services/device-lock.js?v=20261208-t0243-device-lock-resume',
  './services/dice-sale.js?v=20261209-t0247-sale-progress',
  './services/visit-tracking.js?v=20261211-db-read-backoff',
  './ui/pet-selling.js?v=20261208-t0241-pet-sale-conflict-recovery',
  './systems/progression.js?v=20261202-t0197-night-observer',
  './systems/hidden-achievements.js?v=20261202-t0198-night-observer-reward',
  './admin/grants.js?v=20261127-t0160-guild-xp-console',
  './systems/weather.js?v=20261211-db-read-backoff',
  './systems/glitch-weather-drops.js?v=20261114-t0089-glitch-potion-drops',
  './services/cloud-save.js?v=20261209-t0233-coin-delta-merge',
  './systems/coin-boost.js?v=20261209-t0246-player-multipliers',
  './systems/leaderboards.js?v=20261130-t0182-leaderboard-snapshot',
  './services/auth.js?v=20261207-t0232-auth-module-refresh',
  './systems/pets.js?v=20261209-t0247-fusion-progress',
  './services/pet-trading-search.js?v=20261129-t0166-trade-fix',
  './style.css?v=20261209-t0246-admin-player-multipliers',
  './systems/pet-rarity-theme.js?v=20261120-t0113-eternal-blue-pink',
  './systems/pet-skills.js',
  './systems/dice.js?v=20261209-t0233-reveal-timeout',
  './systems/auto-sell-dice.js?v=20261203-t0200-christmas-auto-sell',
  './systems/weekly-realm-event.js?v=20261122-weekly-claim-only-v1',
  './systems/heaven-potion-odds.js?v=20261130-t0175-heaven-potion-iii-701',
  './systems/global-boost.js?v=20261211-db-read-backoff',
  './systems/realm-social.js?v=20261129-t0169-guild-weight-competition',
  './ui/equipment.js?v=20261209-t0233-potion-flush-before-rpc',
  './ui/gloves.js?v=20261209-t0233-async-snapshot',
  './systems/daily-shop.js?v=20261209-t0233-stock-recovery',
  './admin/player-management.js?v=20261209-t0246-player-multipliers',
  './admin/player-multipliers.js?v=20261209-t0246-admin-player-multipliers',
  './admin/monitoring.js?v=20261118-shark-weather-history',
  './core/game-state.js?v=20261202-gift-coin-shop',
  './services/presence.js?v=20261211-db-read-backoff',
  './services/activity-logs.js',
  './ui/pet-notices.js',
  './ui/codex.js?v=20261204-t0206-codex-roll-count-display',
  './ui/main-render.js?v=20261207-t0233-main-render-syntax-fix',
  './admin/ui-bindings.js?v=20261206-t0220-weighted-fusion-luck',
  './services/account-actions.js?v=20261203-logout-cloud-flush-fix',
  './ui/display-controls.js?v=20261204-t0202-event-egg-click',
  './core/timer-manager.js',
  './ui/onboarding.js?v=20261129-short-dynamic-guide',
  './ui/guild.js?v=20261205-t0214-guild-levels-21-27',
  './ui/guild-competition.js?v=20261208-t0241-ember-dragon-cache-refresh',
  './systems/weather-summon-odds.js',
  './systems/glitch-dice.js?v=20261114-t0087-heaven-probability',
  './systems/dice-locks.js',
  './systems/heaven-potion-odds.js?v=20261130-t0175-heaven-potion-iii-701',
  './systems/global-announcements.js?v=20261129-t0169-guild-weight-competition',
  './systems/realm-polls.js',
  './ui/gloves.js?v=20261205-t0225-christmas-cooldown-display',
  './ui/potions.js?v=20261209-t0233-potion-flush-before-rpc',
  './systems/secret-pet-skills.js?v=20261122-secret-skill-swap-v1',
  './assets/pets/eternal-dawn-guardian.svg',
  './assets/pets/eternal-starwish-deer.svg',
  './assets/pets/guild-rarest-diamond-a.svg',
  './assets/pets/guild-rarest-gold-a.svg',
  './assets/pets/guild-rarest-a.svg',
  './assets/pets/ember-dragon.webp?v=20261208-ember-dragon-art-v2',
  './assets/pets/lion-king.svg',
  './assets/pets/christmas-snowball-rabbit-final.jpg',
  './assets/pets/christmas-penguin-final.jpg',
  './assets/pets/christmas-candy-cane-elf-final.jpg',
  './assets/pets/christmas-sleigh-reindeer-final.jpg',
  './assets/pets/christmas-snowman-final.jpg',
  './assets/pets/christmas-reindeer-king-final.jpg',
  './assets/items/potion-luck-iii.svg',
  './assets/items/potion-heaven-ii.svg',
  './assets/items/potion-heaven-i.svg',
  './style.css?v=20261205-t0215-fusion-result-reveal',
  './guild.css?v=20261205-t0214-guild-levels-21-27',
  './favicon.ico',
  './assets/pwa-icon-192.png',
  './assets/pwa-icon-512.png',
];

self.addEventListener('install', event => {
  event.waitUntil(
    caches.open(CACHE_NAME)
      .then(cache => cache.addAll(APP_SHELL))
      .then(() => self.skipWaiting())
  );
});

self.addEventListener('activate', event => {
  event.waitUntil(
    caches.keys()
      .then(keys => Promise.all(keys
        .filter(key => key.startsWith(CACHE_PREFIX) && key !== CACHE_NAME)
        .map(key => caches.delete(key))))
      .then(() => self.clients.claim())
  );
});

self.addEventListener('fetch', event => {
  const request = event.request;
  if (request.method !== 'GET') return;

  const url = new URL(request.url);
  if (url.origin !== self.location.origin) return;
  if (['/rest/v1/', '/auth/v1/', '/functions/v1/'].some(path => url.pathname.includes(path))) return;

  const isNavigation = request.mode === 'navigate';
  const isStaticAsset = ['script', 'style', 'image', 'font'].includes(request.destination);
  if (!isNavigation && !isStaticAsset) return;

  event.respondWith(
    fetch(request).then(response => {
      if (response.ok && response.type === 'basic') {
        event.waitUntil(
          caches.open(CACHE_NAME).then(cache => cache.put(request, response.clone()))
        );
      }
      return response;
    }).catch(async () => {
      const cache = await caches.open(CACHE_NAME);
      return (await cache.match(request))
        || (isNavigation ? await cache.match('./index.html') : Response.error());
    })
  );
});
