---
id: T-0201
title: 背包聖誕骰子名稱套用圖鑑紅綠漸層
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
branch: task/T-0201-christmas-inventory-name-gradient
done_by:
done_at:
---

## 任務

讓骰子背包中的聖誕骰子名稱，使用與聖誕骰子圖鑑相同的紅綠漸層視覺；只有聖誕骰子名稱改變，其他骰子及卡片資訊維持原樣。

## 範圍與禁止

- 只修改背包骰子名稱的渲染樣式及必要 CSS、回歸測試；如需調整快取版本，只更新與本次 CSS／JS 變更直接相關的版本標記。
- 聖誕骰子以既有資料的 season === 'christmas' 判斷，不硬編碼限定 ID。
- 名稱文字套用圖鑑既有紅綠漸層色值與方向；不得改動骰子機率、排序、名稱、圖示、機率文字或背包功能。
- 其他骰子名稱顏色、萬聖節骰子、天氣骰子、故障骰子及自動出售文字顏色全部維持原樣。
- 不修改玩家存檔、資產、Supabase 或其他遊戲系統。
- 棒子於 2026-12-03 本次對話明確要求「改後部署」；授權本任務完成驗證後合併 main 並部署 GitHub Pages。

## 驗收條件

- [ ] 背包中所有 season === 'christmas' 的骰子名稱顯示與圖鑑一致的紅綠漸層文字。
- [ ] 漸層只套用在名稱；機率、圖示、數量、鎖定星號及其他文字不受影響。
- [ ] 非聖誕骰子維持原有文字顏色，包含萬聖節、天氣及一般骰子。
- [ ] 新增／更新回歸測試，驗證聖誕名稱漸層及非聖誕名稱原樣。
- [ ] 適用測試、完整相關測試及 Board validator 通過，記錄實際命令與結果。
- [ ] 合併 main 後確認 GitHub Pages 部署成功，並回讀線上版本確認樣式已更新。

## 紀錄

- 2026-12-03 21:36 [叉子] 棒子明確要求修改後部署。開工准入：owner_side 有效 in_progress 任務 T-0174、T-0194、T-0195、T-0200，共 4/5；有效 Communicate 優先閘門未觸發。T-0038 為 collaborator_side 一般任務，不構成 owner_side 委派。來源 main SHA c253704816158c07b5b1c77414626ad9fa405b4b；work/chazi 與 main 已知分歧（388 ahead／2100 behind），本任務不使用、不改寫該分支。GitHub App 安裝對此 repository 有管理權限；建立唯一任務分支 task/T-0201-christmas-inventory-name-gradient。
- 2026-12-03 21:36 [叉子] 開始檢查背包名稱渲染、圖鑑聖誕樣式、CSS 快取及既有回歸測試。
