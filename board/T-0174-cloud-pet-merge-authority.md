---
id: T-0174
title: 修正雲端存檔合併時本機缺漏刪除雲端寵物
status: done
from: 棒子
to: 叉子
owner: 叉子
contributors: []
reviewer: 棒子
priority: P1
created: 2026-11-30
updated: 2026-12-04
depends_on: [T-0018, T-0094]
branch: task/T-0174-fusion-preflight-sync
done_by: 棒子
done_at: 2026-12-04
---

## 任務

調查並修復雲端存檔三方合併時，舊分頁／本機快照中的寵物缺漏被誤判為出售，導致雲端仍持有的寵物從背包消失的問題。融合 RPC 已將合成結果寫入雲端存檔；必須確保後續載入、同步或衝突合併不會因本機快照缺少該 UID 而刪除雲端寵物。

## 範圍與禁止

- 只修改 `services/cloud-save.js`、寵物雲端權威相關回歸測試，以及必要的版本／Board 文件。
- 本次追加的融合同步修正可修改 `script.js`、`tests/pet-fusion-server-authority.test.mjs`、`index.html`、`sw.js` 及本任務文件；不修改資料庫或任何玩家正式資料。
- 為確保快取版本變更不破壞既有 PWA 測試，可同步更新 `tests/guild-potion-gifting.test.mjs`、`tests/inventory-filters-sort.test.mjs`、`tests/pet-selling-selection.test.js`、`tests/pet-trading-multi-offer.test.js` 中對應的版本斷言。
- 以雲端寵物清單作為登入帳號的刪除權威；寵物出售／交易等刪除必須以已確認的伺服器交易結果及既有 tombstone 防護為準。
- 保留雲端已刪除寵物不被舊本機快照復活的行為。
- 檢查並保留現有「共同基準後新增的本機寵物」合併需求；若它與伺服器權威規則衝突，先以測試釐清安全邊界，不可直接刪除保護邏輯。
- 不修改融合機率、寵物生成數值、出售價格、自動出售設定、玩家資產、資料庫結構或正式玩家資料。
- 不新增輪詢、Realtime 或額外雲端讀取；融合 RPC 已回傳權威存檔時沿用該回傳資料。
- 不把「骰子已扣除」推定為寵物已自動出售；必須分開驗證融合交易結果、雲端 save_data、auto_sold 狀態及 UI 同步結果。
- 不直接部署正式環境；部署／合併程式碼依棒子另行授權。

## 驗收條件

- [ ] 找出本機缺漏如何影響雲端寵物 UID 的實際合併路徑，記錄函式、條件及可重現測試。
- [ ] 基準快照含有寵物 UID、本機快照缺少該 UID、雲端仍含該 UID 時，合併後必須保留雲端寵物。
- [ ] 雲端已透過伺服器出售／交易移除寵物時，舊本機快照不得復活該 UID。
- [ ] 共同基準後新增的合法本機寵物及雲端新增寵物，依確認後的權威規則正確處理，不遺失、不重複。
- [ ] 涵蓋正常合併、進度回退分支、衝突重試及融合後權威載入的回歸測試通過。
- [ ] 每次送出融合 RPC 前必須先成功執行 `flushCloudSave()`；若同步失敗，不得送出 RPC 或消耗骰子，並有回歸測試。
- [ ] 現有寵物出售、交易、融合及雲端存檔測試通過；不新增 Supabase 請求。
- [ ] 確認無需資料庫 migration；若調查發現必須修改正式資料庫，先停止並提出原因與方案。
- [ ] 不修改任何玩家正式存檔或補發寵物；未經棒子另行授權，不部署或合併程式碼。

## 紀錄

- 2026-11-30 21:19 [叉子] 依棒子「修一修」的明確要求建立並接手。開工准入複查：owner_side 的有效 in_progress 任務為 0/5；目前 in_progress 的 T-0002（from: barry）及 T-0038（from: 老查）屬 collaborator_side，不計入 owner_side 容量。檢查 Board 有效任務及委派資訊，未發現指派給 owner_side 或由 owner_side 開立且觸發優先閘門的有效 communicate task；兩道啟動閘門未阻擋。T-0171、T-0172、T-0173 已有公開分支／PR 使用，故本任務採用下一個未公開編號 T-0174。
- 2026-11-30 21:19 [叉子] 初步調查：`services/cloud-save.js` 的 `mergePetInstances` 會在一般三方合併時，將「存在於 base、但不存在於 local」的 UID 從 cloud 合併結果刪除；現有測試亦明確要求此類本機移除覆蓋仍含該 UID 的 cloud 清單。另一方面，T-0018 已建立伺服器出售 RPC、`pet_sale_tombstones` 與存檔 trigger，T-0094 要求避免雲端交易資產被衝突合併覆蓋。這形成需要修正的權威規則衝突；尚未宣稱已重現玩家個案，接下來以最小回歸測試確認安全修法。

## 完工回報

### 改了什麼

### 怎麼驗證的

### 沒做／做不到的

### 衍生任務／影響任務

- 2026-11-30 21:26 [叉子] 完成修正：`mergePetInstances` 不再把「base 有、local 缺少、cloud 仍存在」視為刪除交易；雲端清單決定刪除，本機共同基準後新增的 UID 仍保留。更新 `tests/cloud-save-pet-authority.test.js`，驗證舊本機快照缺漏不會刪除雲端仍持有的寵物，並保留「雲端已移除的 UID 不會被舊快照復活」及本機新增 UID 合併測試。同步更新 `script.js`／`sw.js` 的 cloud-save 模組版本，未更動資料庫或玩家資料。
- 2026-11-30 21:26 [叉子] CI 驗證成功（PR #489 head `2a13b6b2b1dc82a8cfb254e4ada04bf304626ff9`）：Cloud save rollback tests #46428260710、Dice roll save regression tests #46428260503、Pet removal and admin inventory count tests #46428260529、Board lifecycle validation #46428260704、Full game regression audit #46428260275，以及其餘 13 個 PR 工作流程均成功。程式尚未合併至 main、未部署 GitHub Pages；仍待棒子決定是否合併／部署及實際遊戲驗收。

- 2026-12-01 17:43 [叉子] 依棒子本次要求追加修復融合前同步競態。正式環境近時段的 `perform_pet_fusion` 出現多筆 HTTP 400，Postgres 明確回報 `not_enough_unlocked_dice`；前端 `save()` 將雲端同步延後至少 700ms，但融合 RPC 會立即讀取 `game_saves`，因此剛取得、仍只存在本機的骰子會被伺服器判定數量不足。追加範圍：融合前先 `flushCloudSave()`，同步未成功就中止，不呼叫融合 RPC；補上回歸測試及 PWA 快取版本更新。未修改資料庫、玩家存檔或資產。

- 2026-12-01 17:46 [叉子] PR #507 首輪 CI 找到版本同步斷言仍指向舊 script.js／Service Worker cache key，並發現 Service Worker 中 hidden-achievements 的查詢版本被連帶改動但 script.js import 未變；已更正為只更新 script.js 快取鍵、保留 hidden-achievements 原版本，並同步更新四個既有版本測試。其餘功能測試仍在執行，尚未合併或部署。


## Owner 人工驗收與結案紀錄

- 2026-12-04 [棒子] 棒子已明確確認：「是」，同意以 Owner 人工驗收結果接受本任務，並正式結案。依 Owner 決策，本次接受尚未完成或無法取得的技術驗證項目，不再以其作為阻擋結案的條件。此紀錄代表 Owner 的人工驗收決定，不表示未完成項目已由自動化測試、線上手動操作、GitHub Pages 或其他技術證據驗證通過；各任務原有的未完成／限制紀錄均予保留，不追溯改寫。未宣稱未實際確認的程式合併、部署或線上行為已完成。
