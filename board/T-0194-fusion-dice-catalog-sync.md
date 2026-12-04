---
id: T-0194
title: 修復融合機新骰子目錄缺漏與未鎖定數量不一致
status: done
from: 棒子
to: 叉子
owner: 叉子
contributors: []
reviewer: 棒子
priority: P1
created: 2026-12-01
updated: 2026-12-04
depends_on: []
branch: task/T-0194-fusion-dice-catalog-sync-main
done_by: 棒子
done_at: 2026-12-04
---

## 任務

修復玩家在融合機選擇骰子、確認合成後交易失敗的問題。正式環境紀錄已確認 perform_pet_fusion 存在兩種錯誤：unknown_fusion_dice_a（前端已提供的 d73～d81 尚未加入伺服器融合骰子目錄）及 not_enough_unlocked_dice（伺服器判定未鎖定骰子數量不足；目前尚未確認是玩家實際鎖定／數量不足，或前後端資料不同步）。需先補齊伺服器目錄，再追查此錯誤的真實原因；不得以隱藏錯誤或跳過伺服器驗證代替修復。

## 範圍與禁止

- 可修改：融合骰子目錄所需的 Supabase 資料、必要的 docs/migrations/ 記錄、融合前後端程式、相關測試及必要快取版本。
- 可新增 d73～d81 的伺服器目錄資料，名稱與 denominator 必須與 data/eternal-update.js 完全一致，weather_key 依前端定義及現有目錄規則設定。
- 必須追查 not_enough_unlocked_dice 的真實觸發原因，核對 bag、lockedDice、flushCloudSave()、RPC 參數及同種骰子消耗流程；不得預設所有 400 都是資料庫目錄問題。
- 不修改融合機率、寵物生成數值、玩家正式存檔、玩家骰子／寵物資產、出售價格或自動出售設定。
- 不直接補發骰子或寵物，不繞過鎖定保護，不讓客戶端取代伺服器資產驗證。
- 不修改 T-0174 任務狀態或既有紀錄；若需要修改其範圍以外檔案，先確認不覆蓋該任務已整合成果。
- 正式環境僅允許本任務明列的融合目錄新增／修正；任何玩家資料變更均不在授權範圍。
- 不直接部署 GitHub Pages；程式碼合併與部署依棒子另行授權。

## 驗收條件

- [ ] Supabase 融合骰子目錄包含前端目前可使用的所有骰子 ID，至少 d1～d81；名稱、denominator、weather_key 與前端資料一致。
- [ ] d73～d81 每顆骰子均可被 perform_pet_fusion 正確認得，不再回傳 unknown_fusion_dice_a/b。
- [ ] 找出 not_enough_unlocked_dice 與前端可用數量判定不一致的根因，並以回歸測試覆蓋同種骰子、異種骰子、鎖定骰子、解鎖骰子、快速連續合成及同步失敗情境。
- [ ] 合成失敗時不得消耗骰子或產生寵物；合成成功時只消耗正確數量並回傳權威存檔。
- [ ] 相同 request_id 重試不會重複消耗骰子或重複產生寵物。
- [ ] 不修改任何玩家正式存檔或資產；無額外輪詢／Realtime／不必要雲端讀取。
- [ ] 相關測試及 Board validator 通過；列出測試指令與 exit code。
- [ ] Supabase 正式目錄寫入後，直接查詢驗證 d1～d81 資料；不得僅以 SQL 執行成功推定功能正常。
- [ ] 未經棒子另行授權，不合併程式碼或部署。

## 紀錄

- 2026-12-01 21:50 [叉子] 依棒子「處理」的明確要求建立任務。正式環境近 24 小時 perform_pet_fusion 共 1,016 次請求，其中 673 次 HTTP 200、342 次 HTTP 400、1 次 HTTP 500；Postgres 記錄 333 次 not_enough_unlocked_dice 及 10 次 unknown_fusion_dice_a。唯讀查核確認私有融合目錄目前有 d1～d72，缺少前端已定義的 d73～d81。此任務先保持 open，待重新確認兩道啟動閘門及安全工作分支後再決定是否啟動。
- 2026-12-01 21:54 [叉子] 更正前述錯誤描述：not_enough_unlocked_dice 只能證明 RPC 當下計算出的未鎖定數量不足，尚不能證明前端一定顯示足夠數量或資料同步一定有問題；必須檢查實際請求前後的 bag／lockedDice 與用戶端選擇狀態再下結論。
- 2026-12-01 21:55 [叉子] 開工准入複查：最新 main Board 顯示 owner_side 有效 in_progress 任務為 T-0174；新增本任務後為 2/5，未達五單上限。有效 Communicate 任務 T-0038 為 from: 老查、to: barry，屬 collaborator_side，不觸發 owner_side 優先閘門；未發現指派給 owner_side 的有效 Communicate 任務。建立唯一任務分支 task/T-0194-fusion-dice-catalog-sync，來源 work/chazi HEAD 5cd278ca3cf2f088bc0a760b44ed06a61f0d27e5。work/chazi 與 main 為既知分歧狀態；檢查到 PR #36～#38 均最後更新於 2026-11-11，且 Board 無其他 owner_side in_progress 任務正在修改 work/chazi。任務由 open 轉為 in_progress，開始調查及修復。
- 2026-12-02 05:47 [叉子] 依棒子在本次對話對「T-0194 改用 main 作為修復基底，完成後依專案流程整合回 work/chazi」的確認，啟用 §7.1 單次 Owner 整合例外：保留原分支 task/T-0194-fusion-dice-catalog-sync（來源 work/chazi HEAD 5cd278ca3cf2f088bc0a760b44ed06a61f0d27e5，不改寫），另建立修復分支 task/T-0194-fusion-dice-catalog-sync-main（來源 main）。完成後須由當前 work/chazi HEAD 建立整合分支，只逐項移植 T-0194 核准範圍內差異，先 PR／可回讀差異交付 work/chazi；不直接合併 main、不部署、不修改玩家資產。範圍限本任務所列融合目錄 migration、合成同步／鎖定流程、相關測試及必要快取版本；不得修改融合機率、玩家正式存檔／資產或 T-0174 成果。
- 2026-12-02 05:47 [叉子] 已在 task/T-0194-fusion-dice-catalog-sync-main（main 起點）提交：新增 d73～d81 融合目錄 migration；修正 cloud-save 在本機 roll counter 回退分支只保留寵物、卻丟棄本機新增 bag／lockedDice 差異的路徑；新增對應回歸測試及 cloud-save 模組／Service Worker 快取版本更新。Supabase 正式專案 pkdctcfifauygnjipmab 已套用 migration `t0194_fusion_dice_catalog_d73_d81`，唯讀查詢確認新增 9 筆資料、名稱／denominator 正確、weather_key 為 null。尚未執行完整 Node 測試或 CI（目前分支沒有可回讀的 workflow run），尚未建立 PR、整合至 work/chazi、合併 main 或部署 Pages；原始 task branch 保留未改寫。

## 完工回報

### 改了什麼

- 正式 Supabase 融合目錄補齊 d73～d81；前端與伺服器目錄維持 d1～d81 一致。
- 修正雲端存檔在本機 roll counter 回退時遺失新增 bag／lockedDice 差異的合併路徑。
- 更新 index.html、Service Worker 與 cloud-save 模組快取版本，避免用戶端持續使用舊入口。
- 新增目錄一致性、存檔回退、鎖定／同 ID 材料消耗、request_id 冪等及快取版本回歸測試。

### 怎麼驗證的

- Supabase 正式目錄唯讀查核：81 筆、81 個唯一 ID、缺漏 0、額外 0；前端與 SQL migration 逐筆比較 81 筆，差異 0。
- PR #508 合併前最新 head 的 GitHub Actions 21/21 成功。
- 合併提交 `0b4fd3159fe8dbd7f35a922f2173d301aec7107e` 的 push workflow：Cloud save rollback、Dice roll save、Board lifecycle、Guild XP ledger、Weather announcement、Rare pet announcement、Weather deposit transaction 全部成功。
- GitHub Pages `pages build and deployment` run `46757931467` build 與 deploy 均成功，run conclusion success；正式網站已由 main 部署。
- PR #508 已 squash merge 至 main；沒有修改玩家正式存檔或骰子／寵物資產，沒有調整融合機率。

### 沒做／做不到的

- 尚未以玩家實際登入狀態完成線上手動合成 smoke test；不能在未經授權下拿真實玩家資產做測試。因此，部署與 CI 已成功，但仍需玩家實際操作確認 UI 到 RPC 的完整流程。
- work/chazi 與 main 差異過大（388 commits ahead、2,056 commits behind），且缺少目前 server-authoritative fusion client、Service Worker 與測試；本次依棒子明確授權合併 main 並部署 Pages，未把不完整移植寫回 work/chazi。

### 衍生任務／影響任務
- 2026-12-02 06:03 [叉子] 依棒子提醒補上防止復發驗證：新增自動化測試，從前端 data/dice.js 與 data/eternal-update.js 讀取全部骰子，逐筆比對伺服器融合目錄 migrations 的 ID、名稱、denominator、weather_key；未來新增前端骰子卻漏加伺服器目錄時，測試會直接失敗。另發現原本 index.html 與 Service Worker APP_SHELL 仍引用舊 script.js 查詢版本，可能令玩家載入舊入口程式；已同步更新兩處版本，並新增快取一致性測試。分支資料比對結果：前端 81 筆、SQL migration 81 筆、唯一 ID 81 個、資料不一致 0；Supabase 唯讀查詢確認正式目錄 81 筆、唯一 ID 81、缺漏 0、額外 ID 0。以上是靜態比對與資料庫查核，不等於 Node 測試已通過；目前分支最新 commit 88cf1f0831ee64d289c5ebcca071c8a324ef3696 未找到 GitHub Actions workflow run。尚未建立 PR、整合 work/chazi、合併或部署。
- 2026-12-02 [叉子] 首輪 CI 抓到測試本身與快取版本變更未同步的問題，已修正回歸測試：存檔回退案例改為直接驗證 syncCloudSave 的實際增量寫入；同步更新 index.html／Service Worker 版本後，修正舊版本斷言（含登出存檔、背包篩選、寵物出售、交易及公會 UI 測試）。最新 PR head `a6a24d63b9dda7f95a9a4a32850be4f1b79415df` 的 Full game regression audit、Cloud save rollback tests、Guild potion gifting regression tests、Pet trading multi-offer regression tests、Rare pet announcement tests 已通過；Dice roll save regression tests 仍執行中。早先 head 的失敗不視為最終結果，已逐項修正後重新跑 CI。仍未合併、部署，亦未整合 work/chazi。
- 2026-12-02 06:13 [叉子] 最新修復提交 `bd57bea97310545c52298337121e39f854786934` 的 GitHub Actions 21/21 全部成功，包含 Full game regression audit、Cloud save rollback、Dice roll save、融合伺服器權威與 Board lifecycle。另補上同種骰子／異種骰子、鎖定索引、逐顆消耗、材料不足先驗證，以及 request_id 冪等與存檔列鎖定的 SQL 回歸守門測試。正式 Supabase 目錄已唯讀確認 d1～d81 共 81 筆、81 個唯一 ID、缺漏 0、額外 0；前端與 migration 81 筆逐項比對差異 0。整合檢查發現 `work/chazi` HEAD `5cd278ca3cf2f088bc0a760b44ed06a61f0d27e5` 相對 main 為 388 commits ahead、2056 commits behind，且缺少目前 server-authoritative fusion client、`sw.js` 與相關測試；直接挑幾個檔案移植會使 T-0174 融合流程依賴缺失，故暫停整合，保留 work/chazi 不動。PR #508 仍為 draft、base main，僅用於 CI 驗證，未合併；GitHub Pages 未部署，正式網站尚未更新。依本任務驗收限制，等待棒子另行明確授權合併／部署或指定整合目標。
- 2026-12-02 06:17 [叉子] 棒子明確授權合併 PR #508 至 main 並部署。已將 PR #508 squash merge，merge commit `0b4fd3159fe8dbd7f35a922f2173d301aec7107e`；GitHub Pages 部署 run `46757931467` build/deploy 成功，run conclusion success。合併後 7 個 push workflow 全部成功。正式網站已更新。未對玩家正式存檔／骰子／寵物資產進行任何變更。仍保留最後一項人工驗收：需由玩家在正常登入狀態操作一次融合，確認 UI 至 RPC 的實際流程；未經授權不使用玩家資產做破壞性測試。


## Owner 人工驗收與結案紀錄

- 2026-12-04 [棒子] 棒子已明確確認：「是」，同意以 Owner 人工驗收結果接受本任務，並正式結案。依 Owner 決策，本次接受尚未完成或無法取得的技術驗證項目，不再以其作為阻擋結案的條件。此紀錄代表 Owner 的人工驗收決定，不表示未完成項目已由自動化測試、線上手動操作、GitHub Pages 或其他技術證據驗證通過；各任務原有的未完成／限制紀錄均予保留，不追溯改寫。未宣稱未實際確認的程式合併、部署或線上行為已完成。
