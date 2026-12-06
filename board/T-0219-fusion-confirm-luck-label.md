---
id: T-0219
title: 調整融合確認視窗與秘密字體顏色
status: review
from: 棒子
to: 叉子
owner: 叉子
contributors: []
reviewer: 棒子
priority: P2
created: 2026-12-06
updated: 2026-12-06
depends_on: []
branch: task/T-0219-fusion-confirm-luck-label
done_by:
done_at:
---

## 任務

精簡寵物融合前確認視窗，將合成品質機率改為合成運氣加成顯示，並將秘密稀有度文字改成黑白雙色。

## 範圍與禁止

- 只動：融合確認視窗文字與欄位、秘密稀有度文字漸層、相關測試及 Board 紀錄。
- 不要動：實際合成機率、管理員合成運氣活動的計算方式、玩家資產、骰子或寵物資料。
- 合成確認視窗移除「合成品質機率」整段。
- 顯示「合成運氣加成」及「合成運氣加成：0%」；活動生效時顯示目前設定的加成百分比。
- 保留「天氣變異」欄位，移除外觀變異的長說明。
- 秘密稀有度文字使用清楚的黑白雙色，不沿用紫色。

## 驗收條件

- [x] 無合成運氣活動時，確認視窗固定顯示「合成運氣加成：0%」。
- [x] 活動生效時顯示目前合成運氣加成百分比。
- [x] 不再顯示合成品質機率、外觀變異長說明。
- [x] 天氣變異資訊仍正確顯示。
- [x] 秘密稀有度文字同時呈現黑色與白色。
- [x] 相關測試、JavaScript 語法及 Board lifecycle 驗證通過。

## 紀錄

- 2026-12-06 13:08 [代記:棒子/叉子] 開立並接手；依棒子本次明確要求修改融合確認視窗與秘密字體顏色。Owner-side in_progress 容量檢查：1/5（T-0215）；Communicate 優先閘門未觸發。｜來源：棒子本次對話原話，2026-12-06。

- 2026-12-06 13:14 [叉子] 完成確認視窗與秘密文字樣式修改；PR #561 已建立，13 個 GitHub Actions checks 全部成功。實際合成機率與管理員加成演算法未修改，等待 Owner 驗收及加成方式決策。

## 完工回報

### 改了什麼
- `systems/pets.js`：移除合成品質機率、外觀變異長說明；固定顯示合成運氣加成，無活動時為 0%，活動期間顯示目前設定百分比。
- `style.css`：秘密稀有度文字改為黑白雙色漸層。
- `tests/pet-fusion-result-modal.test.mjs`：更新確認視窗文案測試。
- Board 新增 T-0219 任務檔與索引。

### 怎麼驗證的
- PR #561：13 個 GitHub Actions checks 全部 completed/success，包含 board-lifecycle、pet-fusion-luck、full-game-regression、pwa-display。
- Commit：`db3a66a699c713ffdb073dd7d94bde729903229b`。

### 沒做／做不到的
- 未修改實際合成機率、管理員合成運氣計算方式或 Supabase。
- 尚未合併 main、尚未部署 GitHub Pages，等待 Owner 指示。

### 衍生任務／影響任務
- 管理員合成運氣加成演算法屬額外產品決策，先提出建議，未納入本次修改。
