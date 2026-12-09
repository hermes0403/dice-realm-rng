---
id: T-0243
title: 修復融合機、金幣回退、節日蛋商店與骰子出售
status: review
from: 棒子
to: 叉子
owner: 叉子
contributors: []
reviewer: 棒子
priority: P1
created: 2026-12-09
updated: 2026-12-09
depends_on: []
branch: fix/T-0243-gameplay-transaction-reliability
done_by:
done_at:
---

## Owner 授權

2026-12-09 棒子明確確認本人為 Owner，並授權叉子接手本任務全部四項範圍。棒子已確認本專案是一般遊戲功能，不涉及現實金錢往來、虛擬貨幣交易或賭博服務。此授權解除 T-0225 對 T-0228 的前端串接等待限制，以及 T-0233 的既有 Owner-side 範圍隔離；不得因此改寫其他任務歷史或玩家資料。

## 任務

以最新 main 為基準，修復融合機、遊戲內金幣回退、節日商店購買／孵化節日蛋，以及骰子出售後回退或無法同步的問題。

## 範圍與禁止

- 融合機：檢查 request ID 格式、交易冪等性、存檔快照回傳與失敗重試；不改融合機率、寵物權重、骰子消耗規則。
- 金幣：修復擲骰交易鎖等待造成的舊 updated_at、重複 request 回傳舊快照等問題；維持現有金幣計算、商品價格及獎勵數值。
- 節日蛋：購買與孵化改由伺服器交易扣除禮物幣、消耗蛋並新增寵物；區分管理員發放與商店購買的蛋，保持現有機率、重量及變異規則。
- 骰子出售：維持伺服器權威出售，修復鎖等待造成的舊 updated_at 與快照採用失敗；維持既有出售價格、倍率及鎖定規則。
- 新增可重現的回歸測試，完成語法、相關 workflow、完整回歸及 diff check。
- 不直接修改、補發、扣除或清除玩家正式資產／存檔。
- 正式 Supabase migration、GitHub Pages 部署及 PR 合併仍須 Owner 另行明確授權；本任務先完成分支修改、CI 驗證及交付 PR。

## 驗收條件

- [x] 融合請求在不支援 crypto.randomUUID 的環境仍使用有效 UUID；既有伺服器冪等與存檔重試測試通過。
- [x] roll_dice 先鎖定最新存檔，再產生交易時間；重複 request 回傳最新存檔快照與版本。
- [x] sell_owned_dice 先鎖定最新存檔，再產生交易時間；出售後回傳版本使用本次交易時間。
- [x] 節日蛋購買與孵化由 RPC 處理，管理員發放蛋與商店購買蛋分開扣除。
- [x] 節日蛋沿用既有價格、寵物池、機率、重量與變異規則。
- [x] 不修改任何玩家正式資料；migration 只提交分支，未套用正式資料庫。
- [x] 相關測試、完整回歸、JavaScript 語法檢查、diff check 與 Board lifecycle 驗證通過。
- [x] 完成程式修改、PR 與 CI 交付；正式 migration／Pages 部署仍待 Owner 另行授權。

## 紀錄

- 2026-12-09 [叉子] 依棒子明確授權開立並接手。最新 main 基準：fa61b189e254c900e33c8c52a95f1be2fcb8c902。
- 2026-12-09 [叉子] 初步根因：roll_dice 與 sell_owned_dice 在等待 game_saves row lock 前初始化 v_now；鎖等待後使用舊時間寫入 updated_at，可能導致前端 monotonic snapshot guard 拒絕新交易結果。roll_dice 的重複 request 分支亦直接回傳 request table 中舊 save_data，未覆蓋為目前 game_saves 快照。
- 2026-12-09 [叉子] 節日蛋購買／孵化目前仍是本機直接變更 S.giftCoins、S.purchasedEventEggs、S.pets；PR #600 的伺服器方案尚未合併，且其 migration 測試有 v_granted > 0 斷言失敗，需移植並修正。

- 2026-12-09 [叉子] 完成四項修正與回歸測試；GitHub Actions commit `5a52e2ab3103a46b001bd8fe400f32d2fd93b05a` 的 25 項 checks 全數成功，包含 pre-merge safety gate、dice-roll-save、dice-sale、cloud-save-regression、pet-fusion-luck、pet-backpack-and-auto-sell、board-lifecycle。
- 2026-12-09 [叉子] 以唯讀 SQL 比對正式資料庫函式，確認 roll_dice／sell_owned_dice 的 migration 動態替換錨點存在；未執行 migration，未改動正式玩家資料。
- 2026-12-09 [叉子] PR #606 已建立並完成 CI，等待棒子審查；未合併 main、未部署 GitHub Pages、未套用 Supabase migration。
