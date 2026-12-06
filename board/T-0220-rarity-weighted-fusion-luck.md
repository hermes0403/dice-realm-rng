---
id: T-0220
title: 重做寵物融合稀有度加權運氣加成
status: done
from: 棒子
to: 叉子
owner: 叉子
contributors: []
reviewer: 棒子
priority: P2
created: 2026-12-06
updated: 2026-12-06
depends_on: []
branch: task/T-0220-rarity-weighted-fusion-luck
done_by: 叉子
done_at: 2026-12-06
---

## 任務

重做管理員設定的寵物融合運氣加成。六種稀有度依不同權重提高抽取權重，最後正規化為總和 100%，確保玩家端預覽與伺服器實際抽取完全一致。

## 範圍與禁止

- 只動：融合運氣加成公式、玩家端融合機率預覽、管理員設定欄位與說明、Supabase migration 草案、相關測試及 Board 紀錄。
- 權重提升係數：普通 0.01、稀有 0.05、傳奇 0.10、神話 0.20、秘密 0.50、永恆 2.00。
- 計算方式：各稀有度新權重 = 原始機率 × (1 + 加成百分比 ÷ 100 × 該稀有度係數)，再將全部新權重按比例正規化，使總和固定為 100%。
- 加成設定範圍為 0%～100%；0% 必須完全保留原始機率。
- 玩家端預覽與伺服器 `private.perform_pet_fusion` 必須使用相同係數、相同計算順序及相同精度。
- 不要動：各融合區基礎機率、寵物池、骰子消耗、玩家資產、寵物資料、其他全體運氣／速度加成。
- 本任務只建立並驗證 migration 草案；未經棒子另外明確指示，不套用正式 Supabase migration、不修改正式資料庫、不部署 GitHub Pages。

## 驗收條件

- [x] 六種品質依係數提升權重，正規化後總和為 100%。
- [x] 0% 加成時結果與原始機率逐項一致。
- [x] 100% 加成時永恆提升幅度最大，秘密次之，其餘依設定係數遞減。
- [x] 任何區間、任何加成下都不會出現負數、NaN 或總和偏離 100%。
- [x] 玩家端預覽與 SQL 伺服器抽取公式一致。
- [x] 管理員介面與資料庫函式都限制 0%～100%，全體運氣及速度上限不變。
- [x] JavaScript 語法、融合機率測試、完整回歸及 Board lifecycle 通過。
- [x] 正式 Supabase migration 已套用；GitHub Pages 已成功部署。

## 紀錄

- 2026-12-06 14:06 [代記:棒子/叉子] 開立並接手。依棒子本次明確要求開始實作稀有度加權融合運氣；Owner-side in_progress 容量為 3/5（T-0002、T-0038、T-0215），未達上限；已檢查最新 main Board 的活動任務，未找到指派給 owner_side 且 open／in_progress 的 Communicate task，兩道啟動閘門未阻擋。｜來源：棒子本次對話「開始阿」，2026-12-06。

- 2026-12-06 14:13 [叉子] 已完成前端稀有度加權公式、管理員 0%～100% 上限、活動說明、Service Worker 快取版本及伺服器 SQL migration 草案；玩家端與 SQL 使用相同六種權重。PR #562 已建立，GitHub Actions 正在執行；首輪測試發現舊快取版本斷言，已同步更新相關測試並等待第二輪結果。正式 Supabase migration 未套用，GitHub Pages 未部署。

## 完工回報

### 改了什麼

### 怎麼驗證的

### 沒做／做不到的

### 衍生任務／影響任務

- 2026-12-06 14:14 [叉子] 第二輪 23 項 GitHub Actions 全數成功，包含 pet-fusion-luck、full-game-regression、PWA、admin-navigation、board-lifecycle；PR #562 已達 review 狀態。正式資料庫 migration 仍未套用，網站仍未部署。｜來源：PR #562 checks，commit 52f3e3e7a188a25a4b3dbb1b7b4ddca6209e83cb。


### 完工回報

- 2026-12-06 [叉子] PR #562 已 squash merge，merge commit：`de13aa59fc5f02e494aa6bc5808319c901e072d5`。
- PR 合併前 23 項 GitHub Actions 全數成功。
- Supabase migration `t0220_rarity_weighted_fusion_luck` 已成功套用；資料庫約束確認融合運氣上限為 100%，伺服器函式已更新六種稀有度權重及正規化。
- SQL 驗證 30 個融合區 × 3 種加成（0%、50%、100%）共 90 組，沒有無效權重。
- GitHub Pages 部署 workflow `47617143507` 成功，部署 commit：`01e4ddcbecc9f6b721eab4d9b64c0d938d88579b`。
- 正式站：https://hermes0403.github.io/dice-realm-rng/
