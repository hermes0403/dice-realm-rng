---
id: T-0231
title: 修復融合機重試回傳舊存檔快照
status: review
from: 叉子
to: 叉子
owner: 叉子
contributors: []
reviewer: 棒子
priority: P1
created: 2026-12-08
updated: 2026-12-08
depends_on: []
branch: task/T-0231-pet-fusion-retry-latest-snapshot
done_by:
done_at:
---

## 任務

修復寵物融合交易成功後，因畫面同步失敗而重試時可能重新套用第一次交易的舊存檔快照，覆蓋較新進度的問題。

## 範圍與禁止

- 重試只重新載入最新雲端存檔，不重新執行合成、不重複消耗骰子或發放寵物。
- 伺服器同一 request_id 重複請求回傳最新 game_saves 快照與 updated_at。
- 不修改融合機率、寵物權重、骰子消耗規則或玩家資產。
- 不修改登入流程。

## 驗收條件

- [ ] 首次融合成功後同步失敗，重試不會重複執行交易。
- [ ] 重試使用最新 game_saves，而非舊交易結果快照。
- [ ] 舊回應不可覆蓋較新的存檔版本。
- [ ] Fusion regression、Auth flow、全站語法與完整回歸測試通過。

## 紀錄

- 2026-12-08 [叉子] 檢查正式 `private.perform_pet_fusion`，確認重複 request_id 分支直接回傳交易表內第一次保存的 `save_data`，沒有刷新目前 `game_saves` 快照。前端 `pendingPetFusionHydration` 重試也會重用記憶體中的舊 `data.save_data`。因此同一筆合成成功但 hydration 失敗後，若期間另有進度更新，舊快照可能覆蓋新進度。修正只處理重試快照，不更動抽取機率與交易資產。

## 完工回報

### 改了什麼

### 怎麼驗證的

### 沒做／做不到的

### 衍生任務

- 2026-12-08 [叉子] 正式 DB 的融合冪等重試修正已套用並回讀驗證；重試只取最新 game_saves 快照，不重做融合。前端 hydration retry 改為重新讀取最新雲端存檔。Full game regression、Auth flow、fusion 相關測試等 23 項檢查通過。Board lifecycle validation 為既有 T-0226 reviewer 與 task index 問題，未修改其他任務歷史。PR #589 等待 Owner review 與 main branch protection。
