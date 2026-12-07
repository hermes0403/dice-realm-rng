---
id: T-0230
title: 修復寵物裝備 UID 型別不一致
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
branch: task/T-0230-pet-equip-uid-normalization
done_by:
done_at:
---

## 任務

修復寵物裝備按鈕使用 DOM 字串 UID、舊存檔 UID 型別不一致時，點擊後無法裝備／卸下的問題。

## 範圍與禁止

- 只修改寵物 UID 比對與裝備切換邏輯、對應測試及必要快取版本。
- 保留最多裝備三隻、只允許裝備玩家實際持有寵物的規則。
- 不修改玩家資產、正式存檔、資料庫、融合機率、骰子消耗或登入流程。
- 不合併、不部署，直到完整安全檢查通過。

## 驗收條件

- [ ] 字串／數字 UID 混用時仍可正確裝備與卸下。
- [ ] 不存在或非本人持有的寵物不可裝備。
- [ ] 最多裝備三隻，舊資料重複 UID 與失效 UID 不會佔用裝備欄位。
- [ ] 技能、加成計算及裝備顯示使用相同 UID 比對規則。
- [ ] 相關測試、全站 JavaScript 語法檢查、完整回歸及 diff check 通過。

## 紀錄

- 2026-12-08 05:57 [叉子] 棒子在本對話明確授權開始處理寵物裝備、骰子出售與融合機問題。檢查 main `558004c8bf2add81e80628cf5867ab1eef14c946` 後，確認裝備事件將 `dataset.petEquip` 當字串，但原程式以嚴格相等比對持有寵物 UID，且裝備狀態顯示／技能加成也有嚴格型別依賴。建立獨立任務分支；未修改 main、正式存檔或 Supabase。

## 完工回報

### 改了什麼

### 怎麼驗證的

### 沒做／做不到的

### 衍生任務／影響任務

- 2026-12-08 [叉子] 寵物裝備 UID 正規化已完成程式與測試；Full game regression、Auth flow、Dice roll save 等 23 項檢查通過。Board lifecycle validation 因既有 T-0226 reviewer 與 T-0225～T-0228 task index 問題失敗，未修改其他任務歷史。PR #587 等待 Owner review 與 main branch protection。
