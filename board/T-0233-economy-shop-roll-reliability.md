---
id: T-0233
title: 修復金幣回退、商店購買失敗與抽骰卡住
status: in_progress
from: 棒子
to: 叉子
owner: 叉子
contributors: []
reviewer: 棒子
priority: P1
created: 2026-12-09
updated: 2026-12-09
depends_on: []
branch: task/T-0233-economy-shop-roll-reliability
done_by:
done_at:
---

## 任務

全面追查並修復玩家回報的金幣回退、商店／道具購買失敗，以及手動或自動抽骰偶發卡住問題。以最新 main 為唯一程式基準，逐一核對前端流程、伺服器 RPC、雲端存檔快照、交易冪等性及錯誤恢復。

## 範圍與禁止

- 金幣：追查被動收益、任務／成就獎勵、出售收入、購買扣款及伺服器快照覆蓋競態；修正權威狀態同步，避免舊快照覆蓋較新的合法收益。
- 購買：盤點每日商店、活動蛋、手套、藥水、合成材料及其他可購買項目的實際 handler／RPC；核對餘額、庫存、扣款、發貨、重複點擊、併發、rollback 與回傳快照。
- 抽骰：追查 roll RPC timeout、鎖定釋放、自動抽骰 watchdog、稀有揭曉視窗及手動確認等待；避免任何錯誤路徑永久卡住，同時保留正常揭曉流程。
- 為每個確認根因新增可重現的回歸測試；執行相關測試、完整回歸、語法檢查及 diff check，逐項記錄實際結果。
- 不修改骰子機率、商品價格、獎勵數值或既有遊戲平衡；若規格不明先列出證據。
- 不直接修改、補發、扣除或清除玩家正式資產／存檔；不得接受客戶端任意金幣餘額或交易結果。
- 正式 Supabase migration／RPC 部署、正式資料修補、GitHub Pages 部署及 PR 合併，均須另有明確授權；本任務可完成程式分支修改、測試及交付準備。
- 不覆蓋 T-0215、T-0221、T-0232 或其他任務的既有成果；如發現檔案／分支衝突，先隔離並記錄。

## 驗收條件

- [ ] 金幣回退有可重現根因與修正，合法收益不會被較舊快照覆蓋。
- [ ] 每一種可購買項目均有購買入口、RPC 契約、扣款／發貨結果及錯誤恢復盤點。
- [ ] 相關購買交易具備伺服器權威餘額檢查、原子扣款發貨、併發保護及冪等重試。
- [ ] 手動／自動抽骰及稀有揭曉流程在成功、逾時、拒絕與網路錯誤後均能釋放鎖定並恢復。
- [ ] 新增並通過金幣快照競態、購買失敗／rollback／重複請求、抽骰逾時／揭曉卡住等回歸測試。
- [ ] 相關測試、完整回歸、語法檢查及 git diff check 均記錄實際命令與結果。
- [ ] 未修改玩家正式資料；未授權的正式環境操作及部署明確列為未執行。
- [ ] 提交修改檔案、commit、測試證據、風險與未完成事項，交棒子檢視。

## 紀錄

- 2026-12-09 [叉子] 依棒子本次要求建立。Owner-side 開工准入：最新 main 上有效 in_progress 任務為 T-0215、T-0221、T-0232，共 3/5；T-0222 的接收方是老查，未觸發 owner_side Communicate 優先閘門；未發現其他指派給叉子且有效的 open／in_progress Communicate task。兩道閘門均未阻擋，依棒子指示轉為 in_progress。工作分支由最新 main 建立，基準 SHA `1627eac36dfec9f3f9a9780167a02c9e72ef90e4`。已建立工作分支並提交初版修復，PR #605 為 draft，待測試及審查。正式 migration、正式資料修補及 Pages 部署尚未執行。

- 2026-12-09 [叉子] 正式環境 24 小時紀錄：roll_dice 36 次 HTTP 500；sync_player_game_save_delta 4 次 HTTP 500；purchase_daily_shop_item 10 次成功、7 次因售罄回傳 400。Postgres 錯誤聚合顯示 statement timeout、deadlock，競賽 helper 對 active event 使用 FOR UPDATE 是全玩家共享鎖競爭來源之一。
- 2026-12-09 [叉子] PR #605 已包含金幣快照合併、揭示等待逾時、每日商店重複點擊與售罄刷新、競賽列鎖 FOR SHARE migration，以及對應回歸測試和快取版本更新。測試尚未實際執行；正式 DB migration 和 Pages 部署尚未執行。

- 2026-12-09 [叉子] 將快照採納改為非同步後，已同步更新每日商店、寵物鎖定／自動出售、藥水合成／使用／狀態刷新、手套購買／合成等呼叫端，避免 Promise 被當成同步成功值。Dice roll save regression workflow #3413 已通過（含相關 JS 語法檢查與指定回歸測試）；完整全站回歸尚待執行。

- 2026-12-09 [叉子] 正式資料庫另有藥水合成材料不足 92 次、天堂藥水未持有 38 次拒絕紀錄。雲端藥水合成／使用現在先 flushCloudSave，再呼叫伺服器 RPC，避免本機材料／庫存尚未同步時被伺服器拒絕；手套購買與天氣轉換器流程原本已有同步前置。同步更新 equipment/potions/gloves 快取版本。
- 2026-12-09 [叉子] Dice roll save regression workflow #3418 通過：相關 JS 語法檢查及指定回歸測試全部成功，包含每日商店、天堂藥水、快照差額、稀有揭示逾時、非同步採納呼叫端與競賽列鎖測試。完整全站 pre-merge suite 尚未在最新 head 重跑；正式 DB migration、玩家資料修補與 Pages 部署仍未執行。

- 2026-12-09 [叉子] Pre-merge safety gate workflow #820 在最新修正 head 通過：全站 JS／MJS 語法檢查、完整 `tests/*.test.js` 與 `tests/*.test.mjs` 回歸，以及 `git diff --check` 全部成功。
