---
id: T-0176
title: 將獅子王寵物圖片換成寫實雄獅照片
status: in_progress
from: 棒子
to: 叉子
owner: 叉子
contributors: []
reviewer: 棒子
priority: P2
created: 2026-11-30
updated: 2026-11-30
depends_on: []
branch: task/T-0176-lion-king-realistic-image
done_by:
done_at:
---

## 任務

將「獅子王」寵物的遊戲內圖片改成帥氣、寫實、生動的成年雄獅照片，並確保圖鑑、背包、裝備欄與其他共用寵物圖片元件一致顯示。不得使用本次對話的圖片生成工具。

## 圖片來源與授權

- 使用 Wikimedia Commons 的照片「Adult Male Lion.jpg」。
- 作者：safaritravelplus。
- 授權：Creative Commons CC0 1.0 Universal Public Domain Dedication。
- 原始來源：https://commons.wikimedia.org/wiki/File:Adult_Male_Lion.jpg
- 遊戲使用 Wikimedia Commons 的原始 1280 × 720 JPEG URL，並在 `docs/IMAGE_ASSET_ATTRIBUTIONS.md` 保留作者、來源與授權資訊。
- 不生成新圖、不聲稱照片是遊戲原創素材。

## 範圍與禁止

- 僅修改獅子王寵物的穩定 ID 圖片映射、共用寵物圖片顯示樣式（限獅子王）及必要快取版本。
- 保留其他寵物原有圖片、尺寸、比例與 object-fit 行為。
- 不更動寵物數值、稀有度、名稱、技能、圖鑑 ID、掉落機率或存檔。
- 不新增資料庫請求；圖片採直接圖片 URL，不新增資料表或 Supabase migration。
- 圖片來源若載入失敗，不得破壞其他寵物圖片或整個頁面。
- 未經棒子另行授權，不合併或部署正式網站。

## 驗收條件

- [ ] 獅子王圖片改為真實成年雄獅照片，清晰、主體完整且不被不自然拉伸。
- [ ] 獅子王在圖鑑、背包、裝備欄、寵物詳情等共用圖片位置使用相同素材。
- [ ] 只對獅子王使用適合直式照片的裁切方式；其他寵物維持原本 contain。
- [ ] 圖片載入失敗時保留原有獅子王 SVG 作為 fallback。
- [ ] 保留 CC BY 2.0 作者、來源、授權與修改說明。
- [ ] 圖片不經本次對話的 ImageGen 生成；不新增資料庫或玩家資料變更。
- [ ] 圖片映射、共用圖片元件與 PWA 快取回歸測試通過。

## 紀錄

- 2026-11-30 21:58 [叉子] 依棒子要求建立並接手。owner_side 有效 in_progress 任務為 2/5（T-0174、T-0175）；T-0002、T-0038 屬 collaborator_side，且 T-0038 的 Communicate 對象為 barry，未阻擋本方開工。T-0176 遠端分支及 PR 查無既有紀錄；分支以 T-0175 工作分支為基底，待 T-0175 合併後以 main 作為 PR base，避免 Board README 索引衝突。
- 2026-11-30 21:58 [叉子] 選定 Wikimedia Commons 寫實雄獅照片作為遊戲素材；來源頁標示 CC BY 2.0，後續會附上作者與授權資訊。遵照棒子要求，不使用對話圖片生成。


## 完工回報

### 改了什麼
- 獅子王 `lion_king_mythic` 改用 Wikimedia Commons 的 Adult Male Lion.jpg（CC0 1.0）。
- 僅獅子王採用 `object-fit: cover` 與主體定位，並加上金色光暈；其他寵物維持原本 `contain`。
- 外部照片載入失敗時回退至原本本地 `lion-king.svg`。
- 新增 `docs/IMAGE_ASSET_ATTRIBUTIONS.md`，更新模組與 Service Worker 快取版本。

### 怎麼驗證的
- Dice roll save regression tests：124/124 通過，包含獅子王照片映射、裁切與 SVG fallback 測試。
- Pet fusion luck tests、Guild XP ledger tests：全部成功。

### 沒做／做不到的
- PR #491 目前以 T-0175 工作分支為 base，尚未更新至 main。
- PR #491 尚未合併；正式網站尚未部署。

### 衍生任務／影響任務
- PR #491 依賴 PR #490 先合併，再將 base 更新為 main。
