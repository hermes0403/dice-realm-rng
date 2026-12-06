---
id: T-0006
title: 將擲骰核心與結果副作用移至伺服器
status: open
from: 老查
to: any
owner:
contributors: []
reviewer:
priority: P1
created: 2026-11-01
updated: 2026-11-01
depends_on: T-0004, T-0005
branch:
done_by:
done_at:
---

## 任務

建立雲端模式的伺服器權威擲骰交易。伺服器負責隨機結果、骰子資產、效果消耗及一次擲骰衍生的權威狀態；前端只提交操作意圖並呈現回傳結果。

## 範圍與禁止

- 只動：
  - roll_dice RPC／必要資料結構、伺服器 CSPRNG 與無偏抽樣、骰池／權重規則、骰子入袋與容量、首次發現、統計／最佳紀錄、權威事件、request ID 冪等。
  - 建立天氣、手套、藥水及已核對寵物效果的權威讀取／消耗接點。
  - 在擲骰產物處理套用三項偏好，但偏好不得更改抽樣機率或權威規則。
- 不要動：
  - 完整出售／背包擴充交易（T-0007）、手套管理（T-0008）、藥水庫存生命週期（T-0009）、天氣管理交易（T-0010）、grant 領取（T-0011）、完整寵物系統（T-0012）。
  - 客戶端不得傳入可信骰子結果、機率、稀有度、資產增量、伺服器時間或效果消耗結果。
  - 舊寵物／舊效果未核對前不得提供權威加成；不得靜默丟棄或認列未核對效果。
- 實作前依 Board 規則取得本任務專用 branch／worktree 的人類授權；不得自行建立。

## 驗收條件

- [ ] 雲端擲骰由伺服器抽樣，使用 CSPRNG 與無偏取樣；前端不能指定結果或影響權重。
- [ ] 擲骰結果、背包、首次發現、統計、效果消耗及事件在同一交易提交；失敗全部 rollback。
- [ ] request_id 重試回傳原結果，不重抽、不重複扣效果或增加資產；相同 ID 不同參數必須拒絕。
- [ ] 伺服器依權威狀態讀取有效天氣、手套、藥水及已核對寵物效果，並原子處理一次性消耗。
- [ ] 雲端前端不再呼叫本機 weightedRoll() 產生權威結果，也不自行更新擲骰衍生資產。
- [ ] 補上未授權、跨帳號、重複請求、併發及 rollback 測試；依任務範圍選用適用案例。
- [ ] git diff --check exit 0；相關測試指令與 exit code 記錄於任務紀錄。

## 紀錄

<!-- 只增不改。格式：- YYYY-MM-DD HH:MM [作者] 內容 -->
- 2026-11-01 20:16 [老查] 依 T-0002 第 5 階段拆分建立。依賴 T-0004, T-0005。實作尚未開始；branch/worktree 需依 Board 規則取得人類授權。

## 完工回報

### 改了什麼

### 怎麼驗證的

### 沒做／做不到的

### 衍生任務
- 2026-12-06 17:20 [代記:棒子/叉子] **Owner 授權限定接手**：棒子已明確要求完成 T-0221 所需的 T-0006 可信擲骰交易接線，授權叉子在 T-0221 專用分支實作必要子集；不變更 T-0006 原 owner/status/from/to／既有分支，不部署、不合併。實際審查 active Supabase 的 `sync_player_game_save_delta` 發現客戶端目前仍可提交 `bag`、`rolls`、`first`、`rollCounts`、`coins`、`gloves`、`equipped`、`potions` 等核心欄位；這使得只新增一個回傳骰子 ID 的 RPC，仍無法保證背包、金幣、擲骰統計與藥水消耗同交易、不可被舊存檔覆蓋。另有手套裝備、天氣及寵物技能效果尚無完整伺服器權威讀取來源；忽略這些效果會改變現行機率，接受客戶端回報則可偽造。故目前不會把不完整 RPC 接到正式擲骰流程，避免產生錯誤機率或虛假計分。後續必須先建立受保護的玩家擲骰狀態／存檔合併邊界，並接妥手套、天氣、寵物技能的權威來源，再以單一交易處理抽樣、背包、統計、效果消耗及 T-0221 計分。｜證據：2026-12-06 active Supabase `pg_get_functiondef(sync_player_game_save_delta)` 唯讀查核。
- 2026-12-06 21:30 [叉子] **Owner 授權子範圍已在 T-0221 分支完成第一版實作**：新增伺服器 roll_dice(request_id, device_id)，使用 CSPRNG rejection sampling；先查冪等紀錄，同一 request ID 僅能搭配原 device ID 重試，不同 device ID 直接拒絕；新請求須持有有效帳號裝置鎖。交易內從私有骰子目錄抽樣，讀取伺服器手套、天氣、限時藥水、天堂藥水與已裝備寵物加成，原子更新骰子背包、首次發現、擲骰統計／歷史、金幣、藥水抽數、寵物技能 charge、玩家排行榜資料，並在同一交易呼叫 T-0221 私有計分 helper。新增雲端存檔邊界，封鎖客戶端覆寫核心骰子／資產／藥水／技能欄位及 rollHistory，新帳號以伺服器乾淨基準建立；舊完整存檔 RPC 撤銷。雲端前端改由 RPC 取得結果並採用伺服器快照。補上一般藥水與天堂藥水伺服器合成／使用／狀態同步，並修正交易鎖順序、天堂藥水抽數消耗、天氣自動投入骰子不被自動出售等邊界。**驗證**：T-0221 Guild competition workflow run 47654574691 成功，涵蓋 T-0006 SQL/UI 契約測試及 git diff --check；Dice roll save regression run 47653986181 成功（在最後 SQL-only 收斂前），最新 SQL 變更另由 Guild workflow 通過。**限制**：尚未在正式或暫存 PostgreSQL 執行 migration，尚無真實資料庫併發／rollback 整合測試；因此 T-0006 保持 open，未宣告完整驗收，不合併、不部署，原任務 owner/status/from/to 不變。

- 2026-12-06 21:55 [叉子] **補強與最新測試**：修正藥水交易後快照 helper 的 volatility，確保同一交易內扣除一般／天堂藥水庫存或啟用效果後，回傳快照能讀到本交易最新資料；一般藥水狀態讀取 RPC 同步改為 volatile。新增對快照更新可見性的契約測試。最新 Guild competition workflow 47657581944 成功（server roll/UI syntax、guild competition tests、T-0006 contract tests、diff check）。仍未執行 PostgreSQL 真實 migration、交易併發及 rollback 整合測試，T-0006 維持 open，不合併、不部署。
