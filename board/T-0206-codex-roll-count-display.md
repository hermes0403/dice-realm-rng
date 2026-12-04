---
id: T-0206
title: 修正骰子圖鑑抽取次數顯示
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
branch: task/T-0206-codex-roll-count-display
done_by:
done_at:
---

## 任務

修正聖誕骰子與天氣骰子在骰子圖鑑中的取得次數顯示，移除天氣骰子的 exist 統計文字。

## 範圍與禁止

- 只修改 ui/codex.js、script.js、sw.js、相關圖鑑回歸測試及本任務 Board 紀錄。
- 聖誕骰子與天氣骰子均顯示「抽到 N 次」；未發現時維持未知狀態。
- 天氣骰子不再顯示 exist 數量。
- 移除僅供 exist 顯示使用的天氣骰子統計 RPC 呼叫，避免無用請求。
- 不修改骰子資料、機率、玩家存檔或 rollCounts 計算方式。

## 驗收條件

- [ ] 聖誕骰子顯示抽取次數，不顯示「已獲得」。
- [ ] 天氣骰子顯示抽取次數，不顯示 exist。
- [ ] 不再呼叫僅供 exist 顯示使用的統計 RPC。
- [ ] 新增回歸測試，相關測試及完整遊戲回歸通過。
- [ ] 更新圖鑑模組資源版本，合併 main 並確認 GitHub Pages 部署成功。

## 紀錄

- 2026-12-04 依棒子驗收回饋開單。上一項 T-0205 已由棒子確認驗收成功；本次獨立處理圖鑑文字與無用統計請求。
