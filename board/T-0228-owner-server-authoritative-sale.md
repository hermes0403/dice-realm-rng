---
id: T-0228
title: Owner-side 伺服器權威骰子出售交易
status: blocked
from: 棒子
to: 叉子
owner: 叉子
contributors: []
reviewer: 棒子
priority: P1
created: 2026-12-07
updated: 2026-12-08
depends_on: []
branch: task/T-0228-owner-server-authoritative-sale-rebased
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

- 2026-12-08 06:20 [叉子] Supabase 唯讀連線恢復。確認正式 DB 已有 `public.sell_owned_dice(uuid,text,jsonb)`、私有冪等帳本及 87 筆骰子 catalog，但部署函式仍含 PostgreSQL 不支援的 `jsonb_object_length()`，因此請求會在清單驗證階段失敗。已套用 `t0228_dice_sale_jsonb_key_count_fix` migration，回讀確認函式改用 `jsonb_object_keys()` 計數、authenticated EXECUTE 權限仍在，未讀取或修改任何玩家資產。舊分支含過期登入／骰子模組版本，改由目前 main 建立 rebased 分支，避免合併時覆蓋已修復登入程式。

- 2026-12-08 [叉子] 正式 DB 的出售 RPC JSONB key-count 修正已套用並驗證；前端單顆／多選出售已改接伺服器交易，adoptServerSale 版本保護測試通過。Full game regression、Auth flow、Dice sale transaction tests 等 23 項檢查通過。Board lifecycle validation 為既有 T-0226 reviewer 與 task index 問題，未修改其他任務歷史。PR #588 等待 Owner review 與 main branch protection。

- 2026-12-08 [叉子] 二次檢查發現 `services/cloud-save.js` 新增 `adoptServerSale` 後，主程式與 Service Worker 原本仍引用舊模組快取鍵，可能載入不到新方法。已更新主程式／SW 的 cloud-save 模組版本，並同步修正相應快取回歸測試；重新跑完整 CI 後再送審。

- 2026-12-08 [叉子] 最終驗收：Dice sale transaction tests、Cloud save rollback、Dice roll save、Full game regression、Auth flow 等核心檢查全數通過；Board lifecycle validation 仍因既有 T-0226 reviewer 欄位及 T-0225～T-0228 task index 問題失敗，與出售程式無關，未擅改其他任務。前端尚未合併／部署，等待 Owner review 與 main branch protection。
