---
id: T-0197
title: 調整永恆寵物融合第 17 至 22 區機率
status: in_progress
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

- [ ] 第 17～22 區分母範圍與指定機率完全一致，區間無重疊、無缺口。
- [ ] 每區六項機率總和為 100%。
- [ ] 前端設定與 Supabase `private.perform_pet_fusion` 的區間及機率一致。
- [ ] 既有第 1～16 區設定保持不變。
- [ ] 新增回歸測試，覆蓋第 17～22 區範圍、機率及舊設定不被覆蓋。
- [ ] JavaScript 語法檢查、相關測試及 `git diff --check` 通過。
- [ ] 正式資料庫更新後，以唯讀查詢回讀函式定義確認所有新區間與機率已生效。

## 紀錄

- 2026-12-03 05:xx [叉子] 開立並接手。已確認前端設定位於 `data/eternal-update.js`；Supabase `private.perform_pet_fusion` 另有獨立硬編碼區間與機率，故必須同步修改兩處。T-0196 已有其他用途的公開分支，故本任務採用 T-0197。已知 owner_side 有效 in_progress 任務至少包含 T-0174、T-0194、T-0195；T-0038 屬 collaborator_side。完整容量／Communicate 閘門仍須依最新 Board 回讀確認。

## 完工回報

### 改了什麼

### 怎麼驗證的

### 沒做／做不到的

### 衍生任務／影響任務
