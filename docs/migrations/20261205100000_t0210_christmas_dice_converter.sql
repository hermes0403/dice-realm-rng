-- T-0210: Server-authoritative Christmas Dice Converter.
-- Five seasonal dice are deposited individually. The selected 1/2 die is consumed
-- atomically with a server-side weighted conversion and one-hour cooldown.
create schema if not exists private;

create table if not exists private.player_christmas_dice_converter_state (
  user_id uuid primary key references auth.users(id) on delete cascade,
  owned boolean not null default false,
  materials jsonb not null default '{}'::jsonb,
  cooldown_until timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
alter table private.player_christmas_dice_converter_state enable row level security;
revoke all on table private.player_christmas_dice_converter_state from public, anon, authenticated;

create or replace function public.get_christmas_dice_converter_status()
returns jsonb language plpgsql security definer set search_path to ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_item private.player_christmas_dice_converter_state%rowtype;
begin
  if v_uid is null then raise exception '請先登入雲端帳號'; end if;
  select * into v_item from private.player_christmas_dice_converter_state where user_id = v_uid;
  return jsonb_build_object(
    'owned', coalesce(v_item.owned, false),
    'materials', coalesce(v_item.materials, '{}'::jsonb),
    'cooldown_until', v_item.cooldown_until
  );
end;
$function$;

create or replace function public.deposit_christmas_dice_converter_material(
  p_die_id text, p_expected_user_id uuid
)
returns jsonb language plpgsql security definer set search_path to ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_save jsonb;
  v_bag jsonb;
  v_materials jsonb;
  v_item private.player_christmas_dice_converter_state%rowtype;
  v_slot text;
  v_count bigint;
  v_updated_at timestamptz;
begin
  if v_uid is null or p_expected_user_id is null or v_uid <> p_expected_user_id then
    raise exception '登入帳號已變更，請重新操作';
  end if;
  v_slot := case p_die_id
    when 'xmas1' then 'snowflake'
    when 'xmas2' then 'bell'
    when 'xmas3' then 'candy_cane'
    when 'xmas4' then 'christmas_tree'
    when 'xmas5' then 'reindeer'
    else null
  end;
  if v_slot is null then raise exception '這顆骰子不符合聖誕骰子轉換器配方'; end if;

  select save_data, updated_at into v_save, v_updated_at
  from public.game_saves where user_id = v_uid for update;
  if not found or v_save is null then raise exception '找不到雲端存檔，請先同步遊戲進度'; end if;

  insert into private.player_christmas_dice_converter_state(user_id)
  values (v_uid) on conflict (user_id) do nothing;
  select * into v_item from private.player_christmas_dice_converter_state
  where user_id = v_uid for update;
  if coalesce(v_item.owned, false) then raise exception '已合成聖誕骰子轉換器'; end if;

  v_materials := coalesce(v_item.materials, '{}'::jsonb);
  v_bag := case when jsonb_typeof(v_save->'bag') = 'object' then v_save->'bag' else '{}'::jsonb end;
  if v_materials ? v_slot then
    if v_materials->>v_slot = p_die_id then
      return jsonb_build_object('ok', true, 'already_deposited', true,
        'bag', v_bag, 'materials', v_materials, 'updated_at', v_updated_at);
    end if;
    raise exception '這項材料已投入';
  end if;

  v_count := case when coalesce(v_bag->>p_die_id, '') ~ '^[0-9]+$'
    then (v_bag->>p_die_id)::bigint else 0 end;
  if v_count < 1 then raise exception '背包中沒有可投入的對應骰子'; end if;
  if v_count = 1 then v_bag := v_bag - p_die_id;
  else v_bag := jsonb_set(v_bag, array[p_die_id], to_jsonb(v_count - 1), true); end if;

  update public.game_saves set save_data = jsonb_set(v_save, '{bag}', v_bag, true),
    updated_at = now() where user_id = v_uid returning updated_at into v_updated_at;
  v_materials := jsonb_set(v_materials, array[v_slot], to_jsonb(p_die_id), true);
  update private.player_christmas_dice_converter_state set materials = v_materials, updated_at = now()
  where user_id = v_uid;
  return jsonb_build_object('ok', true, 'already_deposited', false,
    'bag', v_bag, 'materials', v_materials, 'updated_at', v_updated_at);
end;
$function$;

create or replace function public.craft_christmas_dice_converter()
returns jsonb language plpgsql security definer set search_path to ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_save jsonb;
  v_item private.player_christmas_dice_converter_state%rowtype;
  v_materials jsonb;
begin
  if v_uid is null then raise exception '請先登入雲端帳號'; end if;
  select save_data into v_save from public.game_saves where user_id = v_uid for update;
  if not found or v_save is null then raise exception '找不到雲端存檔，請先同步遊戲進度'; end if;
  insert into private.player_christmas_dice_converter_state(user_id)
  values (v_uid) on conflict (user_id) do nothing;
  select * into v_item from private.player_christmas_dice_converter_state
  where user_id = v_uid for update;
  if coalesce(v_item.owned, false) then raise exception '已持有聖誕骰子轉換器'; end if;
  v_materials := coalesce(v_item.materials, '{}'::jsonb);
  if v_materials->>'snowflake' is distinct from 'xmas1'
     or v_materials->>'bell' is distinct from 'xmas2'
     or v_materials->>'candy_cane' is distinct from 'xmas3'
     or v_materials->>'christmas_tree' is distinct from 'xmas4'
     or v_materials->>'reindeer' is distinct from 'xmas5' then
    raise exception '尚未投入全部五種聖誕骰子材料';
  end if;
  update private.player_christmas_dice_converter_state set owned = true, updated_at = now()
  where user_id = v_uid;
  return jsonb_build_object('ok', true, 'owned', true, 'materials', v_materials);
end;
$function$;

create or replace function public.use_christmas_dice_converter()
returns jsonb language plpgsql security definer set search_path to ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_save jsonb;
  v_bag jsonb;
  v_item private.player_christmas_dice_converter_state%rowtype;
  v_count bigint;
  v_roll double precision;
  v_candidates text[];
  v_result_id text;
  v_result_den integer;
  v_rarity text;
  v_color text;
  v_cooldown_until timestamptz;
  v_updated_at timestamptz;
begin
  if v_uid is null then raise exception '請先登入雲端帳號'; end if;
  select save_data into v_save from public.game_saves where user_id = v_uid for update;
  if not found or v_save is null then raise exception '找不到雲端存檔，請先同步遊戲進度'; end if;
  select * into v_item from private.player_christmas_dice_converter_state
  where user_id = v_uid for update;
  if not found or not coalesce(v_item.owned, false) then raise exception '尚未合成聖誕骰子轉換器'; end if;
  if v_item.cooldown_until is not null and v_item.cooldown_until > now() then
    raise exception '聖誕骰子轉換器冷卻中';
  end if;

  v_bag := case when jsonb_typeof(v_save->'bag') = 'object' then v_save->'bag' else '{}'::jsonb end;
  v_count := case when coalesce(v_bag->>'d1', '') ~ '^[0-9]+$'
    then (v_bag->>'d1')::bigint else 0 end;
  if v_count < 1 then raise exception '背包中沒有可轉換的 1/2 骰子'; end if;

  -- Hidden tier odds: 50%, 35%, 13%, 1.7%, 0.28%, 0.02%.
  -- Outcomes within each tier are selected uniformly from the existing dice catalog.
  v_roll := random();
  if v_roll < 0.50 then
    v_candidates := array['d2','d3','d4','d5','d6']; v_rarity := 'common'; v_color := '#9ca3af';
  elsif v_roll < 0.85 then
    v_candidates := array['d7','d8','d9','d10','d11','d37','d41','d45','d46','d50','d51','d54','xmas1'];
    v_rarity := 'common'; v_color := '#9ca3af';
  elsif v_roll < 0.98 then
    v_candidates := array['d33','d12','d13','d14','d28','d38','d39','d42','d43','d47','d52','d53','d55','d56','d57','d61','xmas2'];
    v_rarity := 'rare'; v_color := '#318cff';
  elsif v_roll < 0.997 then
    v_candidates := array['d34','d36','d15','d16','d44','d48','d49','d60','d62','d63','xmas3'];
    v_rarity := 'lucky'; v_color := '#39e75f';
  elsif v_roll < 0.9998 then
    v_candidates := array['d17','d29','d40','xmas4']; v_rarity := 'Super lucky'; v_color := '#ff3030';
  else
    v_candidates := array['d35','d18']; v_rarity := 'Extremely lucky'; v_color := '#ffe600';
  end if;

  v_result_id := v_candidates[1 + floor(random() * array_length(v_candidates, 1))::integer];
  v_result_den := case v_result_id
    when 'd2' then 4 when 'd3' then 8 when 'd4' then 16 when 'd5' then 32 when 'd6' then 64
    when 'd7' then 128 when 'd8' then 256 when 'd9' then 512 when 'd10' then 1024 when 'd11' then 2048
    when 'd37' then 500 when 'd41' then 555 when 'd45' then 700 when 'd46' then 1480
    when 'd50' then 960 when 'd51' then 1780 when 'd54' then 1111 when 'xmas1' then 1237
    when 'd33' then 2560 when 'd12' then 4096 when 'd13' then 8192 when 'd14' then 16384
    when 'd28' then 2500 when 'd38' then 2308 when 'd39' then 9800 when 'd42' then 5300
    when 'd43' then 9150 when 'd47' then 7560 when 'd52' then 6223 when 'd53' then 11111
    when 'd55' then 2222 when 'd56' then 5555 when 'd57' then 8282 when 'd61' then 15222
    when 'xmas2' then 8763
    when 'd34' then 20500 when 'd36' then 60012 when 'd15' then 32768 when 'd16' then 65536
    when 'd44' then 54005 when 'd48' then 35800 when 'd49' then 70500 when 'd60' then 17100
    when 'd62' then 34321 when 'd63' then 62200 when 'xmas3' then 34817
    when 'd17' then 131072 when 'd29' then 99999 when 'd40' then 85500 when 'xmas4' then 147293
    when 'd35' then 261031 when 'd18' then 262144 else null end;
  if v_result_den is null then raise exception '轉換結果資料錯誤'; end if;

  if v_count = 1 then v_bag := v_bag - 'd1';
  else v_bag := jsonb_set(v_bag, '{d1}', to_jsonb(v_count - 1), true); end if;
  v_bag := jsonb_set(v_bag, array[v_result_id],
    to_jsonb(coalesce(nullif(v_bag->>v_result_id, '')::bigint, 0) + 1), true);

  v_cooldown_until := now() + interval '1 hour';
  update public.game_saves set save_data = jsonb_set(v_save, '{bag}', v_bag, true),
    updated_at = now() where user_id = v_uid returning updated_at into v_updated_at;
  update private.player_christmas_dice_converter_state set cooldown_until = v_cooldown_until, updated_at = now()
  where user_id = v_uid;
  return jsonb_build_object('ok', true, 'bag', v_bag, 'updated_at', v_updated_at,
    'result_id', v_result_id, 'result_den', v_result_den, 'rarity', v_rarity,
    'rarity_color', v_color, 'cooldown_until', v_cooldown_until);
end;
$function$;

revoke all on function public.get_christmas_dice_converter_status() from public, anon;
revoke all on function public.deposit_christmas_dice_converter_material(text, uuid) from public, anon;
revoke all on function public.craft_christmas_dice_converter() from public, anon;
revoke all on function public.use_christmas_dice_converter() from public, anon;
grant execute on function public.get_christmas_dice_converter_status() to authenticated;
grant execute on function public.deposit_christmas_dice_converter_material(text, uuid) to authenticated;
grant execute on function public.craft_christmas_dice_converter() to authenticated;
grant execute on function public.use_christmas_dice_converter() to authenticated;
