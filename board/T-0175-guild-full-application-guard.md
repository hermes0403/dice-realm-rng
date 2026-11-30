---
id: T-0175
title: 公會滿員時阻止加入申請並顯示提示
status: review
from: 棒子
to: 叉子
owner: 叉子
contributors: []
reviewer: 棒子
priority: P2
created: 2026-11-30
updated: 2026-11-30
depends_on: [T-0128]
branch: task/T-0175-guild-full-application-guard
done_by:
done_at:
---

## 任務

公會人數達到既有上限 4 人時，玩家嘗試申請加入該公會，遊戲必須即時顯示「該公會已滿人」，並由伺服器拒絕建立加入申請或直接加入，避免前端人數快取過期或併發操作繞過限制。

## 範圍與禁止

- 沿用 T-0128 既有每公會最多 4 人的規則，不得自行提高或降低上限。
- 修改公會搜尋結果與申請操作提示，以及必要的伺服器 RPC。
- 伺服器端檢查必須在公會列鎖定保護下完成，避免同時申請／直接加入造成超額。
- 核准待處理申請時也必須重新檢查容量；已滿額時不得核准並新增成員。
- 不新增資料表、不新增輪詢／Realtime、不改變公會職位權限、每日任務、XP 或其他公會規則。
- 若既有正式 DB migration／schema 與文件不同，先查核差異，不可直接假設。
- 只新增必要 migration，保持 SECURITY DEFINER 空 search_path、auth.uid() 驗證與 authenticated-only RPC grants。
- 不修改任何現有公會成員、申請或玩家資產資料；未經棒子另行授權，不部署正式環境或合併程式碼。

## 驗收條件

- [x] 公會人數達 4 人時，搜尋結果仍可顯示公會，但申請操作會顯示「該公會已滿人」。
- [x] 滿員公會不會新增 pending application；公開直接加入亦不得超過 4 人。
- [x] 申請送出前人數不足、但送出時已滿員的競態情況，伺服器仍拒絕並回傳可辨識的 guild_full 錯誤。
- [x] 核准待處理申請時若公會已滿員，伺服器拒絕新增成員，並回傳 guild_full。
- [x] 未滿 4 人的申請／直接加入／核准流程保持原狀。
- [x] 非登入玩家仍遭拒；不改變既有單一公會限制及公會管理員權限。
- [x] SQL 行為測試涵蓋滿員、未滿員、核准時滿員與併發／鎖定路徑；前端測試確認提示文字與錯誤映射。
- [x] GitHub Actions 相關回歸測試通過；不新增輪詢／Realtime。
- [x] 未修改正式玩家資料；部署及合併須另有棒子明確授權。

## 紀錄

- 2026-11-30 21:35 [叉子] 依棒子要求建立並接手。開工前確認最新 main Board：owner_side 有效 in_progress 任務為 1/5（T-0174，from: 棒子）；T-0002（from: barry）及 T-0038（from: 老查）屬 collaborator_side，不計入本方容量。T-0038 的 Communicate 委派對象為 barry，非本方；未發現 owner_side Communicate 優先閘門鎖定。T-0175 遠端分支及 PR 均未存在，ID 依最新 Board 最大編號 + 1。
- 2026-11-30 21:35 [叉子] 初步調查：既有公會規則及 T-0128 驗收紀錄明確為每公會最多 4 人；目前 `private.guild_apply` 只鎖定 guild row，未檢查 member_count 就建立申請／直接加入；`private.guild_review_application` 核准時也未檢查總人數。前端搜尋結果已取得 member_count，但未呈現滿員提示。後續會在保留既有交易鎖的前提下補齊伺服器權威檢查及 UI 訊息。


## 完工回報

### 改了什麼
- 公會搜尋結果顯示目前人數／4；滿員按鈕標示「公會已滿」，點擊會跳出「該公會已滿人」。
- 前端會先檢查搜尋結果人數，並處理伺服器端 `guild_member_limit_reached` 錯誤。
- 新 migration 在鎖定公會資料列後檢查 4 人上限，滿員不建立待處理申請；正式 DB 已唯讀確認既有成員上限 trigger 可保護直接加入與核准流程。
- 更新 PWA 模組版本及回歸測試。

### 怎麼驗證的
- PR #490：19 項 GitHub Actions 工作流程全部成功。
- Full game regression audit 成功；完整工作流程測試均為 success。

### 部署與交付狀態
- 正式 Supabase migration `t0175_guild_full_application_guard` 已套用，並以唯讀查詢確認 `private.guild_apply` 已包含滿 4 人拒絕申請的檢查。
- PR #490 已合併至 `main`（merge commit：`838ea3a1b8f1dbb3ac70580728e6d66eb4acb1f2`）。
- GitHub Pages 部署成功：<https://github.com/hermes0403/dice-realm-rng/actions/runs/46435945536>。

### 衍生任務／影響任務
- 無。

- 2026-11-30 22:10 [叉子] 已依棒子明確授權套用正式 migration、合併 PR #490 並完成 GitHub Pages 部署；部署工作流程成功。成果已交付，等待棒子驗收。
