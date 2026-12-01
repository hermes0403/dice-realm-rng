---
id: T-0177
title: 修正雲端存檔 RPC 拒絕 rollHistory 並獨立驗證資料安全
status: in_progress
from: 棒子
to: 叉子
owner: 叉子
contributors: []
reviewer: 棒子
priority: P0
created: 2026-12-01
updated: 2026-12-01
depends_on: []
branch: task/T-0177-cloud-save-rpc-roll-history
done_by:
done_at:
---

## 任務

獨立驗證 T-0190 合併後的雲端存檔與登出安全，修復已確認的正式資料庫 RPC 欄位白名單錯誤。前端 `savePayload()` 會送出 `rollHistory`，但正式 `public.sync_player_game_save_delta` 未允許此欄位，造成存檔 patch 被整批拒絕。近 24 小時記錄到 243 次 HTTP 400，PostgreSQL 錯誤訊息為 `Save patch contains unsupported fields`。

## 範圍與禁止

- 只允許對 `public.sync_player_game_save_delta(timestamptz,jsonb,jsonb)` 做最小相容修正：在 save-patch allowlist 加入 `rollHistory`。
- 保留原函式簽章、`SECURITY DEFINER`、固定 `search_path`、`auth.uid()` 身分驗證、2 MiB 限制、`FOR UPDATE`、expected_updated_at 樂觀併發檢查、JSONB delta merge、rolls 防回退邏輯及現有 EXECUTE grants。
- 不新增／刪除資料表或欄位，不改 RLS、trigger、玩家資產、正式存檔資料或任何玩家帳號。
- 正式 RPC 驗證只能使用交易內建立的合成測試帳號，測試結束必須 ROLLBACK；不得對真實玩家存檔做測試寫入。
- migration SQL 歸檔於 `docs/database-migrations/20261201_t0177_allow_roll_history_save_field.sql`。依專案 AGENTS 規範，不推送 `supabase/` 目錄檔案；正式變更透過已授權的 Supabase migration 工具套用。
- 檢查登出前同步、離線本機保留、快速連續寫入／舊版本衝突、重新登入後骰子／金錢／背包一致性；發現其他真實缺陷時先記錄並拆分，不得順手擴大正式資料庫修改範圍。
- 不部署 GitHub Pages；本任務資料庫 RPC 修正與前端 Pages 部署分開驗收。

## 驗收條件

- [ ] 前端 `savePayload()` 的每個頂層欄位均存在於正式 RPC allowlist；目前確認缺漏只有 `rollHistory`。
- [ ] 回歸測試會解析實際前端 payload 與版本控管的 SQL migration，未來新增 payload 欄位時能及早攔截 allowlist 漏列。
- [ ] 登出前同步成功才執行 signOut；同步失敗時保留登入狀態與本機存檔。
- [ ] 網路中斷／雲端讀取失敗時，不會用未載入或其他帳號的狀態覆蓋帳號專屬本機存檔；恢復連線後可重新同步。
- [ ] 快速連續寫入時，較舊 expected_updated_at 必須回傳 conflict，不得覆蓋較新存檔；成功 delta merge 不得丟失其他欄位。
- [ ] 重新登入後，骰子背包、rolls、coins 及 rollHistory 由同一份雲端 save_data 還原一致。
- [ ] 正式 RPC 使用合成帳號完成初始寫入、包含 rollHistory 的增量更新、stale-version conflict 測試；交易完整 ROLLBACK，確認沒有留下 auth.users、game_saves 或 player_profiles 測試資料。
- [ ] 套用後回讀正式函式定義及 migration history，確認僅新增 rollHistory allowlist；確認原有 authenticated／service_role EXECUTE 權限仍在。
- [ ] 觀察修正後的 RPC 錯誤紀錄，確認不再出現由 rollHistory 引起的 unsupported-fields 400。
- [ ] 不修改任何正式玩家資料；不合併程式碼或部署 Pages，除非棒子另行明確授權。

## 紀錄

- 2026-12-01 13:51 [叉子] 棒子明確同意獨立建立本任務，並授權在完成測試、確認 migration 內容後更新正式 Supabase RPC。開工檢查：main 基準為 `2e3547edebaf1ab01277c44cdbcf6042ad1cd845`；新分支 `task/T-0177-cloud-save-rpc-roll-history` 已建立。T-0174 仍在進行中，但本任務不修改 `services/cloud-save.js`，只新增獨立測試、SQL 歸檔文件及正式 RPC allowlist 修正，避免共用程式碼衝突。
- 2026-12-01 13:51 [叉子] 正式資料庫唯讀盤點：`sync_player_game_save_delta` 的 save-patch allowlist 未包含 `rollHistory`，而前端 `savePayload()` 明確送出該欄位；近 24 小時觀察到 243 次 HTTP 400，PostgreSQL 訊息為 `Save patch contains unsupported fields`。其他目前 payload 欄位均與 allowlist 相符。正式存檔共 55 筆，盤點未對任何玩家資料寫入。
- 2026-12-01 13:52 [叉子] 已在任務分支新增 SQL 內容歸檔 `docs/database-migrations/20261201_t0177_allow_roll_history_save_field.sql`，以正式資料庫現行函式定義為基礎，只增加 `rollHistory` 一個 allowlist 項目；另新增 `tests/cloud-save-rpc-payload-contract.test.mjs`，檢查前端 payload 與 SQL allowlist 一致，並保護函式安全及併發條件。尚未套用正式 migration。
 
## 完工回報

### 改了什麼

### 怎麼驗證的

### 沒做／做不到的

### 衍生任務／影響任務
