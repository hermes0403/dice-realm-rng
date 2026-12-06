import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';

const migration = await readFile(new URL('../docs/migrations/20261129160000_guild_weight_competition.sql', import.meta.url), 'utf8');
const rewardMigration = await readFile(new URL('../docs/migrations/20261129170000_guild_competition_random_reward_pet_kg.sql', import.meta.url), 'utf8');
const realtimeMigration = await readFile(new URL('../docs/migrations/20261129180000_guild_competition_realtime_scores.sql', import.meta.url), 'utf8');
const ui = await readFile(new URL('../ui/guild-competition.js', import.meta.url), 'utf8');
const rarestMigration = await readFile(new URL('../docs/migrations/20261206120000_guild_rarest_dice_competition.sql', import.meta.url), 'utf8');
const rarestRewardsMigration = await readFile(new URL('../docs/migrations/20261206190000_t0221_rarest_dice_rewards.sql', import.meta.url), 'utf8');
const t0006BoundaryMigration = await readFile(new URL('../docs/migrations/20261206180000_t0006_save_authority_boundary.sql', import.meta.url), 'utf8');

test('競賽資料表啟用 RLS，客戶端不能直接改分數或獎勵帳本', () => {
  for (const table of ['guild_competitions', 'guild_competition_scores', 'guild_competition_reward_grants']) {
    assert.match(migration, new RegExp('create table if not exists public\\.' + table));
    assert.match(migration, new RegExp('alter table public\\.' + table + ' enable row level security'));
  }
  assert.match(migration, /revoke all on table public\.guild_competitions, public\.guild_competition_scores,\s*public\.guild_competition_reward_grants from anon, authenticated/);
});

test('成員退出時原公會分數歸零，重新加入時從零開始', () => {
  assert.match(migration, /after delete on public\.guild_members/);
  assert.match(migration, /best_score = 0/);
  assert.match(migration, /is_active_member = false/);
  assert.match(migration, /on conflict \(event_id, user_id\) do update/);
  assert.match(migration, /is_active_member = true/);
});

test('目前成員會在活動排程建立時補入競賽名單', () => {
  assert.match(migration, /guild_competition_seed_members/);
  assert.match(migration, /after insert or update of status on public\.guild_competitions/);
  assert.match(migration, /from public\.guild_members m/);
});

test('讀取 RPC 驗證登入身分，私有函式固定 search_path 並限制直接執行', () => {
  for (const name of ['guild_competition_get_overview', 'guild_competition_get_ranking']) {
    assert.match(migration, new RegExp('public\\.' + name + '\\(\\)'));
    assert.match(migration, new RegExp('private\\.' + name.replace('guild_competition_', 'guild_competition_') + '\\(\\)'));
  }
  assert.match(migration, /v_uid uuid := auth\.uid\(\)/);
  assert.match(migration, /set search_path to ''/);
  assert.match(migration, /revoke all on function private\.guild_competition_get_overview\(\) from public, anon, authenticated/);
  assert.match(migration, /grant execute on function public\.guild_competition_get_overview\(\) to authenticated/);
});

test('排行榜採同分同名次，並標記我的公會與成員貢獻', () => {
  assert.match(migration, /rank\(\) over\(order by gt\.total_score desc\)/);
  assert.match(migration, /'is_my_guild',r\.id=v_my_guild_id/);
  assert.match(migration, /'my_guild_members',v_my_members/);
  assert.match(ui, /row\.is_my_guild/);
  assert.match(ui, /我的公會・成員貢獻/);
});

test('管理員可設定結束時間、開始與結算；獎勵領取有防重複機制', () => {
  assert.match(migration, /admin_start_guild_competition/);
  assert.match(migration, /admin_settle_guild_competition/);
  assert.match(migration, /guild_competition_claim_rewards/);
  assert.match(migration, /unique \(event_id, user_id, reward_key\)/);
  assert.match(migration, /claimed_at is null/);
  assert.match(migration, /toby110403@gmail\.com/);
});

test('成績只接受可信任伺服器角色，依稀有度計分並以合成 UID 防重複', () => {
  assert.match(migration, /create table if not exists public\.guild_competition_fusion_ledger/);
  assert.match(migration, /auth\.role\(\) <> 'service_role'/);
  assert.match(migration, /unique\(event_id,user_id,pet_uid\)/);
  for (const [rarity, multiplier] of [['common','1'],['rare','1.2'],['legendary','1.4'],['mythic','2'],['secret','3'],['eternal','5']]) {
    assert.match(migration, new RegExp("when '" + rarity + "' then " + multiplier.replace('.', '\\.')));
  }
  assert.match(migration, /grant execute on function public\.guild_competition_record_score\(uuid,text,text,text,text,numeric\) to service_role/);
  assert.match(migration, /revoke all on function public\.guild_competition_record_score\(uuid,text,text,text,text,numeric\) from public,anon,authenticated/);
});

test('競賽獅子王領取時沿用融合機的隨機 KG 分布', () => {
  assert.match(rewardMigration, /v_weight_roll := random\(\) \* 100/);
  for (const threshold of ['70', '90', '98', '99.5', '99.75', '99.87', '99.93', '99.955', '99.975', '99.985', '99.990', '99.993', '99.995', '99.996', '99.999', '99.9999', '99.999999']) {
    assert.ok(rewardMigration.includes('v_weight_roll < ' + threshold), '缺少 KG 區間門檻：' + threshold);
  }
  assert.match(rewardMigration, /v_pet_kg := v_weight_min \+ floor\(random\(\) \* \(v_weight_max - v_weight_min \+ 1\)\)::bigint/);
  assert.match(rewardMigration, /'kg',v_pet_kg/);
  assert.doesNotMatch(rewardMigration, /jsonb_build_object\('pet_id','lion_king_mythic','variant','golden','kg',1\)/);
  assert.doesNotMatch(rewardMigration, /'kg',1,/);
});


test('競賽分數異動以不含玩家資料的 Realtime 廣播通知前端', () => {
  assert.match(realtimeMigration, /realtime\.send/);
  assert.match(realtimeMigration, /guild_score_changed/);
  assert.match(realtimeMigration, /guild-competition-scores/);
  assert.ok(realtimeMigration.includes("'guild-competition-scores',\n      false"));
  assert.match(realtimeMigration, /after insert or update or delete on public\.guild_competition_scores/i);
  assert.doesNotMatch(realtimeMigration, /username|pet_name|user_id/);
  assert.match(realtimeMigration, /revoke all on function private\.guild_competition_broadcast_score_change/);
});


test('稀有骰子競賽以獨立類型與欄位擴充，不覆寫舊重量競賽紀錄', () => {
  assert.match(rarestMigration, /add column if not exists competition_type text not null default 'weight'/);
  assert.match(rarestMigration, /add column if not exists best_denominator bigint/);
  assert.match(rarestMigration, /create table if not exists public\.guild_competition_dice_ledger/);
  assert.match(rarestMigration, /unique \(event_id, user_id, roll_request_id\)/);
  assert.match(rarestMigration, /private\.guild_competition_get_overview\(\)/);
  assert.match(rarestMigration, /'rarest_dice_scoring_ready',false/);
});

test('稀有骰子分母只從受保護目錄讀取，計分入口只供可信 SECURITY DEFINER 呼叫', () => {
  const start = rarestMigration.indexOf('create or replace function private.guild_competition_record_dice_roll(');
  const end = rarestMigration.indexOf('$function$;', start) + '$function$;'.length;
  const recorder = rarestMigration.slice(start, end);
  assert.ok(start >= 0 && end > start, '找不到稀有骰子可信計分函式');
  assert.match(recorder, /security definer/);
  assert.match(recorder, /set search_path to ''/);
  const recorderCode = recorder.replace(/--.*$/gm, '');
  assert.doesNotMatch(recorderCode, /\bauth\.role\s*\(/);
  assert.match(recorder, /from private\.pet_fusion_dice_catalog\s+where dice_id=p_dice_id/);
  assert.match(recorder, /p_heaven_potion_mode/);
  assert.match(recorder, /if p_heaven_potion_mode is not null then[\s\S]*?reason','heaven_potion_active'/);
  assert.match(recorder, /on conflict\(event_id,user_id,roll_request_id\) do nothing/);
  assert.match(recorder, /excluded\.best_denominator>coalesce\(public\.guild_competition_scores\.best_denominator,0\)/);
  assert.match(rarestMigration, /grant execute on function private\.guild_competition_record_dice_roll\(uuid,uuid,text,text\) to service_role/);
  assert.match(rarestMigration, /revoke all on function private\.guild_competition_record_dice_roll\(uuid,uuid,text,text\) from public,anon,authenticated/);
});

test('未完成伺服器擲骰與限定寵物獎勵接線前，禁止開賽與錯誤結算', () => {
  assert.match(rarestMigration, /rarest_dice_scoring_not_ready/);
  assert.match(rarestMigration, /rarest_dice_reward_settlement_not_ready/);
  assert.match(rarestMigration, /return v_data \|\| jsonb_build_object\('rarest_dice_scoring_ready',false\)/);
});


test('稀有骰子 migration 使用既有競賽資料表與 RPC 的實際欄位', async () => {
  const foundation = await readFile(new URL('../docs/migrations/20261124221835_guild_foundation.sql', import.meta.url), 'utf8');
  assert.match(migration, /starts_at timestamptz/);
  assert.match(migration, /ends_at timestamptz/);
  assert.match(migration, /created_at timestamptz not null default now\(\)/);
  assert.match(migration, /primary key \(event_id, user_id\)/);
  assert.match(migration, /best_kg numeric/);
  assert.match(migration, /recorded_at timestamptz/);
  assert.match(foundation, /create table public\.guild_members/);
  assert.match(foundation, /guild_id uuid not null/);
  assert.match(foundation, /user_id uuid not null/);
  assert.match(foundation, /pp\.username/);
  assert.match(migration, /create table if not exists private\.pet_fusion_dice_catalog/);
  assert.match(migration, /dice_id text primary key/);
  assert.match(migration, /dice_name text not null/);
  assert.match(migration, /denominator bigint not null/);
});

test('稀有骰子讀取包裝符合舊 overview 與 ranking JSON 結構', () => {
  assert.match(rarestMigration, /v_data->'event'->>'id'/);
  assert.match(rarestMigration, /v_data->'guild'->>'id'/);
  assert.match(rarestMigration, /v_data->>'my_guild_id'/);
  assert.match(rarestMigration, /jsonb_set\(v_data,'\{personal\}'/);
  assert.match(rarestMigration, /jsonb_set\(v_data,'\{members\}'/);
  assert.match(rarestMigration, /jsonb_set\(v_data,'\{my_guild_members\}'/);
});

test('公會稀有骰子分數以個人最佳分母覆蓋，舊排行榜總分可直接加總', () => {
  assert.match(rarestMigration, /best_score=excluded\.best_score/);
  assert.match(rarestMigration, /excluded\.best_denominator>coalesce\(public\.guild_competition_scores\.best_denominator,0\)/);
  assert.match(rarestMigration, /before update of best_score on public\.guild_competition_scores/);
  assert.match(rarestMigration, /new\.best_score = 0 and old\.best_score > 0/);
  assert.match(migration, /coalesce\(sum\(s\.best_score\) filter\(where s\.is_active_member\),0\) as total_score/);
});

test('天堂藥水競賽資格只能讀取伺服器私有的剩餘抽數，不接受客戶端狀態', async () => {
  const potionMigration = await readFile(new URL('../docs/migrations/20261206150000_t0221_trusted_heaven_potion_effects.sql', import.meta.url), 'utf8');
  assert.match(potionMigration, /create table if not exists private\.player_heaven_potion_effects/);
  assert.match(potionMigration, /remaining_rolls integer not null check/);
  assert.match(potionMigration, /for update/);
  assert.match(potionMigration, /remaining_rolls=v_remaining-1/);
  assert.match(potionMigration, /on conflict\(user_id\) do nothing[\s\S]*?heaven_potion_already_active/);
  assert.match(potionMigration, /delete from private\.player_heaven_potion_effects where user_id=p_user_id/);
  assert.match(potionMigration, /revoke all on table private\.player_heaven_potion_effects from public, anon, authenticated/);
  assert.match(potionMigration, /revoke all on function private\.activate_player_heaven_potion_effect\(uuid,text,integer\) from public,anon,authenticated/);
  assert.match(potionMigration, /revoke all on function private\.consume_player_heaven_potion_roll\(uuid\) from public,anon,authenticated/);
  assert.match(potionMigration, /grant execute on function private\.consume_player_heaven_potion_roll\(uuid\) to service_role/);
  assert.match(potionMigration, /set search_path to ''/);
  assert.match(rarestMigration, /p_heaven_potion_mode text/);
  assert.match(rarestMigration, /p_heaven_potion_mode not in \('angel1','angel2','angel3'\)/);
  assert.match(rarestMigration, /guild_competition_record_dice_roll\(uuid,uuid,text,text\)/);
  assert.doesNotMatch(rarestMigration, /p_heaven_potion_active/);
});


test('稀有骰子競賽五個名次的伺服器獎勵完全符合最新規則', () => {
  assert.match(rarestRewardsMigration, /where r\.final_rank=1[\s\S]*?rarest_ember_gold_100kg/);
  assert.match(rarestRewardsMigration, /where r\.final_rank=2[\s\S]*?rarest_ember_gold/);
  assert.match(rarestRewardsMigration, /where r\.final_rank=3[\s\S]*?rarest_ember/);
  assert.match(rarestRewardsMigration, /where r\.final_rank in \(1,2,3,4\)/);
  assert.match(rarestRewardsMigration, /where r\.final_rank in \(1,2\)/);
  assert.match(rarestRewardsMigration, /where r\.final_rank>=5/);
  assert.match(rarestRewardsMigration, /on conflict\(event_id,user_id,reward_key\) do nothing/);
});

test('第一名黃金餘燼龍的 100kg 下限由伺服器領獎交易強制執行', () => {
  assert.match(rarestRewardsMigration, /rarest_ember_gold_100kg/);
  assert.match(rarestRewardsMigration, /if v_reward\.reward_key='rarest_ember_gold_100kg' then[\s\S]*?v_pet_kg := 100 \+ floor\(random\(\)\*101\)::bigint/);
  assert.match(rarestRewardsMigration, /'kg',v_pet_kg/);
  assert.doesNotMatch(rarestRewardsMigration, /p_kg|client.*kg/i);
});

test('稀有骰子活動在可信擲骰尚未完成前仍保持關閉，重量競賽沿用原結算函式', () => {
  assert.match(rarestRewardsMigration, /rarest_dice_scoring_ready boolean not null default false/);
  assert.match(rarestRewardsMigration, /if not coalesce\(v_ready,false\) then[\s\S]*?rarest_dice_scoring_not_ready/);
  assert.match(rarestRewardsMigration, /return private\.guild_competition_settle\(p_event_id\)/);
});

test('T-0006 save-boundary migration source is valid and blocks client-owned core fields', () => {
  assert.match(t0006BoundaryMigration, /create table if not exists private\.player_roll_authority/i);
  assert.match(t0006BoundaryMigration, /v_safe_patch := p_save_patch - array\[/i);
  const protectedPatch = t0006BoundaryMigration.split('v_safe_patch := p_save_patch - array[')[1]?.split(']::text[];')[0] || '';
  for (const field of ['bag', 'rolls', 'first', 'coins', 'gloves', 'potions']) {
    assert.match(protectedPatch, new RegExp(`'${field}'`));
  }
  assert.match(t0006BoundaryMigration, /coalesce\\(\\(v_current_save->'gloves'->>\\(v_safe_patch->>'equipped'\\)\\)::integer, 0\\)/i);
  assert.doesNotMatch(t0006BoundaryMigration, /then \(v_current_save->'gloves'.*?~ '\^\[0-9\]\+/is);
  assert.match(t0006BoundaryMigration, /legacy_bootstrap boolean not null default false/i);
});
