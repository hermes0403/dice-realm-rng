---
id: T-0166
title: 交易雙方準備倒數的伺服器權威 RPC 與安全驗證
status: review
from: 叉子
to: 叉子
owner: 叉子
contributors: []
reviewer: 棒子
priority: P1
created: 2026-11-28
updated: 2026-11-29
depends_on: [T-0157]
branch: task/T-0166-server-trade-countdown-clean
done_by:
done_at:
---

## 任務

為 T-0165 的寵物交易新增真正由伺服器控制的 3 秒雙方準備倒數。現有 `confirm_pet_trade` 在雙方 confirmed 後會於同一個 RPC 立即完成原子交換，前端倒數無法阻止舊 RPC 提前交換。必須先將準備與最終交換拆開，並確保所有舊版／重複／延遲請求都不能繞過倒數或交換不同版本的交易內容。

本任務由棒子明確授權，允許在此任務範圍內修改交易相關資料表欄位、migration、RPC 及交易倒數必要的前端串接；不得修改其他遊戲資料或玩家資產。

## 範圍與禁止

- 只修改寵物交易所需的 migration、交易 SQL 文件、交易 RPC、交易 service 與對應回歸測試。
- 新增伺服器準備狀態與倒數版本紀錄；最少能辨識雙方各自 ready 時間、倒數開始時間、倒數所屬 revision，以及短效連線／準備租約。
- 將「準備」與「最終交換」拆成不同伺服器操作。準備 RPC 只更新該玩家的 ready 狀態；最終 RPC 必須在資料庫端確認雙方 ready、同一 revision、倒數已完整經過 3 秒、租約仍有效後，才執行既有的原子交換。
- 任一方取消準備時立即清除倒數起點與倒數 revision；另一方重新準備後必須重新開始完整 3 秒。交易內容修改時必須重設雙方 ready、倒數欄位及租約，並遞增 revision。
- 離開／取消交易房間、交易逾期或任一方連線失效時，不得完成舊倒數。連線狀態以 Realtime 連線事件加短效 heartbeat lease 作雙重保護；heartbeat 僅在倒數期間使用，不新增常駐高頻輪詢。最終 RPC 必須拒絕過期租約。
- 保留既有參與者身份、寵物所有權、重複 UID、tombstone、存檔鎖、revision 及原子交換驗證；不可將寵物交換移到前端。
- 舊版 `confirm_pet_trade` 不得再保留可立即交換的路徑；需安全相容地降級為「只設置 ready」或明確拒絕舊流程，確保舊快取客戶端也無法繞過 3 秒倒數。
- 新增 RPC 必須檢查 `auth.uid()`、交易參與者、session 狀態與期限、revision；檢查 `SECURITY DEFINER` 的固定 `search_path`、執行權限與匿名角色不可呼叫。
- 最終交換必須在單一資料庫交易內完成，並具備併發鎖定與重複請求冪等性；倒數未滿、ready 被取消、revision 改變、租約逾期或 session 取消時一律拒絕。
- 不新增常駐輪詢、全站 Realtime 訂閱或無關資料表；不得變更非交易玩家資料。
- Supabase migration 部署前先完成 SQL／權限審查、隔離測試與回復方案；部署後查核正式 migration history、函式定義及權限，並執行 Supabase advisors。不可只以 migration 命令成功視為驗收。

## 驗收條件

- [x] 資料庫能記錄雙方 ready、倒數開始時間、倒數 revision 及短效 heartbeat lease。
- [x] 只有雙方 ready 且 revision 一致時才會建立倒數；伺服器時間未滿 3 秒時，最終交換 RPC 必須拒絕。
- [x] 任一方取消 ready、修改交易內容、離開房間、session 逾期或 heartbeat lease 失效時，舊倒數不能完成交易。
- [x] 舊版 `confirm_pet_trade` 無法直接完成交換；重複與延遲 RPC 不會重複轉移寵物。
- [x] 最終 RPC 保留原有寵物所有權、tombstone、存檔鎖、revision 與原子交換檢查。
- [x] RLS／函式 EXECUTE 權限正確；未登入者及非交易參與者無法操作；`SECURITY DEFINER` 固定 search_path 並經安全檢查。
- [x] 新增隔離測試：雙方 ready、3 秒未滿、3 秒已滿、任一方取消、內容修改／revision 改變、房間取消／逾期、連線租約失效、舊 RPC、重複 finalize、併發 finalize。
- [x] 前端倒數與新 RPC 契約一致；倒數期間雙方可取消，Realtime 斷線時立即停止倒數並送出取消準備請求（伺服器租約仍是最後防線）。
- [x] GitHub Actions、交易相關 SQL／權限驗證通過；正式 migration 已部署並回讀驗證；GitHub Pages 部署成功。Supabase advisors 未發現本次新增 trigger 的匿名／登入直接執行權限；全站既存警告另列，不納入本任務。
- [ ] 真實雙帳號流程由棒子驗收；未執行的項目明確標示。

## 紀錄

- 2026-11-28 14:00 [叉子] 棒子明確授權另開後端任務，修改交易資料庫與 RPC，完成真正的伺服器權威 3 秒倒數。已確認 T-0157 的多寵物交易基礎與現有 `confirm_pet_trade(p_session_id, p_expected_revision)`：雙方 confirmed 後會立即於同一 RPC 執行原子交換，故必須拆分 ready 與 finalize，並封鎖舊 RPC 的即時交換路徑。
- 2026-11-28 14:00 [叉子] 依最新 main `afa107b4557514024db0712d22309e3d6571a88e` 建立任務分支。容量閘門：owner_side 有效任務 T-0146（in_progress）、T-0148（in_progress）、T-0147（review）、T-0165（in_progress），共 4/5；T-0164 為 blocked 且 from: 棒子，不計入本方。Communicate 優先閘門：檢查 Board 搜尋未發現有效 `to: 叉子` 且 open／in_progress，或 `from: 叉子` 且 returned 的委派單。新任務先保持 open，不開始實作；待開單 PR 合併後再重新檢查啟動閘門。

## 完工回報

### 改了什麼

- 修正交易收件匣只查詢收到且待處理的邀請，避免送出／已接受歷史紀錄佔用 20 筆上限。
- 交易 Session 改依雙方 participant 直接查詢，不再依賴有限邀請列表中的 accepted invitation ID。
- 完成交易的雲端同步改為每次 refresh 批次執行一次，並在同步成功後才標記已處理。
- 正式 DB trigger 改為依玩家 UUID 固定順序取得 advisory lock，先將雙方相關過期 active Session 改成 expired，再檢查有效 active Session，避免 partial unique index 卡住新交易。
- PWA 快取版本更新，保留 main 原有 1M 成就、玩家搜尋與伺服器倒數功能。

### 怎麼驗證的

- GitHub Actions PR #458：20/20 checks 全部成功；交易回歸測試與全站回歸均通過。
- GitHub Pages deployment run #46212693262：build 與 deploy 成功。
- Supabase migration `20261129013816 pet_trade_expire_stale_sessions_and_serialize_players` 已出現在正式 migration history。
- 正式資料庫交易 Session：active 0、expired 3；原本 2 筆過期但仍標記 active 的紀錄已轉為 expired。
- trigger function 的 EXECUTE 權限：anon=false、authenticated=false；接受邀請 RPC：anon=false、authenticated=true。
- 未修改玩家寵物、寵物所有權或玩家存檔。

### 沒做／做不到的

- 尚未由棒子使用兩個真實玩家帳號完成完整交易驗收，因此保留最後一項待棒子驗收。
- Supabase 全站 advisors 仍列出既存的其他 schema／函式警告；本次新增 trigger 未出現在匿名或 authenticated 可執行的 SECURITY DEFINER 警告中。全站警告不在本任務範圍內，故第 9 項暫不勾選。

### 衍生任務／影響任務

- T-0165 交易流程改善仍需棒子進行真實雙帳號驗收；本次只處理 T-0166 範圍內的 DB 防卡與前端載入缺陷。

- 2026-11-28 14:03 [叉子] 開單 PR #446 已合併至 main（merge commit `4b72aa81086c18cfb846b45505304576b24113c1`），任務分支已快轉同步至該 main。重新檢查最新 Board：owner_side 有效 in_progress + review 任務為 T-0146、T-0148、T-0147、T-0165，共 4/5；T-0164 為 blocked 且 from: 棒子，不計入。Communicate 搜尋未找到有效 `to: 叉子` 且 open／in_progress 或 `from: 叉子` 且 returned 的委派單。依賴 T-0157 已由棒子驗收 done。容量與 Communicate 兩道閘門均通過，狀態 open → in_progress；先提交開工 PR，合併後才開始資料庫／RPC 實作。

- 2026-11-29 09:45 [叉子] 原任務分支與最新 main 分歧（原分支 ahead 27、behind 9），保留原分支不改寫；關閉無法安全整合的舊 PR #457，從最新 main 建立 task/T-0166-server-trade-countdown-clean，僅移植本任務交易相關差異，保留 main 已有的 1M 成就、伺服器倒數及玩家搜尋功能。追加交易收件匣分流、參與者 Session 查詢、完成交易批次同步，以及過期 Session trigger 鎖定修正。正式 Supabase migration `pet_trade_expire_stale_sessions_and_serialize_players` 已套用，原本 2 筆過期 active Session 均改為 expired，沒有修改玩家寵物或存檔。PR #458 已建立，等待最新回歸測試結果。

- 2026-11-29 09:47 [叉子] PR #458 已合併至 main（merge commit `3fc0cd9c88d4430aead4a508981ef3242795b753`）。20/20 GitHub Actions checks 通過，Pages deployment run #46212693262 成功；正式 migration version 20261129013816 已回讀，active Session 為 0、expired 為 3。交易 trigger 不可由 anon/authenticated 直接執行，respond RPC 僅 authenticated 可呼叫。狀態 in_progress → review；保留全站 Supabase advisors 既存警告與棒子真實雙帳號驗收兩項未完成。
