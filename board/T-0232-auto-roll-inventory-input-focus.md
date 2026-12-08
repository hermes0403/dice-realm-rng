---
id: T-0232
title: 修復自動擲骰期間背包編輯欄位失去焦點
status: in_progress
from: 叉子
to: 叉子
owner: 叉子
contributors: []
reviewer: 棒子
priority: P1
created: 2026-12-08
updated: 2026-12-08
depends_on: []
branch: task/T-0232-preserve-inventory-input-during-auto-roll
done_by:
done_at:
---

## 任務

玩家在背包頁操作可輸入欄位時，若同時啟動自動擲骰，每次抽骰完成後的背包重繪可能重建整個 inventoryGrid，導致正在輸入的內容、游標位置或焦點被清除。修復抽骰更新與背包編輯互相干擾的問題。

## 範圍與禁止

- 只修改自動擲骰完成後的背包更新策略、背包編輯焦點／輸入狀態保護及必要測試。
- 編輯期間保留使用者輸入、焦點與游標；抽骰造成的背包數量更新須在安全時機補上。
- 不修改骰子機率、擲骰伺服器 RPC、骰子消耗、出售交易、玩家資產或正式資料庫。
- 不新增或更改背包功能與版面設計。

## 驗收條件

- [ ] 自動擲骰持續執行時，背包頁正在編輯的文字／數字欄位不會失去焦點或遺失輸入。
- [ ] 編輯欄位失焦後，背包顯示會補上期間累積的最新骰子數量。
- [ ] 背包出售選取、鎖定狀態與篩選／排序行為不回歸。
- [ ] 自動擲骰停止及手動擲骰路徑正常。
- [ ] 新增可重現此情境的回歸測試；相關測試、JavaScript 語法檢查及 git diff check 通過。

## 紀錄

- 2026-12-08 22:04 [叉子] 依棒子本次要求調查抽骰期間問題。既有回報曾指出自動抽骰時無法持續在背包欄位輸入；檢查 main 發現每次擲骰完成的 renderAfterRoll() 在背包頁仍呼叫 renderInventory()，而 renderInventory() 以 grid.innerHTML 重建整個背包 DOM，具備清除欄位焦點與未提交輸入的條件。owner_side 開工容量依 Board §15.3 為 2/5（T-0215、T-0221）；T-0222 為指派老查的 open 委派單，不觸發 owner_side Communicate 優先閘門。開始修復，只限 UI 焦點與輸入保護。
