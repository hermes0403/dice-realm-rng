---
id: T-0214
title: 公會等級擴充至 Lv.27 與高階獎勵
status: review
from: barry
to: 老查
owner: 老查
contributors: []
reviewer: barry
priority: P1

created: 2026-12-05
updated: 2026-12-05
done_by: 老查
done_at: 2026-12-05
depends_on: []
branch: task/T-0214-guild-levels-21-27
done_by:
done_at:
---

## Owner 確認內容

- Lv.15 保留星環徽章特效，並解鎖冰晶藍文字。
- Lv.17：15,000 XP，天堂藥水 I ×1。
- Lv.18：16,000 XP，天堂藥水 I ×2。
- Lv.19：17,000 XP，紫金色調、極光幻境背景。
- Lv.20：17,500 XP，天堂藥水 II ×1。
- Lv.21：18,000 XP，幸運藥水 II ×10。
- Lv.22：18,300 XP，天堂藥水 I ×1。
- Lv.23：18,600 XP，隨機神話寵物；排除聖誕限定與公會限定寵物。
- Lv.24：19,000 XP，金錢藥水 II ×8。
- Lv.25：20,000 XP，天堂藥水 III ×1。
- Lv.26：20,500 XP，紅曜金文字。
- Lv.27：21,000 XP，深空星環背景。

以上 XP 為升到該級所需的單級 XP。Lv.2～Lv.16 沿用既有確認值。

## 實作範圍

- 伺服器權威升級門檻與 Lv.21～27 獎勵。
- Lv.23 從一般神話寵物池隨機抽取，使用唯一獎勵事件防止重複發放，加入伺服器領取佇列，背包有空位後自動同步至雲端寵物背包。
- 新增天堂藥水 III 的雲端待領取計數器與同步。
- Lv.26、Lv.27 外觀解鎖由伺服器獎勵事件驗證；只有隊長與副隊長可修改。
- 保留既有公會等級及進度：新增 XP offset，依原等級與原進度比例換算至新門檻，不回溯重發任何舊獎勵；後續以 `20261205133000_t0214_guild_progress_offset_correction.sql` 校正進度比例。
- Lv.15 星環徽章特效保持可用，Lv.19 極光背景可直接選擇。

## 驗收

- [x] GitHub Actions 全數成功。
- [x] 正式 Supabase migration 套用並回讀驗證。
- [x] GitHub Pages 部署成功。
- [x] 驗證現有公會等級／進度未倒退，並驗證 Lv.21～27 門檻與獎勵設定。
- [x] 確認 Lv.23 寵物排除名單及雲端背包發放流程。
