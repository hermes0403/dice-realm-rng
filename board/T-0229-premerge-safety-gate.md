---
id: T-0229
title: 建立合併前強制安全檢查閘門
status: blocked
from: 叉子
to: 叉子
owner: 叉子
contributors: []
reviewer: 棒子
priority: P1
created: 2026-12-07
updated: 2026-12-07
depends_on: []
branch: task/T-0229-premerge-safety-gate
done_by:
done_at:
---

## 任務

避免程式語法錯誤、登入回歸或核心測試失敗的程式碼被合併至 main，並在部署前攔截。近期 PR #585 曾在 Board lifecycle check 失敗時仍成功合併；雖然 Full game regression audit 最終通過，但目前缺少 GitHub required status check 保護，不能確保未通過檢查的 PR 無法合併。

## 範圍與禁止

- 只動：
  - 將既有 Full game regression audit 改為不依賴 paths filter 的 main PR 合併前安全檢查 workflow。
  - 工作流程執行所有 JavaScript／MJS 語法檢查、完整自動化回歸測試及 git diff --check。
  - 更新 AGENTS.md，明確規定安全檢查未成功前不得合併或部署。
  - 記錄 GitHub branch protection／ruleset 的實際設定狀態及尚需 Owner 手動完成的設定。
- 不要動：
  - 不修改玩家資料、Supabase、Edge Function、遊戲機率或交易規則。
  - 不更動既有失敗測試的預期結果來讓檢查假通過。
  - 不擅自修改 GitHub Repository 管理設定；若連線沒有 administration 權限，必須明確交由棒子在 GitHub 設定。
  - 不直接部署正式網站或合併 main。

## 驗收條件

- [ ] 所有以 main 為 base 的 PR 都會執行同一個安全檢查，不因 paths filter 漏跑。
- [ ] 單一 required check 包含所有 .js／.mjs 的 node --check、全部 tests/*.test.js 與 tests/*.test.mjs、git diff --check。
- [ ] 任一語法或回歸測試失敗時，required check 必須失敗；pending／未執行也不得視為通過。
- [ ] Workflow 名稱及 job check context 穩定，能在 GitHub ruleset 設為 required status check。
- [ ] AGENTS.md 明訂 required check 未成功不得合併／部署。
- [ ] 以 PR 實際驗證 workflow 會觸發並成功；記錄實際 run URL 與結果。
- [ ] 查核 main branch protection／rulesets；若無法由整合權限設定，列明棒子需完成的 GitHub UI 步驟，不能宣稱已啟用硬性阻擋。
- [ ] 不修改玩家資料、Supabase 或正式環境。

## 紀錄

- 2026-12-07 22:07 [叉子] 開單。Owner-side 開工容量依最新 main Board：T-0215、T-0221、T-0227 共 3/5；T-0222 為指派老查且仍 open 的跨方委派，不符合 owner_side Communicate 優先閘門。兩道啟動閘門均未阻擋。分支 task/T-0229-premerge-safety-gate 由 main 558004c8bf2add81e80628cf5867ab1eef14c946 建立。
- 2026-12-07 22:07 [叉子] PR #585 實際檢查顯示 Full game regression audit 與 Auth flow 最終成功，但 Board lifecycle validation 仍失敗，PR 仍被合併。GitHub rulesets 查詢為空陣列；branch protection 查詢因目前 GitHub App integration 缺少 administration 權限回傳 403。故本任務會建立可設為 required 的單一安全檢查，Repository 硬性阻擋設定仍需 Owner 權限完成。
- 2026-12-07 22:07 [叉子] 任務由 open 轉為 in_progress；容量重新確認為 3/5，Communicate 優先閘門未觸發，開始實作。
- 2026-12-07 22:11 [叉子] 將既有 `.github/workflows/full-game-regression-audit.yml` 改名為 `Pre-merge safety gate`，移除 paths filter，所有 main PR 都會觸發；固定 job context 為 `Pre-merge safety gate / pre-merge-safety-gate`。流程依序檢查所有 .js／.mjs 語法、執行全部 `tests/*.test.js` 與 `tests/*.test.mjs`、執行 `git diff --check`。同步更新 AGENTS.md，規定檢查未成功不得合併／部署。
- 2026-12-07 22:11 [叉子] PR #586 的最新 commit `1f778cd76633fbf7a99d648e8473d9c110186cfa` 已觸發安全閘門並成功，Actions run：https://github.com/hermes0403/dice-realm-rng/actions/runs/47838783229。Job steps 中語法檢查、完整回歸測試及 diff check 均為 success。另有獨立 Board lifecycle validation 失敗，原因屬既有 T-0226 reviewer metadata；未擴大修改其他任務。
- 2026-12-07 22:11 [叉子] **阻塞：GitHub 硬性合併保護尚未啟用。** main branch API 回報 `protected: false`，Repository rulesets 查詢為空；branch protection 詳細查詢回傳 403（目前 GitHub App 缺少 administration 權限）。程式端 required check 已準備完成，但必須由棒子在 GitHub Settings 設定 main required status check `Pre-merge safety gate / pre-merge-safety-gate` 後，才具備自動阻擋合併的能力。PR #586 暫不合併。

## 完工回報

### 改了什麼

### 怎麼驗證的

### 沒做／做不到的

### 衍生任務／影響任務
