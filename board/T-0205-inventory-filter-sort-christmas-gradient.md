---
id: T-0205
title: 精簡骰子背包篩選與排序並補齊聖誕機率漸層
status: review
from: 棒子
to: 叉子
owner: 叉子
contributors: []
reviewer: 棒子
priority: P2
created: 2026-12-04
updated: 2026-12-04
depends_on: []
branch: task/T-0205-inventory-filter-sort-christmas-gradient
done_by:
done_at:
---

## 任務

調整骰子背包篩選分類與排序選項，並將聖誕骰子的紅綠漸層從名稱延伸至機率文字。

## 範圍與禁止

- 只動：index.html、ui/inventory.js、style.css、script.js、sw.js、相關背包與聖誕漸層回歸測試及本任務 Board 紀錄。
- 篩選順序固定為「全部、一般、天氣、萬聖節、聖誕節」；故障骰子歸入天氣。
- 移除骰子背包排序中的「稀有度：低到高」、「稀有度：高到低」、「名稱順序」，保留其他排序。
- 聖誕骰子的名稱及 1/1,237 機率文字均使用相同紅綠漸層。
- 不修改抽取機率、骰子資料、玩家存檔、資料庫、寵物排序或自動出售規則。

## 驗收條件

- [ ] 篩選按鈕依指定順序循環，故障骰子可在天氣分類中找到，聖誕骰子只出現在聖誕節分類。
- [ ] 三個指定骰子排序選項已移除，倍率分母及首次發現排序仍可使用。
- [ ] 聖誕骰子名稱與機率文字都顯示紅綠漸層；非聖誕骰子顏色維持原樣。
- [ ] 新增／更新回歸測試，相關測試及完整遊戲回歸通過。
- [ ] 更新必要 PWA 資源版本，合併 main 並確認 GitHub Pages 部署工作流程成功。

## 紀錄

- 2026-12-04 17:18 [叉子] 依棒子本次需求開單並啟動。修改範圍限定背包篩選、骰子排序、聖誕名稱／機率文字樣式與測試；部署授權沿用棒子本次「修一修後部署」指示。既有 T-0203／T-0204 分支已存在，故本任務使用下一個未占用編號 T-0205。

### 完工回報

#### 改了什麼

- 背包種類循環更新為全部、一般、天氣、萬聖節、聖誕節；故障骰子併入天氣。
- 移除骰子排序的稀有度低到高、稀有度高到低及名稱順序，保留倍率分母與首次發現排序。
- 聖誕骰子名稱及機率文字共用紅綠漸層；其他骰子維持原色。
- 更新 inventory.js／style.css 的 PWA 資源版本，未變更 shell cache 名稱。

#### 怎麼驗證的

- PR #547 的 Full game regression audit：590 tests passed、0 failed，工作流程成功。
- PWA display regression tests：成功。
- Pet backpack and auto-sell regression tests：成功。
- Board lifecycle validation：成功。
- PR 觸發的 21 個 GitHub Actions 工作流程全數 success。
- GitHub Actions 同時執行 JavaScript syntax check 與 git diff --check，工作流程成功。

#### 沒做／做不到的

- 未修改骰子抽取機率、玩家資料、存檔結構、資料庫、寵物排序或自動出售規則。
- 尚待 PR 合併後確認 GitHub Pages 部署工作流程。

#### 衍生任務／影響任務

- 無。
