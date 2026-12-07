---
id: T-0228
title: Owner-side 伺服器權威骰子出售交易
status: in_progress
from: 棒子
to: 叉子
owner: 叉子
contributors: []
reviewer: 棒子
priority: P1
created: 2026-12-07
updated: 2026-12-07
depends_on: []
branch: task/T-0228-owner-server-authoritative-sale
done_by:
done_at:
---

## 任務

由棒子方接手建立正式伺服器權威骰子出售交易，解決目前手動出售直接修改本機背包／金幣、與自動出售交易路徑分離的問題。不得修改或接管協作者方 T-0006／T-0007 任務檔案及其歸屬；本任務建立獨立 Owner-side 實作與部署路徑，並在整合前檢查與既有 roll_dice、存檔邊界及資料庫函式相容性。

## 範圍與禁止

- 盤點現行 Supabase schema、roll_dice、sync_player_game_save_delta、玩家裝置鎖及資產快照。
- 設計並實作伺服器端出售 RPC：伺服器讀取真實背包、驗證骰子 ID／數量／鎖定狀態、依正式售價及倍率規則計價、原子扣除骰子並增加金幣。
- 支援單顆、多選、全選與重試冪等；重複 request ID 不得重複入帳，併發擲骰／出售不得超賣或覆蓋。
- 前端呼叫契約、RLS／EXECUTE 權限、固定 search_path、錯誤碼及伺服器快照更新。
- 不修改 T-0006／T-0007 任務檔、原任務狀態、分支或既有協作者成果；不直接修改玩家正式資產、不人工補發或扣除骰子／金幣。
- 不在未驗證正式資料庫 migration 與 RPC 契約前切換正式玩家出售流程。

## 驗收條件

- [ ] 出售計算及資產更新完全由伺服器執行，客戶端不可指定售價、金幣增量或出售後背包。
- [ ] 單顆、多選、全選及重複請求符合同一權威規則。
- [ ] 鎖定骰子、數量不足、無效骰子、跨帳號、併發、重複 request ID 均安全拒絕或回傳原結果。
- [ ] 出售扣骰與金幣入帳原子提交；失敗 rollback。
- [ ] migration、RLS、EXECUTE、固定 search_path、身份驗證與授權檢查完成。
- [ ] 真實目標 Supabase 環境 migration 與 RPC 部署已驗證；測試含實際 exit code。
- [ ] 前端串接契約與 T-0225 相容；不污染 T-0006／T-0007 協作者成果。
- [ ] 相關測試、語法檢查及 git diff --check 通過。

## 紀錄

- 2026-12-07 11:02 [棒子] 明確授權叉子接手伺服器權威出售交易，建立 Owner-side 任務，不改變協作者方 T-0006／T-0007 的任務歸屬。開工閘門：原 owner_side active 任務 T-0215、T-0221；本任務為 3/5。Owner-side 無有效 in_progress communicate task。開始實作前先核對 Supabase 與 GitHub 工作環境。

## 完工回報

### 改了什麼

### 怎麼驗證的

### 沒做／做不到的

### 衍生任務

- 2026-12-07 11:10 [叉子] Supabase 專案狀態為 ACTIVE_HEALTHY，但兩次唯讀資料庫查詢（函式目錄查詢及 public/private 資料表盤點）均因資料庫連線逾時終止；依 Supabase 工具規範停止重試同一連線方式。尚未讀取正式 schema／函式定義，也未執行 migration。解除阻塞條件：Supabase SQL 連線恢復，能完成唯讀 schema／RPC／存檔邊界盤點並取得可驗證資料庫結果。未修改玩家資料。

- 2026-12-07 16:30 [叉子] 已完成正式 schema 盤點並解除原 SQL 連線阻塞：確認目前沒有骰子出售 RPC；`sell_owned_pets(text[])` 是寵物出售，不能拿來處理骰子。手動骰子出售只改本機 bag／coins；`sync_player_game_save_delta` 明確排除 bag、coins，不會把這些本機變更寫入雲端。確認 `roll_dice` 的權威倍率規則為 max(全域／個人 coin boost) × money potion（money1=2.5、money2=5，倍率上限 5000），手動出售現有規則為每顆 1 coin × coinEarningMultiplier。已套用 T-0229 修正 presence／roll 的反向鎖序。現在開始建立獨立的骰子出售 RPC 與前端串接；不修改 T-0006／T-0007。

- 2026-12-07 16:35 [叉子] **交易設計與前端實作**：已建立 `public.sell_owned_dice(uuid,text,jsonb)` migration 草稿與 `private.player_dice_sale_requests` 冪等帳本。交易先鎖 game_saves，再核對同 request_id 的 device／payload，驗證有效裝置鎖、骰子 catalog、背包數量與 lockedDice index，依伺服器 coin boost／money potion 計價，原子更新 bag、lockedDice、coins、quest.coinsEarned、player_profiles。重試會回傳最新雲端快照，避免逾時後重複出售。前端單顆／多選共用 RPC，先 flush 雲端存檔，成功後只採用伺服器 save_data；網路結果不明時保存 request_id 供冪等重試。已新增 service 與回歸測試；migration 尚未套用正式資料庫，尚未部署前端。

- 2026-12-07 16:49 [叉子] **驗證與正式資料庫阻塞**：專用 `Dice sale transaction tests` 通過，`Auth flow regression tests` 通過，Node syntax checks 通過；全站 regression 仍有兩項既有快取／T-0114 測試失敗，出售測試本身沒有失敗。首次 rollback-only RPC 測試抓到 PostgreSQL 不支援 `jsonb_object_length(jsonb)`，該交易在任何存檔／玩家資料更新前即中止。已修正原始 migration，另準備 `t0228_dice_sale_jsonb_key_count_fix` 補丁；正式套用與 migration 清單回讀均遇到 Supabase connection timeout，套用狀態目前無法確認。**保持 PR draft，不部署前端**，待資料庫連線恢復後先確認補丁版本，再做 rollback-only sale transaction test。

- 2026-12-07 [叉子] **售價規則補充**：現行實際多選介面原本是每顆 1 coin，舊 `sellMany` helper 則會套用 `coinEarningMultiplier()`；兩者規則不一致。Owner-side RPC 統一採用既有倍率 helper 對應的伺服器權威規則（全域／個人 boost 取較大值，再乘 money potion，上限 5000），讓單顆／多選／全選使用同一計價方式，客戶端不再傳入金額。

- 2026-12-07 [叉子] **故障時間線補查**：Supabase log 顯示台灣時間 09:25 已出現 PostgREST `PGRST002` 與 API 503；第一批 `sync_player_game_save_delta` 503 約在 09:33，出售修復任務約 10:02 才開始。現行出售 UI 沒有獨立 sale RPC，出售後只呼叫一般存檔同步，因此無法從 logs 區分那幾筆 sync 是出售後同步或一般自動存檔；也沒有證據能把 09:25 已開始的 API 故障直接歸因於出售程式。資料庫 Health API 仍顯示 Data API 最近 50 次請求 100% 失敗，PGRST002 持續到 16:49 左右。這是目前阻止補丁驗證與前端部署的主要障礙。
