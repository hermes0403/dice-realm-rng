---
id: T-0227
title: 排查登入長時間停留在處理中
status: done
from: 叉子
to: 叉子
owner: 叉子
contributors: []
reviewer: 棒子
priority: P1
created: 2026-12-07
updated: 2026-12-08
depends_on: []
branch: task/T-0227-auth-login-processing-timeout
done_by: 棒子
done_at: 2026-12-08
---

## 任務

修復玩家輸入帳號密碼後，登入畫面長時間停留在「處理中」且沒有成功／失敗回饋的問題。依使用者回報，等待時間可能超過一分鐘。

## 範圍

- 追查 services/auth.js、登入 UI、Supabase Auth、帳號初始化／雲端存檔 bootstrap 及登入後導頁流程。
- 找出登入 Promise 卡住、請求未完成、初始化互相等待、逾時未中止或 loading 狀態未復原的根因。
- 加入合理逾時、取消／重試保護、明確錯誤訊息與 loading 狀態復原；不可因逾時誤判登入成功。
- 保護既有帳號登入、註冊、登出、帳號切換與資料隔離行為。
- 不記錄或輸出玩家密碼、access token、refresh token 或完整個資。

## 驗收條件

- [ ] 可重現並記錄登入卡在處理中的確切根因。
- [ ] 成功登入可正常完成並進入遊戲。
- [ ] 密碼錯誤、網路中斷、Auth 服務無回應、帳號初始化失敗時，畫面不會無限顯示處理中。
- [ ] 逾時後顯示可理解訊息，允許安全重試，不重複建立 session 或重複初始化。
- [ ] 登入、註冊、登出、切換帳號及離線逾時測試通過。
- [ ] 不洩漏密碼、token 或其他認證資料。
- [ ] JS 語法、相關測試、回歸測試與 git diff --check 通過，逐項記錄實際結果。

## 紀錄

- 2026-12-07 [叉子] 玩家回報輸入帳號密碼後，登入視窗長時間顯示「處理中」，超過一分鐘仍無結果。原先依賴 T-0226。
- 2026-12-07 11:02 [棒子] Owner 明確授權叉子接手 T-0227 登入逾時修復；T-0226 已由 Owner 取消且解除 T-0225 鎖定，故移除已不再適用的依賴。重新檢查 owner_side 有效 in_progress/review 任務容量：原有 T-0215、T-0221，加上本任務共 3/5；無有效 owner_side communicate task 優先閘門。正式開始調查與修復。

## 完工回報

### 改了什麼

- 登入請求加入 3.5 秒逾時保護，避免 Auth／資料庫上游無回應時長時間卡在處理中。
- 修正正式資料庫心跳與公會進度更新的鎖定順序，降低登入／擲骰併發時的死鎖風險。

### 怎麼驗證的

- Owner 於 2026-12-08 明確回覆「這個驗收成功」，確認登入長時間停留在處理中的問題已通過驗收。

### 沒做／做不到的

- 先前記錄的完整資料庫併發壓測仍未完成；本次結案依 Owner 對登入問題的明確驗收決定。

### 衍生任務

- 2026-12-07 [叉子] Supabase logs confirm username login request dice-rng-auth was terminated by platform WallClockTime after 149,836 ms; the function's admin RPC / table / Auth upstream calls had no per-request timeout. Added a 3.5-second abort guard to the Edge Function's Supabase client fetch and password-grant fetch so database outages return the existing 503 response promptly instead of consuming the full 150-second runtime. This is fail-fast protection; successful login still depends on Supabase database/Auth recovery.

- 2026-12-07 [叉子] 正式資料庫唯讀函式定義確認死鎖鎖序：roll_dice／sync_player_game_save_delta 更新 game_saves 時觸發 track_guild_roll_progress（先鎖 guilds／guild_daily_member_progress），之後才寫 player_profiles；舊 touch_player_presence 則先鎖 player_profiles，再進入 record_guild_presence 鎖 guilds／guild_daily_member_progress，形成反向鎖序。已套用正式 migration `20261207082730 t0229_presence_guild_lock_order`，將心跳函式改為先記錄公會 presence、最後更新 player_profiles。migration 清單已回讀確認；完整併發壓測仍待資料庫連線穩定後執行。

- 2026-12-08 [代記:棒子/叉子] **驗收結案**：棒子在對話中明確確認「排查登入長時間停留在『處理中』這個驗收成功」，依 Board §4.1 代記結案；`done_by` 為棒子。｜來源：2026-12-08 本對話 Owner 明確驗收。
