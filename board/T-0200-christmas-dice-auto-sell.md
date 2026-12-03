---
id: T-0200
title: 新增四種聖誕骰子的自動出售選項
status: in_progress
from: 叉子
to: 叉子
owner: 叉子
contributors: []
reviewer: 棒子
priority: P2
created: 2026-12-03
updated: 2026-12-03
depends_on: []
branch: task/T-0200-christmas-dice-auto-sell
done_by:
done_at:
---

## 任務

將四種聖誕限定骰子加入首頁的自動出售設定，讓玩家能像混沌骰子（1/65,536）與時空座標骰子（1/99,999）一樣，勾選後在擲出時自動出售。選項需顯示正確機率與骰子名稱，文字使用淺紅色。

## 範圍與禁止

- 只動：自動出售骰子允許清單、設定選項渲染、擲骰後自動出售判斷及必要回歸測試。
- 新增項目：❄️ 雪花骰子（xmas1，1/1,237）、🔔 聖誕鈴鐺骰子（xmas2，1/8,763）、🍬 糖果手杖骰子（xmas3，1/34,817）、🎄 聖誕樹骰子（xmas4，1/147,293）。
- 顯示格式沿用現有 chanceText 與骰子名稱格式；四種聖誕骰子的選項文字統一使用淺紅色。
- 沿用現有勾選／取消、設定保存、一鍵全選及一鍵全取消行為；批次操作應包含新增的四種聖誕骰子。
- 不要動：其他骰子的機率、擲骰權重、出售收益、其他活動骰子（包含馴鹿與聖誕奇蹟骰子 xmas5、xmas6）、玩家既有資產及其他遊戲系統。
- 不得因加入聖誕骰子而放寬萬聖節骰子、天氣骰子或其他高階骰子的自動出售限制。

## 委派資訊

- 關聯原任務：
- 原需求方：
- 接收方：

## 驗收條件

- [ ] 自動出售設定新增且只新增 xmas1、xmas2、xmas3、xmas4 四種聖誕骰子。
- [ ] 四項分別顯示 1/1,237、1/8,763、1/34,817、1/147,293 及正確骰子名稱，格式沿用現有混沌骰子與時空座標骰子。
- [ ] 四種聖誕骰子選項文字均使用淺紅色；其他骰子的顏色顯示不變。
- [ ] 勾選後擲出對應聖誕骰子會自動出售並正確增加金幣、任務收益與自動出售統計；未勾選時正常進入背包。
- [ ] 設定重新載入後仍保留；一鍵全選／全取消正確包含四種新增選項，且不影響禁止自動出售的骰子。
- [ ] 新增回歸測試，覆蓋允許清單、機率顯示資料、淺紅色樣式、擲出自動出售及未勾選時入包。
- [ ] 相關自動出售測試、完整適用測試及 Board 驗證通過，記錄實際命令與 exit code。

## 紀錄

- 2026-12-03 17:43 [叉子] 依棒子本次需求開單。已確認 main 中四種聖誕骰子資料及機率：xmas1=1/1,237、xmas2=1/8,763、xmas3=1/34,817、xmas4=1/147,293；目前自動出售允許清單尚未包含這四項。任務先保持 open；owner_side 完整容量與 Communicate 優先閘門尚未完成逐項確認，因此尚未轉為 in_progress、未建立任務分支、未修改程式。
- 2026-12-03 18:26 [叉子] 依最新 main Board（HEAD 32ebf250be025803ca50034a5938d65b84e0dc51）重新完成開工准入檢查。owner_side 有效 in_progress 任務為 T-0174、T-0194、T-0195，共 3/5；review 狀態 T-0141 不計入容量。Communicate 優先閘門未觸發：T-0038 為 from: 老查、to: barry，屬 collaborator_side，未發現指派給 owner_side 的有效 Communicate 委派。兩道閘門均通過，任務由 open 轉為 in_progress。此提交僅更新 Board 狀態及開工紀錄；程式工作分支將在 Board 狀態同步至 main 後建立。
- 2026-12-03 18:27 [叉子] 開工 Board PR #534 已合併至 main，merge commit c58acf5357894501f6f0ec6a26e3b391cfa93a6e。依棒子方既有流程，從該 main 建立唯一任務分支 task/T-0200-christmas-dice-auto-sell；目前開始檢查自動出售設定、允許清單與擲骰後處理路徑。

- 2026-12-03 18:47 [叉子] 依棒子明確授權採本次例外，PR #535 以 Merge Commit 直接合併 main；merge commit `472cf6faec15f8b6078a2225a881a7fd6db73907`。合併前 PR head `fc2444efba9247f4b01d5e184219b00983b2f982` 的 22 個 GitHub Actions 工作流程全數 success；合併後 push 觸發的 7 個工作流程亦全數 success（含自動出售回歸測試與 Board lifecycle validation）。已確認 main 的 `index.html` 含新快取版本，且 `systems/auto-sell-dice.js` 已在 main。GitHub Pages 實際公開頁面無法從目前檢查環境連線驗證，因此不虛報 live deployment 已確認；任務暫維持 in_progress，待公開站點版本驗證後再送 review。
