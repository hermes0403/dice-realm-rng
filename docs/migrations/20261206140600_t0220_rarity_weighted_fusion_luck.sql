-- T-0220: rarity-weighted fusion luck.
-- This file is a reviewed migration draft. It has NOT been applied to production.

alter table public.realm_global_boost
  drop constraint if exists realm_global_boost_fusion_luck_percent_check;

alter table public.realm_global_boost
  add constraint realm_global_boost_fusion_luck_percent_check
  check (fusion_luck_percent >= 0 and fusion_luck_percent <= 100);

CREATE OR REPLACE FUNCTION public.admin_set_realm_fusion_luck(p_fusion_luck_percent numeric, p_duration_seconds integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_row public.realm_global_boost%rowtype;
  v_now timestamptz := clock_timestamp();
begin
  if auth.uid() is null
     or lower(coalesce(auth.jwt()->>'email', '')) <> 'toby110403@gmail.com' then
    raise exception '管理員權限不足';
  end if;

  if p_fusion_luck_percent is null
     or p_fusion_luck_percent < 0
     or p_fusion_luck_percent > 100 then
    raise exception '融合運氣需介於 0 至 100%%';
  end if;

  if p_duration_seconds is null
     or p_duration_seconds < 1
     or p_duration_seconds > 604800 then
    raise exception '持續時間需介於 1 至 604800 秒';
  end if;

  update public.realm_global_boost
  set fusion_luck_percent = p_fusion_luck_percent,
      fusion_luck_starts_at = v_now,
      fusion_luck_ends_at = case
        when p_fusion_luck_percent > 0 then v_now + make_interval(secs => p_duration_seconds)
        else v_now
      end,
      fusion_luck_updated_by = left(auth.jwt()->>'email', 120)
  where singleton = true
  returning * into v_row;

  if not found then
    insert into public.realm_global_boost (
      singleton, fusion_luck_percent, fusion_luck_starts_at,
      fusion_luck_ends_at, fusion_luck_updated_by
    )
    values (
      true, p_fusion_luck_percent, v_now,
      case when p_fusion_luck_percent > 0 then v_now + make_interval(secs => p_duration_seconds) else v_now end,
      left(auth.jwt()->>'email', 120)
    )
    returning * into v_row;
  end if;

  return jsonb_build_object(
    'luck_percent', v_row.luck_percent,
    'speed_percent', v_row.speed_percent,
    'starts_at', v_row.starts_at,
    'ends_at', v_row.ends_at,
    'updated_at', v_row.updated_at,
    'fusion_luck_percent', v_row.fusion_luck_percent,
    'fusion_luck_starts_at', v_row.fusion_luck_starts_at,
    'fusion_luck_ends_at', v_row.fusion_luck_ends_at,
    'fusion_luck_updated_by', v_row.fusion_luck_updated_by
  );
end;
$function$

CREATE OR REPLACE FUNCTION private.perform_pet_fusion(p_dice_id_a text, p_dice_id_b text, p_request_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := auth.uid();
  v_save jsonb;
  v_bag jsonb;
  v_locked jsonb;
  v_pets jsonb;
  v_discovered jsonb;
  v_a record;
  v_b record;
  v_dice_id text;
  v_dice_ids text[] := array[p_dice_id_a,p_dice_id_b];
  v_count integer;
  v_locked_indexes integer[];
  v_remove_index integer;
  v_lock_key text;
  v_new_lock_key text;
  v_lock_rows jsonb;
  v_den_sum bigint;
  v_tier integer;
  v_rates jsonb;
  v_bonus numeric := 0;
  v_bonus_start timestamptz;
  v_bonus_end timestamptz;
  v_rarity_total numeric := 0;
  v_base_rate numeric;
  v_weight_factor numeric;
  v_roll numeric;
  v_cumulative numeric := 0;
  v_rarity text;
  v_pet_id text;
  v_pet_name text;
  v_pet_uid text;
  v_pet_kg bigint;
  v_weight_roll numeric;
  v_variant_roll numeric;
  v_variant text;
  v_mutation text;
  v_mutation_roll numeric;
  v_auto_sell boolean;
  v_coin_bonus bigint := 0;
  v_coins numeric;
  v_pet jsonb;
  v_pet_result jsonb;
  v_score_result jsonb;
  v_username text;
  v_dice_name text;
  v_updated_at timestamptz;
  v_result jsonb;
  v_existing_result jsonb;
  v_total_weight numeric;
begin
  if v_uid is null then
    raise exception 'authentication_required' using errcode='28000';
  end if;
  if p_request_id is null or p_dice_id_a is null or p_dice_id_b is null then
    raise exception 'invalid_pet_fusion_request' using errcode='22023';
  end if;

  select save_data into v_save
    from public.game_saves
   where user_id=v_uid
   for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;

  select result into v_existing_result
    from private.pet_fusion_transactions
   where user_id=v_uid and request_id=p_request_id;
  if found then
    return v_existing_result || jsonb_build_object('already_processed',true);
  end if;

  select * into v_a from private.pet_fusion_dice_catalog where dice_id=p_dice_id_a;
  if not found then raise exception 'unknown_fusion_dice_a' using errcode='22023'; end if;
  select * into v_b from private.pet_fusion_dice_catalog where dice_id=p_dice_id_b;
  if not found then raise exception 'unknown_fusion_dice_b' using errcode='22023'; end if;

  if greatest(v_a.denominator,v_b.denominator)::numeric / least(v_a.denominator,v_b.denominator)::numeric > 1000 then
    raise exception 'fusion_dice_ratio_exceeded' using errcode='22023';
  end if;
  v_den_sum := v_a.denominator + v_b.denominator;

  select tier into v_tier
    from public.pet_fusion_odds
   where v_den_sum>=min_den and (max_den is null or v_den_sum<=max_den)
   order by tier
   limit 1;
  if v_tier is null then raise exception 'fusion_tier_not_found' using errcode='22023'; end if;  if v_tier is null then raise exception 'fusion_tier_not_found' using errcode='22023'; end if;

  select rates into v_rates
    from public.pet_fusion_odds
   where tier=v_tier;
  if v_rates is null or jsonb_typeof(v_rates)<>'object' then
    raise exception 'fusion_odds_unavailable' using errcode='55000';
  end if;

  select fusion_luck_percent,fusion_luck_starts_at,fusion_luck_ends_at
    into v_bonus,v_bonus_start,v_bonus_end
    from public.realm_global_boost
   where singleton=true
   limit 1;
  if coalesce(v_bonus,0)>0 and v_bonus_end>clock_timestamp()
     and (v_bonus_start is null or v_bonus_start<=clock_timestamp()) then
    v_bonus := least(100,greatest(0,v_bonus));
    v_rarity_total := 0;
    foreach v_lock_key in array array['common','rare','legendary','mythic','secret','eternal'] loop
      v_base_rate := greatest(0,coalesce((v_rates->>v_lock_key)::numeric,0));
      v_weight_factor := case v_lock_key
        when 'common' then 0.01
        when 'rare' then 0.05
        when 'legendary' then 0.10
        when 'mythic' then 0.20
        when 'secret' then 0.50
        when 'eternal' then 2.00
        else 0
      end;
      v_base_rate := v_base_rate * (1 + v_bonus / 100 * v_weight_factor);
      v_rates := jsonb_set(v_rates,array[v_lock_key],to_jsonb(v_base_rate),true);
      v_rarity_total := v_rarity_total + v_base_rate;
    end loop;
    if v_rarity_total > 0 then
      foreach v_lock_key in array array['common','rare','legendary','mythic','secret','eternal'] loop
        v_base_rate := greatest(0,coalesce((v_rates->>v_lock_key)::numeric,0));
        v_rates := jsonb_set(v_rates,array[v_lock_key],to_jsonb(v_base_rate / v_rarity_total * 100),true);
      end loop;
    end if;
  end if;

  v_roll := random()*100;
  foreach v_lock_key in array array['common','rare','legendary','mythic','secret','eternal'] loop
    v_cumulative := v_cumulative+coalesce((v_rates->>v_lock_key)::numeric,0);
    if v_roll<v_cumulative then v_rarity:=v_lock_key; exit; end if;
  end loop;
  if v_rarity is null then v_rarity:='common'; end if;

  select sum(selection_weight) into v_total_weight
    from private.pet_fusion_tier_pet_catalog
   where tier=v_tier and rarity=v_rarity;
  if coalesce(v_total_weight,0)<=0 then raise exception 'fusion_pet_pool_empty' using errcode='55000'; end if;
  v_roll := random()*v_total_weight;
  select pet_id,pet_name into v_pet_id,v_pet_name
    from (
      select pet_id,pet_name,
             sum(selection_weight) over(order by pet_id) as cumulative_weight
        from private.pet_fusion_tier_pet_catalog
       where tier=v_tier and rarity=v_rarity
    ) pool
   where pool.cumulative_weight>v_roll
   order by pool.cumulative_weight
   limit 1;
  if v_pet_id is null then raise exception 'fusion_pet_selection_failed' using errcode='55000'; end if;  if v_pet_id is null then raise exception 'fusion_pet_selection_failed' using errcode='55000'; end if;

  v_weight_roll := random()*100;
  if v_weight_roll<70 then v_pet_kg:=floor(1+random()*50)::bigint;
  elsif v_weight_roll<90 then v_pet_kg:=floor(51+random()*49)::bigint;
  elsif v_weight_roll<98 then v_pet_kg:=floor(100+random()*101)::bigint;
  elsif v_weight_roll<99.5 then v_pet_kg:=floor(201+random()*300)::bigint;
  elsif v_weight_roll<99.75 then v_pet_kg:=floor(501+random()*500)::bigint;
  elsif v_weight_roll<99.87 then v_pet_kg:=floor(1001+random()*1000)::bigint;
  elsif v_weight_roll<99.93 then v_pet_kg:=floor(2001+random()*3000)::bigint;
  elsif v_weight_roll<99.955 then v_pet_kg:=floor(5001+random()*5000)::bigint;
  elsif v_weight_roll<99.975 then v_pet_kg:=floor(10001+random()*30000)::bigint;
  elsif v_weight_roll<99.985 then v_pet_kg:=floor(40001+random()*60000)::bigint;
  elsif v_weight_roll<99.990 then v_pet_kg:=floor(100001+random()*400000)::bigint;
  elsif v_weight_roll<99.993 then v_pet_kg:=floor(500001+random()*2500000)::bigint;
  elsif v_weight_roll<99.995 then v_pet_kg:=floor(3000001+random()*5000000)::bigint;
  elsif v_weight_roll<99.996 then v_pet_kg:=floor(8000001+random()*2000000)::bigint;
  elsif v_weight_roll<99.999 then v_pet_kg:=floor(10000001+random()*990000000)::bigint;
  elsif v_weight_roll<99.9999 then v_pet_kg:=floor(1000000001+random()*148597870699)::bigint;
  elsif v_weight_roll<99.999999 then v_pet_kg:=149597870700;
  else v_pet_kg:=floor(1+random()*50)::bigint;
  end if;

  v_variant_roll := random()*100;
  if v_variant_roll<0.1 then v_variant:='rainbow';
  elsif v_variant_roll<1.1 then v_variant:='diamond';
  elsif v_variant_roll<5 then v_variant:='golden';
  else v_variant:=null;
  end if;

  if v_a.weather_key is not null and v_b.weather_key is not null and v_a.weather_key=v_b.weather_key then
    v_mutation_roll:=random();
    v_mutation:=case when v_mutation_roll<0.8 then v_a.weather_key else null end;
  elsif v_a.weather_key is not null and v_b.weather_key is not null and v_a.weather_key<>v_b.weather_key then
    v_mutation_roll:=random();
    v_mutation:=case when v_mutation_roll<0.4 then v_a.weather_key when v_mutation_roll<0.8 then v_b.weather_key else null end;
  elsif coalesce(v_a.weather_key,v_b.weather_key) is not null then
    v_mutation_roll:=random();
    v_mutation:=case when v_mutation_roll<0.4 then coalesce(v_a.weather_key,v_b.weather_key) else null end;
  else
    v_mutation:=null;
  end if;

  v_pets := case when jsonb_typeof(v_save->'pets')='array' then v_save->'pets' else '[]'::jsonb end;
  if jsonb_array_length(v_pets)>=20 then
    raise exception 'pet_inventory_full' using errcode='22023';
  end if;
  v_auto_sell := coalesce((v_save->'petAutoSellRarities'->>v_rarity)='true', false) and v_rarity not in ('secret','eternal');
  v_coin_bonus := case v_rarity when 'common' then 100 when 'rare' then 1000 when 'legendary' then 10000 when 'mythic' then 50000 else 0 end;
  v_pet_uid := 'pet-'||to_char(clock_timestamp(),'YYYYMMDDHH24MISSMS')||'-'||replace(gen_random_uuid()::text,'-','');
  v_pet := jsonb_build_object(
    'uid',v_pet_uid,'id',v_pet_id,'sourceTier',v_tier,'createdAt',clock_timestamp(),
    'kg',v_pet_kg,'variant',v_variant,'mutation',v_mutation
  );

  v_bag := case when jsonb_typeof(v_save->'bag')='object' then v_save->'bag' else '{}'::jsonb end;
  v_locked := case when jsonb_typeof(v_save->'lockedDice')='array' then v_save->'lockedDice' else '[]'::jsonb end;
  -- Match normalizeLockedDice(): discard stale indexes and deduplicate locks before consumption.
  select coalesce(jsonb_agg(to_jsonb(norm.lock_key) order by norm.first_order),'[]'::jsonb)
    into v_locked
    from (
      select split_part(x.lock_key,':',1)||':'||split_part(x.lock_key,':',2) as lock_key,
             min(x.ordinality) as first_order
        from jsonb_array_elements_text(v_locked) with ordinality as x(lock_key,ordinality)
       where split_part(x.lock_key,':',2) ~ '^[0-9]+$'
         and (v_bag->>split_part(x.lock_key,':',1)) is not null
         and split_part(x.lock_key,':',2)::integer>=0
         and split_part(x.lock_key,':',2)::integer<greatest(0,floor(coalesce((v_bag->>split_part(x.lock_key,':',1))::numeric,0))::integer)
       group by split_part(x.lock_key,':',1),split_part(x.lock_key,':',2)
    ) norm;
  foreach v_dice_id in array v_dice_ids loop
    v_count := greatest(0,floor(coalesce(nullif(v_bag->>v_dice_id,'')::numeric,0))::integer);
    select coalesce(array_agg(distinct split_part(x.lock_key,':',2)::integer),array[]::integer[])
      into v_locked_indexes
      from jsonb_array_elements_text(v_locked) as x(lock_key)
     where split_part(x.lock_key,':',1)=v_dice_id
       and split_part(x.lock_key,':',2) ~ '^[0-9]+$'
       and split_part(x.lock_key,':',2)::integer>=0
       and split_part(x.lock_key,':',2)::integer<v_count;
    if v_count-cardinality(v_locked_indexes)<1 then
      raise exception 'not_enough_unlocked_dice' using errcode='22023';
    end if;
    v_remove_index:=v_count-1;
    while v_remove_index>=0 and coalesce(v_remove_index=any(v_locked_indexes),false) loop
      v_remove_index:=v_remove_index-1;
    end loop;
    select coalesce(jsonb_agg(to_jsonb(q.next_key) order by q.ordinality),'[]'::jsonb)
      into v_locked
      from (
        select case
          when x.lock_key=v_dice_id||':'||v_remove_index::text then null
          when split_part(x.lock_key,':',1)=v_dice_id
           and split_part(x.lock_key,':',2) ~ '^[0-9]+$'
           and split_part(x.lock_key,':',2)::integer>v_remove_index
            then v_dice_id||':'||(split_part(x.lock_key,':',2)::integer-1)::text
          else x.lock_key
        end as next_key,x.ordinality
        from jsonb_array_elements_text(v_locked) with ordinality as x(lock_key,ordinality)
      ) q
     where q.next_key is not null;
    if v_count-1>0 then
      v_bag:=jsonb_set(v_bag,array[v_dice_id],to_jsonb(v_count-1),true);
    else
      v_bag:=v_bag-v_dice_id;
    end if;
  end loop;

  v_discovered := case when jsonb_typeof(v_save->'petDiscovered')='object' then v_save->'petDiscovered' else '{}'::jsonb end;
  v_discovered := jsonb_set(v_discovered,array[v_pet_id],'true'::jsonb,true);
  if not v_auto_sell then v_pets:=v_pets||jsonb_build_array(v_pet); end if;
  v_coins := greatest(0,coalesce(nullif(v_save->>'coins','')::numeric,0));
  if v_auto_sell then v_coins:=v_coins+v_coin_bonus; end if;
  if v_coins>9007199254740991 then raise exception 'coin_balance_overflow' using errcode='22003'; end if;

  v_username := left(coalesce(
    (select pp.username from public.player_profiles pp where pp.user_id=v_uid),
    nullif(v_save->>'name',''),'玩家'
  ),40);
  v_dice_name := case when p_dice_id_a=p_dice_id_b then v_a.dice_name else v_a.dice_name||' + '||v_b.dice_name end;

  insert into public.pet_fusion_logs(
    user_id,username,dice_name,dice_den,pet_id,pet_name,rarity,pet_uid,pet_kg,
    pet_variant,pet_mutation,pet_source_tier,auto_sold,created_at
  ) values (
    v_uid,v_username,v_dice_name,v_den_sum,v_pet_id,v_pet_name,v_rarity,v_pet_uid,v_pet_kg,
    v_variant,v_mutation,v_tier,v_auto_sell,clock_timestamp()
  );

  v_score_result := private.guild_competition_record_score(
    v_uid,v_pet_uid,v_pet_id,v_pet_name,v_rarity,v_pet_kg
  );

  v_save := jsonb_set(v_save,'{bag}',v_bag,true);
  v_save := jsonb_set(v_save,'{lockedDice}',v_locked,true);
  v_save := jsonb_set(v_save,'{pets}',v_pets,true);
  v_save := jsonb_set(v_save,'{petDiscovered}',v_discovered,true);
  if v_auto_sell then v_save := jsonb_set(v_save,'{coins}',to_jsonb(v_coins),true); end if;

  update public.game_saves
     set save_data=v_save,updated_at=clock_timestamp()
   where user_id=v_uid
   returning updated_at into v_updated_at;

  v_pet_result := v_pet||jsonb_build_object('autoSold',v_auto_sell);
  v_result := jsonb_build_object(
    'success',true,'pet',v_pet_result,'rarity',v_rarity,'auto_sold',v_auto_sell,
    'tier',v_tier,'score',v_score_result,'save_data',v_save,'updated_at',v_updated_at
  );
  insert into private.pet_fusion_transactions(user_id,request_id,result)
  values(v_uid,p_request_id,v_result);
  return v_result;
end;
$function$
