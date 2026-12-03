---
id: T-0197
title: 調整永恆寵物融合第 17 至 22 區機率
status: review
from: 棒子
to: 叉子
owner: 叉子
contributors: []
reviewer: 棒子
priority: P2
created: 2026-12-03
updated: 2026-12-03
depends_on: []
branch: task/T-0197-eternal-pet-fusion-tiers
done_by:
done_at:
---

## 任務

將永恆寵物融合第 17 至 22 區的分母範圍與品質機率調整為棒子指定數值，並確保前端顯示與 Supabase 伺服器實際抽取完全一致。

## 範圍與禁止

- 允許修改：`data/eternal-update.js`、必要的 `docs/migrations/` 記錄、相關回歸測試。
- 第 17～22 區六個品質欄位順序固定為 common、rare、legendary、mythic、secret、eternal。
- 第 22 區以 1/200,000,000 以上為範圍，避免 200M 以上骰子沒有對應區間。
- 必須同步更新 `private.perform_pet_fusion` 的 tier 區間與 rates；不可只修改前端預覽。
- 不修改第 1～16 區、寵物池、融合運氣加成、玩家存檔、資產或其他合成規則。
- 不清除或重寫任何玩家資料。

## 驗收條件

- [x] 第 17～22 區分母範圍與指定機率完全一致，區間無重疊、無缺口。
- [x] 每區六項機率總和為 100%。
- [x] 前端設定與 Supabase `private.perform_pet_fusion` 的區間及機率一致。
- [x] 既有第 1～16 區設定保持不變。
- [x] 新增回歸測試，覆蓋第 17～22 區範圍、機率及舊設定不被覆蓋。
- [x] JavaScript 語法檢查、相關測試及 `git diff --check` 通過。
- [x] 正式資料庫更新後，以唯讀查詢回讀函式定義確認所有新區間與機率已生效。

## 紀錄

- 2026-12-03 [叉子] 開立並接手。已確認前端設定位於 data/eternal-update.js；Supabase private.perform_pet_fusion 另有獨立硬編碼區間與機率，故同步修改兩處。
- 2026-12-03 [叉子] 已更新第 17～22 區前端設定，並以 migration 更新正式 Supabase 函式。正式資料庫唯讀回讀確認第 17～22 區新區間與六組機率均已生效。
- 2026-12-03 [叉子] 新增區間連續性、機率總和及伺服器 migration 回歸測試；同步更新既有永恆融合測試的舊區間預期值。
- 2026-12-03 [叉子] PR #530 全部 5 個 workflow 通過：Full game regression audit、Pet fusion luck tests、Coin boost regression tests、Cloud save rollback tests、Board lifecycle validation。


## 完工回報

### 改了什麼
- 第 17 區：Secret 35%、Eternal 65%。
- 第 18 區：120,000,000–140,000,000，Secret 20%、Eternal 80%。
- 第 19 區：140,000,001–159,999,999，Secret 10%、Eternal 90%。
- 第 20 區：160,000,000–179,999,999，Secret 3%、Eternal 97%。
- 第 21 區：180,000,000–199,999,999，Secret 0.5%、Eternal 99.5%。
- 第 22 區：200,000,000 以上，Secret 0%、Eternal 100%。

### 怎麼驗證的
- 正式資料庫 migration 成功。
- 正式資料庫函式定義回讀確認 17～22 區的範圍與機率。
- PR #530 所有 5 個 CI workflow 通過。

### 沒做／做不到的
- 尚未完成合併後的 GitHub Pages 部署確認及遊戲內實際融合測試。

### 衍生任務／影響任務
- 僅影響永恆寵物融合第 17～22 區；不修改第 1～16 區、寵物池、存檔或玩家背包。