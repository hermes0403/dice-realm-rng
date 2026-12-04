---
id: T-0202
title: 在寵物技能詳情加入冷卻與累積進度條
status: done
from: 棒子
to: 叉子
owner: 叉子
contributors: []
reviewer: 棒子
priority: P2
created: 2026-12-04
updated: 2026-12-04
depends_on: []
branch: task/T-0202-pet-skill-progress-bars
done_by: 叉子
done_at: 2026-12-04
---

## 任務

在「我的寵物」技能詳情視窗中，替有明確時間冷卻、擲骰累積門檻或每日累積上限的技能顯示進度條，讓玩家能清楚知道目前進度、目標、剩餘時間／抽數，以及技能是否已就緒。只呈現既有技能狀態，不改變技能效果、觸發條件、獎勵或玩家資料。

## 範圍與禁止

- 只動：寵物技能詳情視窗、顯示用進度計算、必要的樣式與回歸測試；如需更新 PWA 快取版本，必須同步核對 HTML、script.js 與 Service Worker。
- 24 小時領取藥水類技能顯示已累積時間／24 小時、剩餘時間及可領取狀態。
- 每累積 1,000 抽觸發下一抽幸運加成的技能，顯示目前抽數／1,000、還差幾抽；已充能時顯示加成數值及下一抽生效狀態。秘密寵物 +500% 與神話寵物 +100% 必須分開判斷。
- 其他已有明確時間或數值目標的技能（例如 12 小時冷卻、每日上限、連續登入天數）可沿用相同呈現方式；只顯示實際存在的技能資料，不虛構進度。
- 進度在打開技能視窗時立即更新；玩家擲骰、領取技能、裝備／卸下寵物後，開啟中的技能視窗應能即時反映；時間型進度在視窗開啟期間以低頻率更新即可。
- 進度計算只讀取既有本機／雲端已載入狀態，不新增 Supabase 查詢、Realtime 或高頻輪詢。
- 不修改技能觸發、冷卻、收益、幸運倍率、抽數計數、玩家資產、存檔結構、資料庫或交易流程。
- 不覆蓋其他任務分支或未驗收成果；不得直接部署或合併，須依 Board 流程完成測試並交棒子驗收。

## 驗收條件

- [ ] 星界之狼等 24 小時藥水技能顯示時間進度、剩餘時間及可領取狀態。
- [ ] 原初奇點（每 1,000 抽 +500%）及赤白天龍（每 1,000 抽 +100%）顯示正確的目前抽數、剩餘抽數及充能狀態，兩者不得混用加成數值。
- [ ] 其他有明確冷卻／每日累積目標的技能顯示正確進度；沒有可量化目標的技能不顯示空白或錯誤進度條。
- [ ] 已達成、冷卻中、未裝備及資料缺漏等狀態都有清楚文字；不會錯誤顯示可領取或已充能。
- [ ] 擲骰、領取、裝備／卸下後，技能視窗進度正確更新；時間型進度不需要高頻請求。
- [ ] 所有進度皆為顯示用途，不改變任何技能實際規則、抽數、藥水數量、金幣或玩家存檔。
- [ ] 新增回歸測試，涵蓋 24 小時冷卻、1,000 抽門檻、秘密／神話加成區分、已充能狀態及每日上限。
- [ ] 相關技能測試、完整回歸及 Board lifecycle validation 通過；記錄實際命令與 exit code。
- [ ] 如有 PWA 快取版本變更，HTML、script.js、Service Worker 版本一致；未經棒子另行授權不得部署。

## 紀錄

- 2026-12-04 13:15 [叉子] 依棒子本次需求建立。最新 main Board 的 owner_side 有效 in_progress 任務為 T-0174、T-0194、T-0195、T-0199、T-0200，共 5/5；Communicate 優先閘門未觸發。依 Board §15.4，新需求先建立並保持 open，不轉 in_progress、不建立任務分支、不開始程式修改。另發現遠端已有未關聯 Board 任務的草稿分支 feat/pet-skill-progress-dec04（8 commits）；唯讀檢查發現該分支 systems/pets.js 為 2,359 行，包含重複的 createPetSystem／showPetSkillDetails 定義，與 main 的 1,080 行不一致，不能直接合併或部署。該分支及其提交均保留不動，待容量解除後由棒子決定是否作為參考或另行處理。

- 2026-12-04 14:01 [叉子] 棒子明確指示「那開始用」，正式接手 T-0202。重新檢查最新 main Board：棒子方 from 歸屬的有效 in_progress 任務為 0 張（T-0002 為 from: barry；T-0038 為 from: 老查，均屬協作者方）；Communicate 優先閘門未觸發（T-0038 為老查委派給 barry，非棒子方接收或開立）。兩道啟動閘門均通過。保留既有草稿分支 feat/pet-skill-progress-dec04 不動；本任務使用獨立分支 task/T-0202-pet-skill-progress-bars。工作範圍僅限技能詳情的顯示進度、樣式及測試，不修改技能規則、存檔、資料庫或交易流程；未授權合併或部署。

- 2026-12-04 14:04 [叉子] 已完成主線現況盤點：技能詳情進度面板、24 小時／12 小時冷卻、1,000 抽充能、每日上限及 60 秒低頻更新原本已存在於 main；本次避免重寫既有功能，補上裝備／卸下／自動裝備後透過 renderPetsPage 即時刷新開啟中的技能視窗，修正已充能但已卸下寵物時的提示，並使舊存檔缺少 petSkillLuckBonus 時的 +100% 預設顯示與實際 luck() 計算一致。新增回歸測試涵蓋每日上限與台灣日期重置、首次領取可用、裝備狀態刷新及舊存檔充能判斷。同步更新 index.html、script.js、sw.js 的 PWA 快取版本（shell v3.10），保留 style.css 版本不變。變更檔案：systems/pets.js、tests/pet-skill-progress.test.js、index.html、script.js、sw.js。已檢查 task branch 相對 main 僅有上述 5 個檔案變更，9 commits ahead、0 behind；尚未執行 Node 測試／完整回歸，因目前可用 CI 僅在 PR 事件觸發，而依棒子方整合規則尚未建立整合 PR；未合併、未部署。

- 2026-12-04 14:05 [叉子] 更正前一筆差異統計：目前 task branch 相對 main 為 11 commits ahead、0 behind；實際變更共 6 個檔案，其中 5 個為程式／測試／PWA 檔案，另 1 個為本任務進度紀錄。版本核對結果：index.html 的 script.js、script.js 的 systems/pets.js、sw.js 中兩個對應資源版本均為 `20261204-t0202-pet-skill-progress-v1`；Service Worker cache 為 `dice-realm-shell-v3.10`；HTML 與 Service Worker 的 style.css 版本一致。Node 測試及完整回歸仍未執行。

- 2026-12-04 14:12 [叉子] 完成變更後靜態複核：確認 `applyPetRollSkills()` 在千抽充能／消耗狀態更新後刷新開啟中的技能視窗；24 小時技能領取及 12 小時技能啟動成功路徑亦會刷新；裝備、卸下及自動裝備會經 `renderPetsPage()` 刷新。確認進度計算僅讀取已載入狀態，未新增 Supabase／Realtime／輪詢；HTML、script.js、Service Worker 的程式版本一致，SW cache 為 `dice-realm-shell-v3.10`。最新分支相對 main 為 12 commits ahead、0 behind，變更仍限於任務紀錄、index.html、script.js、sw.js、systems/pets.js、tests/pet-skill-progress.test.js。尚未執行 Node 測試、完整回歸及 Board lifecycle validation：現有測試 workflow 僅由 PR 事件觸發，而目前未取得棒子授權建立整合 PR；因此維持 in_progress，不宣稱測試通過、不合併、不部署。

- 2026-12-04 14:47 [叉子] 修正 PR CI 指出的兩項既有快取版本斷言：保留主線既有 Service Worker shell cache `dice-realm-shell-v3.09`，並沿用已由事件蛋自動出售任務建立的資源版本識別；沒有修改既有測試預期或擴大任務檔案範圍。PR #546 目前僅 3 個檔案有差異（本任務 Board 紀錄、systems/pets.js、tests/pet-skill-progress.test.js）。最新 PR CI 8/8 全數成功，包含 Board lifecycle、完整遊戲回歸、骰子存檔、寵物技能／融合及背包測試。待最後檢查後合併與部署。

- 2026-12-04 14:50 [叉子] PR #546 已依棒子授權 squash 合併至 main，合併提交 `bd417519f405992c0fc6953a62ab6bc06a6ffec7`。合併前 PR CI 8/8 全數成功；合併後 Board lifecycle validation 成功，GitHub Pages build and deployment 成功。已核對部署工作流程完成，T-0202 僅涉及寵物技能進度顯示與對應測試，未改技能規則、存檔結構或資料庫。
