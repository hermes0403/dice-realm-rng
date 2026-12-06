---
id: T-0221
title: 新增公會稀有骰子競賽與天堂藥水排除計分
status: in_progress
from: 棒子
to: 叉子
owner: 叉子
contributors: []
reviewer: 棒子
priority: P1
created: 2026-12-06
updated: 2026-12-07
depends_on: [T-0002, T-0006, T-0009]
branch: task/T-0221-rarest-dice-default-view
done_by:
done_at:
---

## 任務

沿用既有公會重量競賽的活動頁、排行榜及管理員活動控制，新增「公會稀有骰子競賽」。活動期間每位玩家在未使用天堂藥水 I、II、III 的擲骰中，只保留分母最大的稀有骰子紀錄；公會總分為所有有效成員個人最高分相加，並依公會總分排名。

## 範圍與禁止

- 沿用既有公會競賽入口、活動頁、排行榜、即時更新及管理員開始／結算流程。
- 活動標題及英文識別改為 GUILD RAREST DICE COMPETITION／公會稀有骰子競賽；原重量競賽已結算紀錄與獎勵不得被改寫。
- 個人紀錄顯示最高骰子名稱、機率分母（例如 1/16,384）及分數（16,384）；同一玩家只保留最高分母，較低或相同紀錄不得累加。
- 公會總分為該公會目前有效成員個人最高分的總和；全服公會排行榜按總分由高至低排序；成員個人貢獻列表同時顯示骰子紀錄與分數。
- 只有活動開始後、且擲骰時未啟用天堂藥水 I、II、III 的成功擲骰可計分；其他運氣加成是否影響資格不擴張本規則。
- 分數以骰子目錄的正式分母為準，不接受客戶端任意提交分母、分數、藥水狀態或擲骰時間。
- 玩家加入／退出公會、活動期間成員異動、競賽結算、獎勵發放及重複請求須維持伺服器權威與冪等性；退出者對原公會的有效分數歸零。
- 獎勵：第 1 名黃金餘燼龍＋天堂藥水 II ×1、天堂藥水 I ×1＋1500 公會 XP；第 2 名黃金餘燼龍＋天堂藥水 II ×1、天堂藥水 I ×1＋1000 公會 XP；第 3 名餘燼龍＋天堂藥水 II ×1＋700 公會 XP；第 4 名天堂藥水 II ×1＋400 公會 XP；第 5 名起天堂藥水 I ×1＋100 公會 XP。公會 XP 於結算時加至公會經驗，使用 event/guild 唯一帳本避免重複發放。限定寵物使用正式獎勵資產 ID，不得錯發既有獅子王獎勵。
- 管理員可設定結束時間並開始活動；沿用既有安全管理員驗證及結算控制。不得自行設定活動日期或自動開始。
- 由於目前擲骰結果及藥水狀態仍需確認伺服器端可信來源，本任務依賴 T-0002；在可信伺服器擲骰紀錄可用前，不得開放正式計分或以客戶端資料補分。
- 不修改舊重量競賽資料、既有玩家歷史紀錄、一般擲骰機率或藥水效果；不直接部署正式資料庫或 GitHub Pages，除非棒子另行明確授權。

## 驗收條件

- [ ] 活動頁沿用既有版型並正確顯示新活動名稱、狀態、結束時間、個人最高紀錄及公會總分。
- [ ] 個人列表顯示玩家名稱、最稀有骰子、1/N 機率及 N 分；同一玩家只保留最高分母。
- [ ] 公會總分精確等於目前有效成員個人最高分相加；排行榜依公會總分排序。
- [ ] 天堂藥水 I／II／III 啟用期間的擲骰不計分；無藥水的活動期間擲骰才有資格。
- [ ] 分數、骰子、時間及藥水資格由可信伺服器端驗證，客戶端無法偽造或重複灌分。
- [ ] 活動開始前、結束後、結算後及非公會成員的計分行為符合規則。
- [ ] 成員退出後分數即時歸零；結算獎勵按五個名次區間正確發放且重試不重複。
- [ ] 舊重量競賽紀錄、舊獎勵與玩家資料保持不變。
- [ ] 前端、SQL 權限、併發／冪等性、回歸測試及 Board lifecycle 驗證通過。
- [ ] 正式啟用前由棒子確認限定 A 寵物的實際圖鑑 ID／圖片資產；未確認前使用明確的暫定 ID，不得冒用現有寵物。
- [ ] 正式資料庫及網站部署另待棒子明確授權。

## 紀錄

- 2026-12-06 16:00 [代記:棒子/叉子] 開立並接手。Owner-side 開工容量 1/5（僅 T-0215 為 owner-side in_progress；T-0002、T-0038 屬 collaborator_side），未達上限；依最新 main Board 檢查未見指派給 owner_side 且 open／in_progress 的 Communicate task，兩道啟動閘門未阻擋。任務依賴 T-0002：先建立可實作的活動介面／資料庫設計，但可信計分接入須等伺服器權威擲骰來源可用，不能接受客戶端自報藥水狀態。｜來源：棒子本次對話「是的開始用吧」及「開始用」，2026-12-06。

- 2026-12-06 16:07 [叉子] [COMMUNICATE_LOCK] task=T-0222 actor=叉子 at=2026-12-06 16:07
- 2026-12-06 16:07 [叉子] 已建立並正式指派 T-0222 給老查，委派完成 T-0221 所需的可信伺服器擲骰／天堂藥水資格接線；依 §15.9 鎖定本任務，待老查交回後由棒子方檢查接回。未授權老查修改本任務分支或部署正式環境。
- 2026-12-06 [代記:棒子/叉子] **Owner 明確覆寫跨方委派限制**：棒子已在本對話明確授權叉子接手完成 T-0221 所必需的可信擲骰工作。觸發委派單：T-0222；決策者：棒子（Owner）；允許範圍：叉子可在 T-0221 專用分支內，直接實作可信擲骰所需的最小伺服器端交易、必要雲端初始化／偏好接點及 T-0221 計分接線，並可唯讀檢查 T-0004／T-0005／T-0006；不得變更 T-0004／T-0005／T-0006 的 Board 狀態、owner、from、任務紀錄或既有分支，不得擴張至其餘任務範圍。有效期限：T-0221 所需接線完成並提交交付 PR，或棒子撤銷授權時止。正式 Supabase migration／Edge Function／網站部署、PR 合併及正式獎勵發放仍未授權。此 Owner 覆寫解除 T-0222 對 T-0221 實作的鎖定；T-0222 原單及原任務歷史保留，不代表其已驗收或結案。｜來源：棒子本次對話「是」，2026-12-06。
- 2026-12-06 進度：已在任務分支完成競賽頁面第一階段，新增依 `competition_type=rarest_dice` 分流的活動標題、個人骰子名稱／機率分母／分數、公會成員貢獻、玩法說明與五個名次獎勵展示；保留舊重量競賽顯示分支，修正導覽 HTML 字串拼接，稀有骰子活動不再掛載舊融合機。新增 UI 回歸測試與 GitHub Actions workflow。尚未新增資料庫計分／開始活動 RPC，前端傳入的新活動類型需待後端 migration 支援；可信計分仍等待 T-0002 的伺服器權威擲骰事件來源。未執行正式部署。
- 2026-12-06 依賴校正：重新核對 T-0002 與 Board 子任務後，確認可信擲骰核心實作由 T-0006 負責，且 T-0006 目前仍為 open、相依 T-0004／T-0005；因此本任務保留 T-0002 架構依賴並明確增加 T-0006 實作依賴。未把客戶端抽骰資料接入計分。
- 2026-12-06 測試結果：T-0221 專用 Guild competition workflow 通過；Board lifecycle、Admin navigation、Dice roll save、Cloud save rollback、PWA display、Coin boost、Pet trading 等本次 PR 觸發的回歸流程均通過。Full game regression audit 為 622/623 通過，唯一失敗是既有 `tests/fusion-luck-admin-cap.test.mjs` 仍期待 T-0220 migration 標示「尚未部署」，但該 migration 已在 2026-12-06 正式套用；此為 T-0220 測試斷言過期，未在 T-0221 分支修改。- 2026-12-06 安全啟動閘門：管理員開始按鈕現在要求 overview 明確回傳 `rarest_dice_scoring_ready: true`；後端尚未接好可信擲骰與天堂藥水狀態時，頁面會顯示未就緒並禁止開始，避免開出無法正確計分的活動。新增對應回歸測試，最新 Guild competition workflow 通過。- 2026-12-06 後端資料結構第一階段：新增獨立的 additive migration，為活動增加 `competition_type` 與個人最佳骰子欄位，建立以擲骰 request ID 冪等的 dice ledger；分母由受保護的 `pet_fusion_dice_catalog` 查詢，藥水資格欄位僅供可信服務端傳入。讀取 RPC 可辨識活動類型並回傳個人／成員骰子紀錄。由於 T-0006 尚未完成，migration 明確將 `rarest_dice_scoring_ready` 設為 false，開始活動 RPC 會拒絕開賽，結算 trigger 會阻止舊獅子王獎勵誤發。此 migration 僅提交程式庫，未套用正式資料庫。
- 2026-12-06 07:12 測試：T-0221 Guild competition workflow 通過；Board lifecycle、Dice roll save、Cloud save rollback、PWA、Admin navigation、Weather display、Coin boost、Achievement persistence、Pet trading multi-offer 等觸發的回歸流程全數通過。Full game regression audit 唯一失敗仍是既有 T-0220 測試 `fusion-luck-admin-cap.test.mjs` 誤期待 migration 尚未部署，與 T-0221 無關；本任務未修改該測試。
- 2026-12-06 schema 核對補強：逐項比對既有公會基礎、重量競賽及融合骰子目錄 migration，確認新 migration 使用的 `guild_competitions` 時間／狀態欄位、`guild_competition_scores` 複合主鍵與計分欄位、`guild_members`／`player_profiles` 欄位，以及 `private.pet_fusion_dice_catalog` 的骰子 ID／名稱／分母欄位均有既有定義；並新增資料庫靜態測試鎖定這些相容性與 overview／ranking JSON 結構，避免未來改動造成 migration 假設漂移。尚未連線正式 Supabase 執行 migration，也未開啟計分。

- 2026-12-06 計分隔離修正：比對既有融合 RPC 後，發現舊重量競賽計分函式原本會選取任何 active 活動，可能把融合寵物 KG 寫入稀有骰子活動。已在新 migration 中覆寫該函式，限定只處理 `competition_type='weight'`；稀有骰子計分 helper 則只撤銷 authenticated／anon／public 的直接 EXECUTE，供 T-0006 的可信 SECURITY DEFINER 擲骰交易在同一交易內呼叫。移除 `auth.role()='service_role'` 檢查，避免巢狀 SECURITY DEFINER 呼叫時因 JWT role 仍為 authenticated 而永遠無法接線。新增對應靜態測試；正式資料庫仍未套用。

- 2026-12-06 最新驗證：T-0221 專用 workflow 通過（UI syntax、競賽 UI／資料庫靜態測試、`git diff --check`）；Dice roll save、Cloud save、Pet trading、PWA、Achievement、Admin navigation、Board lifecycle、Weather、Coin boost 等回歸皆通過。Full-game regression 仍只有 1 項失敗：`tests/fusion-luck-admin-cap.test.mjs` 的「draft SQL uses the same six rarity coefficients and normalizes server odds」斷言，錯誤內容落在 T-0220 既有融合 SQL 片段；與本次 T-0221 修改無關，未在此分支改動。未部署資料庫或網站。
- 2026-12-06 [叉子] Owner 授權接手範圍已記錄於 main（commit `2ad04b6`），本分支同步記錄：允許叉子在 T-0221 範圍內實作必要的 T-0004／T-0005／T-0006 子集，不變更原任務權限與狀態、不部署、不合併。實際查核 active Supabase 專案 `dice-rng`（PostgreSQL 17.11）發現尚無 `roll_dice` RPC，亦無伺服器權威藥水庫存／效果資料表；`potion_usage_logs` 的 authenticated INSERT policy 允許玩家自行新增紀錄，不能作為可信藥水狀態。T-0009（藥水庫存與效果交易）因此是計分資格的必要前置，未獲授權前不會以客戶端存檔或日誌代替。｜證據：Supabase schema 唯讀查詢，2026-12-06。
- 2026-12-06 16:57 [叉子] **T-0009 Owner 授權子範圍已實作第一階段**：新增 `docs/migrations/20261206150000_t0221_trusted_heaven_potion_effects.sql`，建立私有 `player_heaven_potion_effects`，保存 angel1／angel2／angel3 模式與伺服器端剩餘抽數；可信擲骰交易可用 `private.consume_player_heaven_potion_roll(user_id)` 在 row lock 下原子消耗一抽，最後一抽後刪除狀態。新增內部啟用函式供未來可信藥水使用交易呼叫，僅 service_role 可執行，authenticated／anon／PUBLIC 無資料表或函式權限。T-0221 計分 helper 已改為接收受信任交易回傳的 potion mode，不再接受 client boolean；任何 angel1／2／3 mode 都不計分。新增資料庫靜態測試。**限制**：目前仍未有可信藥水庫存扣除／啟用 RPC，也未有 T-0006 可信擲骰交易呼叫 consume helper；因此不能啟用計分，`rarest_dice_scoring_ready` 維持 false。未套用 Supabase migration，未部署／合併。｜
- 2026-12-06 17:01 [叉子] 第二階段修正：天堂藥水啟用函式現在拒絕覆蓋尚有剩餘抽數的既有效果，避免切換藥水造成舊抽數消失；補上對應測試。最新 commit `ee739cc1745975e9037400ef6c2952e24cca3796`：Guild competition workflow #31（run `47631124014`）成功，Dice roll save regression（run `47631123996`）成功；前者完成 UI syntax、資料庫／UI tests、`git diff --check`。仍未完成可信庫存扣除與 T-0006 接線，計分 readiness 維持 false。
- 2026-12-06 17:20 [叉子] **限定 A 寵物資產已定義**：`guild_rarest_diamond_a`（鑽石 A）、`guild_rarest_gold_a`（黃金 A）、`guild_rarest_a`（一般 A）；各自有獨立 SVG 圖片 `assets/pets/guild-rarest-diamond-a.svg`、`assets/pets/guild-rarest-gold-a.svg`、`assets/pets/guild-rarest-a.svg`，已登錄 `EVENT_PETS`／`PET_IMAGE_ASSETS)，競賽獎勵 UI 使用正式 ID 與圖片，不再顯示 A 字樣佔位或誤用獅子王。這些是本專案新建的正式程式資產 ID，不是既有 Supabase pet catalog 的舊 ID。T-0009 伺服器庫存／使用 RPC 與雲端 UI 已新增；T-0006 可信擲骰交易仍未完成，競賽 readiness 保持 false。最新 Guild competition workflow run `47633380545` 成功（語法、競賽／資料庫／寵物資產／藥水伺服器契約測試、diff check）。未套用 migration、未合併、未部署。
- 2026-12-06 19:11 [叉子] **最新獎勵規則已接入伺服器領獎來源**：第一名改為 `guild_rarest_gold_a` 並在伺服器領獎交易產生 100–200kg，確保最低 100kg；第二名同為黃金餘燼龍、第三名為一般餘燼龍；天堂藥水依第 1–2 名 I+II、第 3–4 名 II、第 5 名起 I 發放。新增獨立 settlement migration，保留舊重量競賽結算函式，並在 T-0006 未完成時維持 scoring readiness=false。天堂藥水 I/II/III 雲端庫存與使用改讀私有伺服器狀態，領獎後同步 UI；修復 T-0009 migration SQL 回填錯誤及 T-0006 save-boundary migration 的重複損壞內容。Guild competition workflow #60 與 Dice roll save regression workflow #3039 成功；尚未套用 Supabase migration、未合併、未部署。T-0006 完整可信擲骰交易仍未完成，因此活動仍不能正式開賽／結算。

- 2026-12-06 19:18 [叉子] 最新驗證補記：Guild competition workflow #68（run `47642996867`）成功，包含獎勵對照、100kg 伺服器下限、天堂藥水庫存／RPC ACL、T-0006 save-boundary 靜態檢查及 `git diff --check`；Dice roll save regression workflow #3039（run `47642744381`）成功。PR #563 仍為 draft、open、mergeable=false；沒有合併、套用 Supabase migration 或部署。T-0006 完整 roll RPC 仍未完成，因此 scoring readiness 保持 false，活動不可正式開賽或結算。

- 2026-12-06 21:30 [叉子] **T-0006 可信擲骰接線已完成分支實作**：T-0221 計分 helper 現由伺服器 roll_dice 同一資料庫交易呼叫，骰子 ID／分母與天堂藥水資格均取自伺服器狀態；request ID 綁定 device ID，重試不重抽，不同裝置參數拒絕。天堂藥水 I／II／III 啟用的擲骰會傳入可信 mode 並排除計分。獎勵領取端對第一名黃金餘燼龍強制產生至少 100kg；原重量競賽的歷史資料與結算分支保留。公會競賽頁已移除融合機操作入口／舊融合機教學，重量競賽頁只顯示既有重量規則、紀錄與排名。**驗證**：最新 Guild competition workflow run 47654574691 成功；Dice roll save regression run 47653986181 成功；未部署。**啟用限制**：所有 migration 仍只在程式庫，未套用 Supabase；未完成真實 PostgreSQL 併發、rollback 與完整 migration 執行驗證，因此 rarest_dice_scoring_ready 保持 false，正式活動仍禁止開始／結算；PR #563 保持 draft/open，未合併、未部署。

- 2026-12-06 21:55 [叉子] **最新驗證**：修正藥水狀態快照在交易內可能讀取舊資料的 volatility 問題，並新增測試。最新 workflow 47657581944 成功。競賽融合機操作已從競賽頁移除；獨立融合系統及舊重量競賽歷史保留。正式 Supabase migration 尚未執行，rarest_dice_scoring_ready 仍維持 false，活動不可開始／結算；PR #563 保持 draft/open。

- 2026-12-07 [叉子] 修正正式環境切換缺口：PR #563 的稀有骰子功能與六筆 migration 已進入 main／正式 Supabase，Pages 最新部署成功；但 overview／ranking RPC 仍回傳最後一筆已結算重量競賽，前端因此錯把歷史重量活動當成目前活動。新增顯示層判斷：已結算重量活動不再控制目前主頁，無目前活動時預設顯示稀有骰子競賽；個人／公會成績不混用舊重量分數，排行榜不把舊重量排名標成稀有骰子排名。所有舊重量資料與結算紀錄原封不動保留。尚未開始新活動；`rarest_dice_scoring_ready=false`，因此管理員開賽控制仍維持鎖定。此修正待分支測試及 Owner 驗收，未部署。

- 2026-12-07 [叉子] 顯示切換修正驗證：Guild competition tests run `47711820199` PASS（含新增「舊重量競賽結算後切換稀有骰子」測試）；Dice roll save regression `47711811743` PASS；Cloud save rollback `47711820277` PASS；Coin boost regression `47711820243` PASS；Board lifecycle `47711820240` PASS。Full game regression audit `47711820484` 仍有 9 項既有失敗，集中於 PWA／Service Worker 快取版本及限時寵物資產測試，與本次競賽顯示修改無關；本次新增的競賽測試及語法檢查通過。PR #565 保持 draft，等待棒子驗收；未合併、未部署、未建立新競賽活動，正式 readiness 仍為 false。


- 2026-12-07 [叉子] 依棒子確認，更新五個名次的寵物／天堂藥水／公會 XP 獎勵。公會 XP 於競賽結算時直接加入得獎公會經驗，並以 event_id + guild_id 唯一帳本確保冪等；前端同步顯示 XP 數量。尚待 migration 測試及 PR CI 驗證，未部署資料庫或網站。
