import { D, G } from './data/dice.js?v=20261202-christmas-roll-pool';
import { POTIONS } from './data/equipment.js?v=20261130-t0174-heaven-potion-iii';
import { PET_RARITIES, PETS, EVENT_PETS, PET_BASE_INCOME, PET_INCOME_ROLLS, SECRET_PET_SKILLS, MYTHIC_PET_SKILLS, PET_IMAGE_ASSETS, PET_INDIVIDUAL_ODDS, PET_TIER_CONFIG, PET_TIER_RATES, PET_MUTATIONS, petBaseIncome, randomPet, petById } from './data/pets.js?v=20261206-t0218-fusion-30-zones';
import { NEW_DICE, ETERNAL_PETS, ETERNAL_PET_WEIGHTS, ETERNAL_PET_INCOME, ETERNAL_TIER_CONFIG, ETERNAL_TIER_RATES } from './data/eternal-update.js?v=20261206-t0218-fusion-30-zones';
import { PET_FUSION_TIER_CONFIG, PET_FUSION_TIER_RATES } from './data/pet-fusion.js?v=20261206-t0218-fusion-30-zones';
import { DAILY_TASKS } from './data/progression.js';
import { KEY, SUPABASE_URL, SUPABASE_KEY, WEATHER_TYPES, DEVICE_ACCOUNT_LIMIT, pages, ADMIN_GRANT_LABELS } from './config.js?v=20261123-daily-shop-v1';
import { supabaseClient } from './services/supabase.js';
import { format, formatWalletScientific, compactNum, escapeHTML } from './core/format.js';
import { createNavigationUI } from './ui/navigation.js?v=20261127-t0157-trade-navigation-cache';
import { createInventoryUI } from './ui/inventory.js?v=20261209-t0247-sale-progress';
import { createPetIncomeSystem } from './systems/pet-income.js?v=20261207-t0223-ember-dragon-codex-art';
import { setupAdminPetOddsUI } from './admin/pet-odds.js?v=20261115-t0100-eternal-odds-db-guard';
import { createDeviceLockService } from './services/device-lock.js?v=20261208-t0243-device-lock-resume';
import { createVisitTrackingService } from './services/visit-tracking.js?v=20261211-db-read-backoff';
import { setupPetSellingUI } from './ui/pet-selling.js?v=20261208-t0241-pet-sale-conflict-recovery';
import { createProgressionSystem } from './systems/progression.js?v=20261202-t0197-night-observer';
import { createHiddenAchievementSystem } from './systems/hidden-achievements.js?v=20261202-t0198-night-observer-reward';
import { createAdminGrantService } from './admin/grants.js?v=20261127-t0160-guild-xp-console';

import { createWeatherSystem, getWeatherSpeedBonus } from './systems/weather.js?v=20261211-db-read-backoff';
import { createGlitchWeatherDropSystem } from './systems/glitch-weather-drops.js?v=20261114-t0089-glitch-potion-drops';
import { createCloudSaveService } from './services/cloud-save.js?v=20261209-t0233-coin-delta-merge';
import { createCoinBoostService } from './systems/coin-boost.js?v=20261209-t0246-player-multipliers';
import { createLeaderboardSystem } from './systems/leaderboards.js?v=20261130-t0182-leaderboard-snapshot';
import { createAuthService } from './services/auth.js?v=20261207-t0232-auth-module-refresh';
import { createPetSystem } from './systems/pets.js?v=20261209-t0247-fusion-progress';
import { applyEternalPetRarityTheme } from './systems/pet-rarity-theme.js?v=20261120-t0113-eternal-blue-pink';
import { petWeightSkillMultiplier } from './systems/pet-skills.js';
import { createDiceSystem } from './systems/dice.js?v=20261209-t0233-reveal-timeout';
import { createWeeklyRealmEvent } from './systems/weekly-realm-event.js?v=20261122-weekly-claim-only-v1';
import { heavenWeatherBonus, HEAVEN_MIDDLE_IDS } from './systems/heaven-potion-odds.js?v=20261130-t0175-heaven-potion-iii-701';
import { createGlobalBoostSystem } from './systems/global-boost.js?v=20261211-db-read-backoff';
import { createRealmSocialSystem } from './systems/realm-social.js?v=20261129-t0169-guild-weight-competition';
import { createEquipmentUI } from './ui/equipment.js?v=20261209-t0233-potion-flush-before-rpc';
import { createDailyShopSystem } from './systems/daily-shop.js?v=20261209-t0233-stock-recovery';
import { createAdminPlayerManagement } from './admin/player-management.js?v=20261209-t0246-player-multipliers';
import { createAdminPlayerMultiplierUI } from './admin/player-multipliers.js?v=20261209-t0246-admin-player-multipliers';
import { createAdminMonitoringSystem } from './admin/monitoring.js?v=20261118-shark-weather-history';
import { createGameStateService } from './core/game-state.js?v=20261202-gift-coin-shop';
import { createPresenceService } from './services/presence.js?v=20261211-db-read-backoff';
import { createActivityLogService } from './services/activity-logs.js';
import { createPetNoticeUI } from './ui/pet-notices.js';
import { createCodexUI } from './ui/codex.js?v=20261204-t0206-codex-roll-count-display';
import { createMainRenderUI } from './ui/main-render.js?v=20261207-t0233-main-render-syntax-fix';
import { setupAdminUIBindings } from './admin/ui-bindings.js?v=20261206-t0220-weighted-fusion-luck';
import { setupAccountActions } from './services/account-actions.js?v=20261203-logout-cloud-flush-fix';
import { setupDisplayControls } from './ui/display-controls.js?v=20261204-t0202-event-egg-click';
import { createTimerManager } from './core/timer-manager.js';
import { setupOnboardingUI } from './ui/onboarding.js?v=20261129-short-dynamic-guide';

// T-0098：新增五顆骰子與永恆寵物；沿用既有本機／雲端存檔結構，不新增輪詢或資料表。
for (const die of NEW_DICE) if (!D.some(existing => existing.id === die.id)) D.push(die);
if (!PET_RARITIES.some(rarity => rarity.id === 'eternal')) PET_RARITIES.push({ id: 'eternal', name: '永恆', cls: 'pet-rarity-eternal', a: '#0755d9', b: '#ffaddd' });
applyEternalPetRarityTheme(document);
for (const pet of ETERNAL_PETS) if (!PETS.some(existing => existing.id === pet.id)) PETS.push(pet);
Object.assign(PET_BASE_INCOME, ETERNAL_PET_INCOME);
PET_INDIVIDUAL_ODDS.eternal = ETERNAL_PET_WEIGHTS.slice();
// 永恆融合區間完整取代舊版 1,100,001 以上的分段，避免舊區間殘留或重疊。
for (const [tier, range] of Object.entries(PET_TIER_CONFIG)) {
  if (Number(range?.max_den) >= 1100001 || Number(range?.min_den) >= 1100001) {
    delete PET_TIER_CONFIG[tier];
    delete PET_TIER_RATES[tier];
  }
}
Object.assign(PET_TIER_CONFIG, ETERNAL_TIER_CONFIG);
Object.assign(PET_TIER_RATES, ETERNAL_TIER_RATES);
for (const die of NEW_DICE) if (!HEAVEN_MIDDLE_IDS.includes(die.id)) HEAVEN_MIDDLE_IDS.push(die.id);

const timerManager = createTimerManager();
let globalBoostState=null;
let globalBoostSystem=null;
let realmSocialSystem=null;
let equipmentUI=null;
let dailyShopSystem=null;
function renderDailyShop(){return dailyShopSystem?.renderDailyShop()}
let adminPetOddsUI=null;
let adminPlayerManagement=null;
let adminMonitoringSystem=null;
let presenceService=null;
let activityLogService=null;
let codexUI=null;
let mainRenderUI=null;
const { showPetAutoSellNotice } = createPetNoticeUI({ documentRef: document, timerManager });
let restartAutoInterval=()=>{};
function triggerWeatherSurge(type){return realmSocialSystem?.triggerWeatherSurge(type)}
function announceWeatherSummon(type,by,at){return realmSocialSystem?.announceWeatherSummon(type,by,at)}
function recordPetFusion(d,p,rarity){return realmSocialSystem?.recordPetFusion(d,p,rarity)}
function loadAdminPetFusionLogs(){return realmSocialSystem?.loadAdminPetFusionLogs()}
function setupGlobalAnnouncements(){return realmSocialSystem?.setupGlobalAnnouncements()}
function broadcastRareRoll(d){return realmSocialSystem?.broadcastRareRoll(d)}
function loadPetFusionOdds(){return adminPetOddsUI?.loadPetFusionOdds()}
function renderGloves(){return equipmentUI?.renderGloves()}
function renderPotions(){return equipmentUI?.renderPotions()}
function potionMaterialTotal(){return equipmentUI?.potionMaterialTotal() ?? 0}
function heartbeat(){return presenceService?.heartbeat()}
function logCraft(...args){return activityLogService?.logCraft(...args)}
function logPotionAction(...args){return activityLogService?.logPotionAction(...args)}
function renderCodex(){return codexUI?.renderCodex()}
function render(){return mainRenderUI?.render()}
let currentUser=null,cloudSaveService=null;
let pendingPetFusionHydration = null;
let petSystem=null;
let stopDiceAutoRoll = () => {};
let isDiceRollInProgress = () => false;
function ensurePetData(pets){if(petSystem)return petSystem.ensurePetData(pets)}
let S;
const gameStateService = createGameStateService({ KEY, D, G, POTIONS, ensurePetData, getCurrentUser: () => currentUser, getState: () => S, localStorageRef: localStorage });
const { fresh, normalizeGloves, migrateCurrency, load, persistAutoSellPrefs, restoreAutoSellPrefs } = gameStateService;
S=load();

// T-0145: bootstrap authentication before optional game UI modules.
// Regression contract: authentication bindings must precede optional UI initialization.
// Late dependencies are wrapped so the auth controls remain usable even if a
// later page/widget initializer throws during startup.
let authService=null;
authService=createAuthService({
  supabaseClient, DEVICE_ACCOUNT_LIMIT, KEY,
  getCurrentUser:()=>currentUser,
  setCurrentUser:value=>{currentUser=value; if(value){try{weeklyRealmEvent.refresh()}catch(error){console.warn('Weekly event refresh deferred',error)}}},
  getState:()=>S,
  releaseDeviceLock:(...args)=>{try{return releaseDeviceLock(...args)}catch(error){console.warn('Device lock service not ready',error)}},
  recordGameVisit:(...args)=>{try{return recordGameVisit(...args)}catch(error){console.warn('Visit tracking not ready',error)}},
  setupPlayerWeatherSubscription:(...args)=>{try{return setupPlayerWeatherSubscription(...args)}catch(error){console.warn('Weather subscription not ready',error)}},
  updateAdminVisibility:(...args)=>{try{return updateAdminVisibility(...args)}catch(error){console.warn('Admin visibility not ready',error)}},
  toast,
  loadCloudSave:async (...args)=>{const result=await loadCloudSave(...args); try{renderDailyShop()}catch{} return result},
  loadPetFusionOdds,
  heartbeat,
  refreshLeaderboards:(...args)=>{try{return refreshLeaderboards(...args)}catch(error){console.warn('Leaderboard service not ready',error)}},
  loadWeatherSummonData:(...args)=>{try{return loadWeatherSummonData(...args)}catch(error){console.warn('Weather data not ready',error)}},
  applyPetLoginSkill:(...args)=>{try{return applyPetLoginSkill(...args)}catch(error){console.warn('Pet login skill not ready',error);return 0}},
  isCloudSaveReady:userId=>{try{return !!cloudSaveService?.isLoadedFor(userId)}catch{return false}},
  getCloudLoadError:()=>{try{return cloudSaveService?.getLastCloudLoadError?.()||null}catch{return null}},
  resetAccountSession:(...args)=>{try{return cloudSaveService?.resetAccountSession(...args)??gameStateService.load()}catch(error){console.warn('Cloud session reset not ready',error)}},
  onboardingMaybeShow:()=>{try{return onboardingUI?.maybeShowForCurrentUser()||false}catch{return false}},
  timerManager
});
window.__diceRealmAuthAction = mode => authService?.authAction(mode);
const bindAuthClick=(id,handler)=>document.getElementById(id)?.addEventListener('click',event=>{
  event.preventDefault();
  try{handler()}catch(error){console.error('Authentication control failed:',id,error);const message=document.getElementById('authMessage');if(message)message.textContent='登入介面發生錯誤，請稍後再試。'}
});
bindAuthClick('authOpenBtn',openAuth);
bindAuthClick('authCloseBtn',closeAuth);
// Login uses the inline handler in index.html to remain reachable if optional bindings fail.
bindAuthClick('authSignupBtn',()=>authService?.openUsernameSignup());
bindAuthClick('authUsernameSignupSubmitBtn',()=>authAction('usernameSignup'));
bindAuthClick('authUsernameSignupCancelBtn',()=>authService?.closeUsernameSignup());
bindAuthClick('authResendBtn',()=>authAction('resend'));
bindAuthClick('authResetBtn',()=>authAction('reset'));
bindAuthClick('authPasswordUpdateBtn',()=>authService?.updateRecoveredPassword());
bindAuthClick('authPasswordCancelBtn',()=>authService?.cancelPasswordRecovery());
bindAuthClick('authRetryCloudBtn',()=>authService?.retryCloudLoad());
authService.registerAuthStateListener();
const weeklyRealmEvent = createWeeklyRealmEvent({ supabaseClient, getCurrentUser: () => currentUser, documentRef: document, toast, onRewardClaimed: async () => { await loadCloudSave(); render(); } });
activityLogService = createActivityLogService({ supabaseClient, getCurrentUser: () => currentUser, getState: () => S });
const { coinEarningMultiplier, refreshCoinBoosts, activeGlobalCoinBoost, getPlayerMultipliers } = createCoinBoostService({ getCurrentUser: () => currentUser, getMoneyPotionMultiplier: () => activePotion('money')?.multiplier || 1, supabaseClient, SUPABASE_URL, SUPABASE_KEY, onPlayerMultipliersChanged: () => { restartAutoInterval(); render(); petSystem?.updatePetDicePreview?.(); } });
const { refreshLeaderboards } = createLeaderboardSystem({ supabaseClient, getCurrentUser: () => currentUser, escapeHTML, format, compactNum });
const { acquireDeviceLock, releaseDeviceLock, isLockHeld, isHeartbeatActive, scheduleUnlock, getDeviceLockId } = createDeviceLockService({ getCurrentUser: () => currentUser, supabaseClient, toast, timerManager });
const { recordGameVisit, startGameVisitTracking } = createVisitTrackingService({ getCurrentUser: () => currentUser, getState: () => S, supabaseClient, timerManager });
const { checkAchievements, checkDailyReward, renderQuests, renderProfile, closeAchievementPopup, rewardText, grantAchievementReward, showAchievementPopup } = createProgressionSystem({
  getState: () => S, D, DAILY_TASKS, POTIONS, format, compactNum, totalUnique,
  coinEarningMultiplier, fresh, save, toast, timerManager
});
const hiddenAchievementSystem = createHiddenAchievementSystem({
  getState: () => S, grantAchievementReward, showAchievementPopup, rewardText, format, save
});
const { recordSuccessfulRoll, recordChallengeRoll, recordSuccessfulWeatherSummon } = hiddenAchievementSystem;
const { adminApi, writeAdminGrantLog, loadAdminGrantHistory } = createAdminGrantService({ supabaseClient, isAdmin, SUPABASE_URL, SUPABASE_KEY, D, ADMIN_GRANT_LABELS, escapeHTML, format });
adminPlayerManagement = createAdminPlayerManagement({ adminApi, supabaseClient, isAdmin, format, escapeHTML, documentRef: document });
async function flushCloudSave(){if(cloudSaveService)return cloudSaveService.flushCloudSave()}
const weatherSystem = createWeatherSystem({
 D, WEATHER_TYPES, format, escapeHTML, chanceText, byId, supabaseClient,
 timerManager,
 getState: () => S, getCurrentUser: () => currentUser,
 getAnnouncementChannel: () => realmSocialSystem?.getAnnouncementChannel() || null, openAuth, toast, save,
 render, renderCodex, renderGloves, flushCloudSave,
 adoptServerBag: (bag, updatedAt) => cloudSaveService?.adoptServerBag(bag, updatedAt) || false,
  adoptServerRoll: (saveData, updatedAt) => cloudSaveService?.adoptServerRoll(saveData, updatedAt) || false,
 reconcileCloudSave: () => cloudSaveService?.loadCloudSave({ syncAfterLoad: false, renderAfterLoad: false, skipPendingGrants: true, skipLeaderboards: true }),
 isCloudSaveReady: () => cloudSaveService?.isLoadedFor(currentUser?.id) === true,
 announceWeatherSummon, triggerWeatherSurge, recordSuccessfulWeatherSummon
});
const { getWeather, activeWeatherDice, applyServerWeatherRow, applyForcedWeather, refreshServerWeather, setupPlayerWeatherSubscription, loadWeatherSummonData, autoDepositRolledWeatherDice, renderWeatherSummon, refreshPlayerWeatherOverride, updateWeatherUI } = weatherSystem;
realmSocialSystem = createRealmSocialSystem({
  getState: () => S,
  getCurrentUser: () => currentUser,
  weatherApi: weatherSystem,
  timerManager,
  supabaseClient,
  toast,
  isAdmin,
  petById,
  escapeHTML,
  format,
  WEATHER_TYPES,
  documentRef: document
});
cloudSaveService=createCloudSaveService({
 KEY, D, POTIONS, supabaseClient,
 getState:()=>S, setState:value=>{S=value}, getCurrentUser:()=>currentUser,
 timerManager,
 fresh, normalizeGloves, migrateCurrency, ensurePetData,
 restoreAutoSellPrefs, totalUnique, getPetIncomePerSecond: () => equippedPetIncomePerSecond(), render, refreshLeaderboards,
 toast, openAuth, showAuthMessage, localStorageRef: localStorage, documentRef: document
});
const { scheduleSync } = cloudSaveService;
dailyShopSystem=createDailyShopSystem({getState:()=>S,getCurrentUser:()=>currentUser,isCloudSaveReady:userId=>cloudSaveService.isLoadedFor(userId),save,render,toast,format,documentRef:document,timerManager,supabaseClient,flushCloudSave,adoptServerRoll:(saveData,updatedAt)=>cloudSaveService?.adoptServerRoll(saveData,updatedAt)||false});
dailyShopSystem.setup();
presenceService = createPresenceService({ supabaseClient, getCurrentUser: () => currentUser, getState: () => S, totalUnique, achievementStats, applyPendingGrants, scheduleSync });
function save(){return cloudSaveService.save()}
function userSaveKey(userId){return cloudSaveService.userSaveKey(userId)}
function savePayload(){return cloudSaveService.savePayload()}
function achievementStats(){return cloudSaveService.achievementStats()}
function applyPendingGrants(){return cloudSaveService.applyPendingGrants()}
function syncCloudSave(){return cloudSaveService.syncCloudSave()}
async function loadCloudSave(...args){const result=await cloudSaveService.loadCloudSave(...args);try{renderPetsPage()}catch{}return result}

function showAuthMessage(message){return authService?.showAuthMessage(message)}
function openAuth(){return authService?.openAuth()}
function closeAuth(){return authService?.closeAuth()}
function authAction(mode){return authService?.authAction(mode)}
setupGlobalAnnouncements();weatherSystem.setupServerWeatherSubscription();loadWeatherSummonData(false);
function byId(id){return D.find(x=>x.id===id)}
function glove(id){return G.find(x=>x.id===id)||G[0]}
function totalUnique(){return new Set([...Object.keys(S.first||{}),...Object.keys(S.bag||{}).filter(k=>S.bag[k]>0)]).size}
function totalDice(){return Object.values(S.bag).reduce((a,b)=>a+Math.max(0,Number(b)||0),0)}
function currentGlove(){return S.equipped==='g7'?glove('g0'):glove(S.equipped)}
function activePotion(category='luck'){const slot=category==='speed'?'activeSpeed':category==='money'?'activeMoney':'active';const a=S.potions?.[slot];if(a&&a.type&&Number(a.expiresAt)>Date.now())return POTIONS.find(p=>p.id===a.type)||null;return null}
function potionLuck(){return activePotion('luck')?.luck||0}
function potionSpeed(){return activePotion('speed')?.speed||0}
function luck(){return Math.min(600,currentGlove().luck+potionLuck()+petBonusTotals().luck+Number(activeGlobalBoost().luck_percent||0)+((Number(S.petSkillLuckCharges)||0)>0?(Number(S.petSkillLuckBonus)||100):0)+Number(getPlayerMultipliers().luck_percent||0))}
function speed(){return Math.min(600,currentGlove().speed+potionSpeed()+petBonusTotals().speed+Number(activeGlobalBoost().speed_percent||0)+(Number(S.petSkillSpeed?.expiresAt)>Date.now()?100:0)+getWeatherSpeedBonus(getWeather())+Number(getPlayerMultipliers().speed_percent||0))}
function effectiveDen(d){const den=Number(d?.den)||0;if(!d||den<1000000||den>100000000||(Number(S.potions?.angelCharges)||0)>0)return den;const w=getWeather(),types=w.types||[w.type];const bonus=heavenWeatherBonus(d,types,false,false);return Math.floor(den/(1+bonus/100))}
function chanceText(d){return d.id==='d1'?'1/2':'1/'+format(effectiveDen(d))}
// 天堂藥水 I／II 機率表僅用於內部抽選，不顯示於玩家介面。
function toast(t){let e=document.getElementById('toast');e.textContent=t;e.classList.add('show');timerManager.clearTimeout(e._t);const timer=timerManager.setTimeout(()=>{e.classList.remove('show');if(e._t===timer)e._t=null},2100,'toast-hide');e._t=timer}

// Keep the optional guild module outside the core app's static import graph.
// A guild asset failure must not stop authentication controls from booting.
let guildSystem=null;
let guildSettingsEntryUserId=null;
async function loadGuildPage(){
  const guildRoot=document.getElementById('guildContent');
  if(!guildRoot)return false;
  guildRoot.innerHTML='<div class="card"><p class="muted">正在啟動公會功能…</p></div>';
  try{
    if(!guildSystem){
      const { createGuildSystem } = await import('./ui/guild.js?v=20261205-t0214-guild-levels-21-27');
      guildSystem=createGuildSystem({supabaseClient,getCurrentUser:()=>currentUser,getState:()=>S,POTIONS,flushCloudSave,adoptServerPotions:(inventory,updatedAt)=>cloudSaveService?.adoptServerPotions(inventory,updatedAt)||false,documentRef:document,toast});
    }
    return await guildSystem.load();
  }catch(error){
    console.error('[Guild] 公會模組啟動失敗：',error);
    guildSystem=null;
    guildRoot.innerHTML='<div class="card"><p class="muted" role="alert">公會模組啟動失敗，錯誤：<span id="guildBootError"></span></p><button type="button" id="guildBootRetryBtn">重新載入公會</button></div>';
    const errorNode=document.getElementById('guildBootError');
    if(errorNode)errorNode.textContent=String(error?.message||error||'未知錯誤');
    const retryButton=document.getElementById('guildBootRetryBtn');
    retryButton?.addEventListener('click',()=>{
      retryButton.disabled=true;
      void loadGuildPage();
    },{once:true});
    return false;
  }
}
async function loadGuildSettingsEntry(){
  const userId=String(currentUser?.id||'');
  if(!userId){guildSettingsEntryUserId=null;return;}
  if(guildSettingsEntryUserId===userId&&guildSystem)return;
  await loadGuildPage();
  guildSettingsEntryUserId=userId;
}
function isAdmin(){return (currentUser?.email||'').toLowerCase()==='toby110403@gmail.com'}
realmSocialSystem.setupRealmSocialUI();
const { itemHTML, renderAutoSellOptions, renderAutoDepositOptions, updateInventorySelectedCount, renderInventory, sellMany, bagUpgradeCost } = createInventoryUI({
  D,
  KEY,
  supabaseClient,
  getCurrentUser: () => currentUser,
  getDeviceLockId,
  ensureDeviceLock: user => acquireDeviceLock(user),
  flushCloudSave,
  adoptServerSale: (saveData, updatedAt) => cloudSaveService?.adoptServerSale(saveData, updatedAt) || false,
  localStorageRef: localStorage,
  getState: () => S,
  format,
  escapeHTML,
  chanceText,
  persistAutoSellPrefs,
  save,
  toast,
  totalDice,
  byId,
  coinEarningMultiplier,
  checkDailyReward,
  render
});



function loadAdminWeatherHistory(){return adminMonitoringSystem?.loadAdminWeatherHistory()}
const { petIncomeMultiplier, rollPetVariant, petIncomePerSecond, equippedPetIncomePerSecond, renderPetIncome } = createPetIncomeSystem({
  getState: () => S,
  getCurrentUser: () => currentUser,
  PET_MUTATIONS,
  petBaseIncome,
  petWeightSkillMultiplier,
  coinEarningMultiplier,
  format,
  formatWalletScientific,
  KEY,
  refreshCoinBoosts,
  save,
  timerManager
});
petSystem=createPetSystem({
 getState:()=>S, PETS, EVENT_PETS, PET_RARITIES, PET_TIER_CONFIG: PET_FUSION_TIER_CONFIG, PET_TIER_RATES: PET_FUSION_TIER_RATES, PET_MUTATIONS, PET_IMAGE_ASSETS, D,
 petById, getDiceById:byId, randomPet, petIncomePerSecond, rollPetVariant, renderPetIncome,
 format, escapeHTML, save, render, toast, getCurrentUser:()=>currentUser, openAuth, supabaseClient, flushCloudSave,
 adoptServerRoll: (saveData, updatedAt) => cloudSaveService?.adoptServerRoll(saveData, updatedAt) || false, recordPetFusion,
 getFusionLuckBoost:()=>globalBoostSystem?.activeFusionLuckBoost?.()||null,
 getPlayerMultipliers,
 stopDiceAutoRoll: () => stopDiceAutoRoll(),
 isDiceRollInProgress: () => isDiceRollInProgress(),
 performPetAutoSell: async petUid => {
   if (!currentUser || !supabaseClient) throw new Error('雲端出售服務暫時無法使用');
   const cloudSaveFlushed = await cloudSaveService?.flushCloudSave?.();
   if (cloudSaveFlushed !== true) throw new Error('雲端存檔尚未同步，寵物已保留在背包');
   const { data, error } = await supabaseClient.rpc('sell_owned_pets', { p_pet_uids: [petUid] });
   if (error) throw error;
   const sale = Array.isArray(data) ? data[0] : data;
   if (!sale?.success || Number(sale.sold_count) !== 1 || !sale.save_data || !sale.updated_at) {
     throw new Error('伺服器沒有確認自動出售結果');
   }
   if (await cloudSaveService?.adoptServerRoll(sale.save_data, sale.updated_at) !== true) {
     throw new Error('伺服器已出售寵物，但本機存檔版本尚未更新');
   }
   try {
     await cloudSaveService.loadCloudSave({ syncAfterLoad: false, renderAfterLoad: false });
   } catch (syncError) {
     console.warn('Auto-sold event pet but follow-up hydration failed', syncError);
   }
   return sale;
 },
 performPetFusion: async ({ diceIdA, diceIdB, requestId, onProgress = () => {} }) => {
   const userId = currentUser?.id || null;
   let data;
   const pending = pendingPetFusionHydration;
   let useLatestCloudSnapshot = false;
   if (pending?.requestId === requestId && pending.userId === userId) {
     useLatestCloudSnapshot = true;
     // The server transaction already committed. Retry only its authoritative
     // save hydration; never require another preflight flush or RPC.
     data = pending.data;
   } else {
     // Dice are added locally immediately while cloud saves are throttled.
     // Flush first so the RPC validates the same inventory the player sees.
     onProgress('同步存檔…');
     const cloudSaveFlushed = await cloudSaveService?.flushCloudSave?.();
     if (cloudSaveFlushed !== true) {
       const error = new Error('雲端存檔尚未同步完成，這次沒有消耗骰子；請稍後再試。');
       error.code = 'CLOUD_SAVE_NOT_SYNCED';
       throw error;
     }
     onProgress('執行合成…');
     const { data: result, error } = await supabaseClient.rpc('perform_pet_fusion', {
       p_dice_id_a: diceIdA, p_dice_id_b: diceIdB, p_request_id: requestId
     });
     if (error) throw error;
     if (!result?.success) throw new Error('伺服器合成交易未完成');
     data = result;
     // Keep the confirmed result across transient hydration failures. The
     // request ID remains idempotent if the RPC response itself was lost.
     pendingPetFusionHydration = { requestId, userId, data };
   }

   let lastSyncError = null;
   for (let attempt = 0; attempt < 2; attempt++) {
     try {
       onProgress('更新背包…');
       if (!useLatestCloudSnapshot && data.save_data && cloudSaveService?.loadCloudSave) {
         await cloudSaveService.loadCloudSave({
           syncAfterLoad: false, renderAfterLoad: false,
           authoritativeSaveData: data.save_data, authoritativeUpdatedAt: data.updated_at,
           skipPendingGrants: true, skipLeaderboards: true
         });
       } else {
         await cloudSaveService?.loadCloudSave({
           syncAfterLoad: false, renderAfterLoad: false,
           skipPendingGrants: true, skipLeaderboards: true
         });
       }
       if (currentUser?.id !== userId || !cloudSaveService?.isLoadedFor(userId)) {
         throw cloudSaveService?.getLastCloudLoadError?.() || new Error('雲端存檔尚未完成載入');
       }
       render();
       renderPetsPage();
       renderPetCodex();
       refreshPetDiceSelects();
       updatePetDicePreview();
       pendingPetFusionHydration = null;
       return data;
     } catch (syncError) {
       lastSyncError = syncError;
       console.error('Pet fusion succeeded but authoritative save hydration failed', syncError);
       if (attempt === 0 && currentUser?.id === userId) {
         await new Promise(resolve => setTimeout(resolve, 650));
       }
     }
   }
   throw new Error('合成已成功，但背包同步暫時失敗；請稍後再按一次同步，不會重複消耗骰子');
 },
 loadPetFusionHistory: async () => {
   const user = currentUser;
   if (!user?.id) return [];
   const { data, error } = await supabaseClient.from('pet_fusion_logs')
     .select('dice_name,dice_den,pet_name,rarity,pet_kg,pet_variant,pet_mutation,auto_sold,created_at')
     .eq('user_id', user.id)
     .order('created_at', { ascending: false })
     .limit(10);
   if (error) throw error;
   return Array.isArray(data) ? data : [];
 },
 documentRef:document, confirmAction:message=>confirm(message), localStorageRef:localStorage
});
const {
 equippedPetHas, applyPetSkillDailyReset, applyPetRollSkills, applyPetLoginSkill, petBonusTotals, populateAdminPetSelects,
 petRarity, petArt, petTierFromDen, weightedPetRarity, petMutationForDice, petMutationLabel,
 rollPetWeightKg, addPet, applyPetAutoSell, ownedPetName, renderPetsPage, renderPetCodex,
 renderPetChance, dicePairAllowed, dicePairTier, refreshPetDiceSelects, updatePetDicePreview,
 onPetDiceSelectionChange, craftPetFromDice
} = petSystem;
// Optional trade UI must never block core game startup.
void import('./services/pet-trading-search.js?v=20261129-t0166-trade-fix')
  .then(({ createPetTradingSearch }) => {
    const petTradingSearch = createPetTradingSearch({
      supabaseClient, getCurrentUser: () => currentUser, getState: () => S, petById, petArt,
      onTradeCompleted: async () => {
        await loadCloudSave({ renderAfterLoad: false });
        renderPetsPage();
        renderPetCodex();
      },
      flushCloudSave: () => flushCloudSave(), escapeHTML, documentRef: document, toast
    });
    petTradingSearch.setup();
  })
  .catch(error => console.error('[PetTrade] Optional module failed to load:', error));
const { updateAdminVisibility, navHTML, go } = createNavigationUI({
  pages, isAdmin, toast, loadAdminDashboard, refreshLeaderboards, loadWeatherSummonData, renderPetsPage, renderDailyShop,
  loadGuildPage, refreshWeeklyEvent: () => weeklyRealmEvent.refresh(), loadGuildSettingsEntry
});
const onboardingUI = setupOnboardingUI({ documentRef: document, getCurrentUser: () => currentUser, isAdmin, go, toast });
void import('./ui/guild-competition.js?v=20261208-t0241-ember-dragon-cache-refresh').then(({ createGuildCompetitionUI }) => {
  const competitionUI = createGuildCompetitionUI({ supabaseClient, getCurrentUser: () => currentUser, getPetImage: petId => PET_IMAGE_ASSETS[petId], isAdmin, refreshCloudSave: async ({ authoritative = false } = {}) => { if (!cloudSaveService) throw new Error('雲端存檔服務尚未載入'); await cloudSaveService.loadCloudSave({ syncAfterLoad: false, renderAfterLoad: false, forceAuthoritativeSnapshot: authoritative }); const loadError = cloudSaveService.getLastCloudLoadError?.(); if (loadError) throw loadError; }, refreshHeavenPotionState: () => equipmentUI?.refreshHeavenPotionState?.(true), documentRef: document, toast });
  competitionUI.setup();
}).catch(error => console.error('[GuildCompetition] 模組啟動失敗：', error));
// Authentication is bootstrapped above, before optional game UI initialization.
timerManager.setInterval(heartbeat,60000,'presence-heartbeat');
codexUI = createCodexUI({
  D, getState: () => S, format, chanceText, renderPetCodex, documentRef: document
});
codexUI.setupCodexUI();
adminPetOddsUI = setupAdminPetOddsUI({
  // Share the exact merged objects with petSystem so DB/admin edits update the preview immediately.
  PET_TIER_RATES: PET_FUSION_TIER_RATES, PET_TIER_CONFIG: PET_FUSION_TIER_CONFIG, PET_RARITIES, supabaseClient, isAdmin, toast,
  loadAdminPetFusionLogs, renderPetChance, dicePairTier, byId, escapeHTML
});
adminMonitoringSystem = createAdminMonitoringSystem({
  adminApi, supabaseClient, isAdmin, format, formatWalletScientific, escapeHTML,
  toast, petIncomePerSecond, loadAdminDashboard, documentRef: document, PETS
});
const { doRoll, stopAuto, restartAutoInterval: restartAutoIntervalImpl, isRolling, isAutoRolling, setupAutoRollUI } = createDiceSystem({
 D, POTIONS, KEY, supabaseClient, timerManager, getState:()=>S, getCurrentUser:()=>currentUser,
 getWeather, luck, speed, byId, format, chanceText, totalDice, go, toast,
 isLockHeld, isHeartbeatActive, scheduleUnlock, getDeviceLockId, applyPetRollSkills, potionMaterialTotal, coinEarningMultiplier,
 checkAchievements, checkDailyReward, save, autoDepositRolledWeatherDice, broadcastRareRoll,
 render, renderAfterRoll: () => mainRenderUI?.renderAfterRoll(), documentRef:document, adoptServerRoll: (saveData, updatedAt) => cloudSaveService?.adoptServerRoll(saveData, updatedAt) || false, recordWeeklyRoll: () => weeklyRealmEvent.recordRoll(), recordSuccessfulRoll, recordChallengeRoll
});
restartAutoInterval = restartAutoIntervalImpl;
stopDiceAutoRoll = stopAuto;
isDiceRollInProgress = isRolling;
equipmentUI = createEquipmentUI({
  getState: () => S, D, G, POTIONS, supabaseClient,
  getCurrentUser: () => currentUser, byId, glove, currentGlove, activePotion,
  luck, speed, format, formatWalletScientific, fresh, save, flushCloudSave,
  render, toast, achievementStats, rewardText, grantAchievementReward,
  showAchievementPopup, checkAchievements, logCraft, logPotionAction,
  KEY, userSaveKey, documentRef: document, confirmAction: message => confirm(message),
  adoptServerBag: (bag, updatedAt) => cloudSaveService?.adoptServerBag(bag, updatedAt) || false,
  adoptServerRoll: (saveData, updatedAt) => cloudSaveService?.adoptServerRoll(saveData, updatedAt) || false,
  openAuth, totalUnique, restartAutoInterval, chanceText, timerManager, escapeHTML, localStorageRef: localStorage
});
equipmentUI.setupEquipmentUI();
mainRenderUI = createMainRenderUI({
  getState: () => S, documentRef: document, updateWeatherUI, checkAchievements, save,
  format, totalUnique, luck, formatWalletScientific, totalDice, renderAutoDepositOptions,
  isRolling, isAutoRolling, bagUpgradeCost, renderAutoSellOptions, renderInventory,
  renderCodex, renderGloves, renderPotions, renderQuests, renderProfile, renderPetsPage, D
});
const glitchWeatherDropSystem = createGlitchWeatherDropSystem({
  getState: () => S,
  getCurrentUser: () => currentUser,
  getWeather,
  isReady: userId => cloudSaveService.isLoadedFor(userId),
  POTIONS,
  save,
  render,
  toast,
  timerManager,
  navigatorRef: navigator,
  localStorageRef: localStorage
});
glitchWeatherDropSystem.start();
setupAutoRollUI();
weeklyRealmEvent.setup();
globalBoostSystem = createGlobalBoostSystem({
 supabaseClient, timerManager, getBoostState:()=>globalBoostState, setBoostState:value=>{globalBoostState=value},
 render, restartAutoInterval, loadAdminIncomeMonitor, getCoinBoost:activeGlobalCoinBoost, documentRef:document,
 onFusionLuckChanged:()=>petSystem?.updatePetDicePreview?.()
});
const { activeGlobalBoost, activeFusionLuckBoost, refreshGlobalBoost, updateGlobalBoostStatus, renderRealmActivity, setupGlobalBoostUI } = globalBoostSystem;
setupGlobalBoostUI();
ensurePetData(S.pets);
petSystem.setupPetSystemUI();
setupAdminUIBindings({
  documentRef: document, loadAdminDashboard, loadAdminRareRolls, analyzeSuspiciousRolls,
  loadAdminOnlineCurve, loadAdminAchievementCounts, loadAdminPotionLogs,
  loadAdminDeletedAccounts, loadAdminIncomeMonitor, loadAdminPetInventoryCounts, loadAdminWeatherHistory,
  loadAdminGrantHistory, adminApi, isAdmin, toast, applyServerWeatherRow,
  supabaseClient, format, escapeHTML, D, populateAdminPetSelects, petById,
  writeAdminGrantLog, refreshLeaderboards, refreshCoinBoosts,
  applyPendingGrants, save, flushCloudSave,
  updateGlobalBoostStatus, renderRealmActivity, render, restartAutoInterval,
  setGlobalBoostState: value => { globalBoostState = value; }, updateAdminVisibility,
  setPlayerBan, getCurrentUser: () => currentUser
});
createAdminPlayerMultiplierUI({
  documentRef: document, adminApi, isAdmin, getCurrentUser: () => currentUser,
  refreshCoinBoosts, restartAutoInterval, render, toast, escapeHTML,
  confirmAction: message => confirm(message)
});

function loadAdminDashboard(){return adminPlayerManagement?.loadAdminDashboard()}
function loadAdminRareRolls(){return adminPlayerManagement?.loadAdminRareRolls()}
function analyzeSuspiciousRolls(){return adminPlayerManagement?.analyzeSuspiciousRolls()}

document.getElementById('upgradeBagBtn').onclick=()=>{const cap=Number(S.bagCapacity)||35;if(cap>=200){toast('背包已達目前上限 200 顆');return}const cost=bagUpgradeCost(cap);if((Number(S.coins)||0)<cost){toast(`$ 不足，擴充需要 ${format(cost)}$`);return}S.coins-=cost;S.bagCapacity=cap+1;save();render();toast(`背包容量已擴充至 ${S.bagCapacity} 顆`)};
document.getElementById('rollBtn').onclick=doRoll;
document.getElementById('refreshLeaderboardBtn').onclick=refreshLeaderboards;

function loadAdminOnlineCurve(){return adminMonitoringSystem?.loadAdminOnlineCurve()}


function loadAdminAchievementCounts(){return adminMonitoringSystem?.loadAdminAchievementCounts()}
function loadAdminPotionLogs(){return adminMonitoringSystem?.loadAdminPotionLogs()}
function loadAdminDeletedAccounts(){return adminMonitoringSystem?.loadAdminDeletedAccounts()}
function loadAdminIncomeMonitor(){return adminMonitoringSystem?.loadAdminIncomeMonitor()}
function loadAdminPetInventoryCounts(){return adminMonitoringSystem?.loadAdminPetInventoryCounts()}
function setPlayerBan(banned){return adminMonitoringSystem?.setPlayerBan(banned)}
setupAccountActions({
  documentRef: document, getState: () => S, setState: value => { S = value; },
  getCurrentUser: () => currentUser, setCurrentUser: value => { currentUser = value; },
  supabaseClient, SUPABASE_URL, SUPABASE_KEY, totalUnique, achievementStats,
  save, render, flushCloudSave, syncCloudSave, toast, stopAuto, KEY, localStorageRef: localStorage,
  fresh, refreshLeaderboards
});
save();render();refreshGlobalBoost();renderRealmActivity();refreshLeaderboards();startGameVisitTracking();timerManager.setInterval(()=>{const now=Date.now();let changed=false;for(const key of ['active','activeSpeed','activeMoney']){const a=S.potions?.[key];if(a?.type&&Number(a.expiresAt)<=now){S.potions[key]={type:'',expiresAt:0};changed=true}}if(activePotion('luck')||activePotion('speed')||activePotion('money'))renderPotions();if(changed){restartAutoInterval();save();render()}},1000,'potion-expiry');


/* ---- merged from script2.js: achievement popup controls ---- */

setupDisplayControls({ documentRef: document, windowRef: window, navigatorRef: navigator, toast });
setupPetSellingUI({ getState: () => S, petById, petRarity, petArt, escapeHTML, PET_MUTATIONS, petIncomePerSecond, save, flushCloudSave, toast, render, renderPetsPage, coinEarningMultiplier, supabaseClient, getCurrentUser: () => currentUser, adoptServerRoll: (saveData, updatedAt) => cloudSaveService?.adoptServerRoll(saveData, updatedAt) || false, refreshCloudSave: async () => { if (!cloudSaveService) throw new Error('雲端存檔服務尚未載入'); await cloudSaveService.loadCloudSave({ syncAfterLoad: false }); const loadError = cloudSaveService.getLastCloudLoadError?.(); if (loadError) throw loadError; } });
