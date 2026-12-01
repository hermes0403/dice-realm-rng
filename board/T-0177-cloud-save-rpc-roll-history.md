---
id: T-0177
title: 修正雲端存檔 RPC 拒絕 rollHistory 並獨立驗證資料安全
status: review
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

- [x] 前端 `savePayload()` 的每個頂層欄位均存在於正式 RPC allowlist；目前確認缺漏只有 `rollHistory`。
- [x] 回歸測試會解析實際前端 payload 與版本控管的 SQL migration，未來新增 payload 欄位時能及早攔截 allowlist 漏列。
- [x] 登出前同步成功才執行 signOut；同步失敗時保留登入狀態與本機存檔。
- [x] 雲端讀取尚未完成時不會以其他帳號狀態覆蓋存檔；雲端寫入遇到網路錯誤時，最新帳號專屬本機存檔仍保留。
- [x] 快速連續寫入時，較舊 expected_updated_at 必須回傳 conflict，不得覆蓋較新存檔；成功 delta merge 不得丟失其他欄位。
- [x] 重新登入後，骰子背包、rolls、coins 及 rollHistory 由同一份雲端 save_data 還原一致。
- [x] 正式 RPC 使用合成帳號完成初始寫入、包含 rollHistory 的增量更新、stale-version conflict 測試；交易完整 ROLLBACK，確認沒有留下 auth.users、game_saves 或 player_profiles 測試資料。
- [x] 套用後回讀正式函式定義及 migration history，確認僅新增 rollHistory allowlist；確認原有 authenticated／service_role EXECUTE 權限仍在。
- [x] 觀察修正後的 RPC 錯誤紀錄，確認套用後的初期觀察區間沒有再出現 unsupported-fields 400；觀察範圍與請求數見紀錄。
- [x] 不修改任何正式玩家資料；不合併程式碼或部署 Pages，除非棒子另行明確授權。

## 紀錄

- 2026-12-01 13:51 [叉子] 棒子明確同意獨立建立本任務，並授權在完成測試、確認 migration 內容後更新正式 Supabase RPC。開工檢查：main 基準為 `2e3547edebaf1ab01277c44cdbcf6042ad1cd845`；新分支 `task/T-0177-cloud-save-rpc-roll-history` 已建立。T-0174 仍在進行中，但本任務不修改 `services/cloud-save.js`，只新增獨立測試、SQL 歸檔文件及正式 RPC allowlist 修正，避免共用程式碼衝突。
- 2026-12-01 13:51 [叉子] 正式資料庫唯讀盤點：`sync_player_game_save_delta` 的 save-patch allowlist 未包含 `rollHistory`，而前端 `savePayload()` 明確送出該欄位；近 24 小時觀察到 243 次 HTTP 400，PostgreSQL 訊息為 `Save patch contains unsupported fields`。其他目前 payload 欄位均與 allowlist 相符。正式存檔共 55 筆，盤點未對任何玩家資料寫入。
- 2026-12-01 13:52 [叉子] 已在任務分支新增 SQL 內容歸檔 `docs/database-migrations/20261201_t0177_allow_roll_history_save_field.sql`，以正式資料庫現行函式定義為基礎，只增加 `rollHistory` 一個 allowlist 項目；另新增 `tests/cloud-save-rpc-payload-contract.test.mjs`，檢查前端 payload 與 SQL allowlist 一致，並保護函式安全及併發條件。尚未套用正式 migration。

- 2026-12-01 14:07 [叉子] 最新 PR head `6dd50796d6a4ff94600b0e46511569cefa217ccf` 再次通過全部四項 CI：Full game regression audit 550/550、Cloud save rollback tests 86 + 216 項、Board lifecycle validation、Coin boost regression tests 均 success。PR #506 說明已同步更新為正式 migration 已套用；PR 仍 open，等待棒子驗收。\n\n- 2026-12-01 14:08 [叉子] 最終 Board 紀錄提交 `ba8720c8a88cfaa7ee963690d84d053903ebb5be` 的四項 CI 亦全數 success；Full game regression audit 550/550、Cloud save rollback tests 86 + 216 項，Board lifecycle validation 與 Coin boost regression tests 均通過。\n\n- 2026-12-01 14:10 [叉子] 已套用正式 Supabase migration `t0177_allow_roll_history_save_field`。唯讀回讀確認正式函式允許 `rollHistory`，仍保留原函式簽章、SECURITY DEFINER、固定 search_path、auth.uid 驗證及 authenticated／service_role EXECUTE 權限。migration history 出現兩筆同名記錄（版本 `20261201060247`、`20261201060348`），兩筆內容皆為同一個 CREATE OR REPLACE 函式，差異僅為尾端分號；此為冪等重套記錄，未手動刪改 migration history。
- 2026-12-01 14:10 [叉子] 合成帳號交易測試通過：建立合成 auth user、初始寫入 bag／rolls／coins／rollHistory、使用正確版本增量更新 coins 與 rollHistory，再以舊 expected_updated_at 寫入，RPC 正確回傳 conflict；最後整筆 ROLLBACK。回查 auth.users、game_saves、player_profiles 的合成帳號殘留數均為 0。第一次測試因測試 username 超過既有 20 字限制而觸發 CHECK constraint，交易已回滾；縮短測試名稱後完整測試成功。
- 2026-12-01 14:10 [叉子] 正式環境初期觀察：migration 後 2026-12-01 06:03:48–06:10:24 UTC 的 RPC Edge logs 共 9 次請求，全部 HTTP 200；該區間未見 400。game_saves 共 55 筆，其中 3 筆已含 rollHistory，55 筆均具 coins／bag／rolls。後續 06:06:32–06:10:24 UTC 的 PostgreSQL ERROR logs 為 0；此仍屬短時間初期觀察，不代表長期錯誤率為零。
- 2026-12-01 14:10 [叉子] 新增離線 bootstrap 恢復測試及 in-flight 新快照測試。前者確認雲端讀取失敗不會覆寫 UID 專屬本機快照、未完成 bootstrap 前不發出雲端寫入，恢復連線後可合併本機與雲端骰子進度並保留雲端 coins；後者確認第一筆 RPC 執行期間產生的新 coins 變更會以第二筆 delta 寫入，不會被舊快照標記為已同步。
- 2026-12-01 14:10 [叉子] 最新提交 `c44b827c574147af676f86971015e6de416f60c8` 的 GitHub Actions 全部成功：Full game regression audit 550/550、Cloud save rollback tests 216/216、Board lifecycle validation、Coin boost regression tests 均 success。PR #506 保持 open，尚未合併程式碼，未部署 GitHub Pages。

- 2026-12-01 14:12 [叉子] 延長正式環境觀察至 06:10:24 UTC：新增 4 次 RPC HTTP 200，合計 9 次皆成功，沒有新的 unsupported-fields 400；後續 PostgreSQL ERROR logs 為 0。原先一次 23514 是第一次合成測試的 username 長度驗證失敗，該測試交易已回滾，非玩家請求。

## 完工回報

### 改了什麼

- 正式 RPC save-patch allowlist 新增 `rollHistory`，其餘函式行為與權限保持不變。
- 新增 `tests/cloud-save-rpc-payload-contract.test.mjs`，覆蓋前端 payload 契約、RPC 安全／併發保護、離線同步失敗保留本機資料及重新登入還原。
- SQL 歸檔於 `docs/database-migrations/20261201_t0177_allow_roll_history_save_field.sql`。

### 怎麼驗證的

- GitHub Actions：Full game regression audit 550/550；Cloud save rollback tests 86 + 216；Board lifecycle validation、Coin boost regression tests 均成功。
- 正式 Supabase：migration 套用成功，函式回讀確認 allowlist，EXECUTE grants 保持 authenticated／postgres／service_role。
- 以合成帳號在單一交易中驗證初始寫入、rollHistory 增量更新、舊版本衝突拒絕及最新資料保留，最後 ROLLBACK；確認沒有殘留測試帳號或存檔。
- 登出同步、RPC 離線失敗後保留帳號本機快照、重新登入還原骰子／金錢／背包／rollHistory 的回歸測試通過。

### 沒做／做不到的

- PR #506 尚未合併；未部署 GitHub Pages。
- migration 後的錯誤紀錄觀察時間僅約 1 分 46 秒，不能據此宣稱長期錯誤率已歸零。
- 未對任何真實玩家存檔進行寫入或修補。

### 衍生任務／影響任務

- T-0174 持續獨立進行；本任務未修改 `services/cloud-save.js`。

- 2026-12-01 14:05 [叉子] 回溯 T-0190 原始 GitHub Actions 失敗：Cloud save regression 82/85（3 項）、Dice roll save 119/124（5 項）、Guild XP ledger 5/6（1 項）；失敗均為過時的圖片素材、活動卡片／版面及 HTML／CSS／Service Worker 快取版本測試，並非雲端存檔交易測試。T-0192 已更新這批過時測試；本任務最新 CI 的 Full game regression audit 550/550 通過。獨立發現的 rollHistory RPC 白名單錯誤則是另一項真實資料同步缺陷，已透過本任務修正。\n- 2026-12-01 14:04 [叉子] PR #506 的最新提交 `8f191aa11c9367eb729b11fcab96f10518795018` 通過 Cloud save rollback tests（86 + 216 項）、Full game regression audit（550/550）、Board lifecycle validation 及 Coin boost regression tests。新增的 payload allowlist、安全設定、併發保護、重新登入還原及 RPC 失敗保留本機資料測試均通過。
- 2026-12-01 14:03 [叉子] 正式 Supabase migration `20261201060247_t0177_allow_roll_history_save_field` 已套用成功。套用前逐字比對 SQL：與正式函式定義相比只增加 `rollHistory` 一個 allowlist 欄位，未改函式簽章、欄位結構、RLS、trigger 或玩家資料。
- 2026-12-01 14:04 [叉子] 正式 RPC 交易測試通過：使用交易內合成帳號驗證初始存檔、帶有 `rollHistory` 的第二次增量寫入，以及使用舊 `expected_updated_at` 的請求會回傳 conflict；衝突後骰子、coins、rolls 與兩筆 rollHistory 仍保持最新值。整段測試以 ROLLBACK 結束，回查 auth.users、game_saves、player_profiles 均無殘留測試資料。
- 2026-12-01 14:04 [叉子] migration 後回讀正式函式，確認 `rollHistory` 已在 allowlist；原有 authenticated、postgres、service_role 的 EXECUTE 權限仍存在。migration 套用後 06:02:47–06:04:33 UTC 的可查詢紀錄中，未觀察到該 RPC 的 HTTP 400；觀察時間短，仍需後續持續監控。
- 2026-12-01 14:04 [叉子] 已完成執行範圍並送棒子驗收。PR #506 仍為 open，尚未合併 main；未部署 GitHub Pages。正式 Supabase RPC 已依授權更新，等待棒子驗收及決定是否合併 PR。
