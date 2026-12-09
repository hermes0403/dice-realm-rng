-- T-0246: private, server-authoritative per-player multiplier settings.
create table if not exists public.admin_player_multipliers (
 user_id uuid primary key references auth.users(id) on delete cascade,
 luck_percent integer not null default 0 check(luck_percent between 0 and 600),
 speed_percent integer not null default 0 check(speed_percent between 0 and 600),
 fusion_percent integer not null default 0 check(fusion_percent between 0 and 600),
 money_multiplier integer not null default 0 check(money_multiplier between 0 and 600),
 updated_by uuid references auth.users(id) on delete set null,
 updated_by_email text,
 updated_at timestamptz not null default pg_catalog.now()
);
create table if not exists public.admin_player_multiplier_audit (
 id bigint generated always as identity primary key,
 admin_user_id uuid references auth.users(id) on delete set null,
 admin_email text not null,
 target_user_id uuid references auth.users(id) on delete set null,
 target_username text not null default '玩家',
 before_settings jsonb not null,
 after_settings jsonb not null,
 created_at timestamptz not null default pg_catalog.now()
);
create index if not exists admin_player_multiplier_audit_target_created_idx on public.admin_player_multiplier_audit(target_user_id,created_at desc);
alter table public.admin_player_multipliers enable row level security;
alter table public.admin_player_multiplier_audit enable row level security;
revoke all on table public.admin_player_multipliers from public,anon,authenticated;
revoke all on table public.admin_player_multiplier_audit from public,anon,authenticated;
grant all on table public.admin_player_multipliers to service_role;
grant all on table public.admin_player_multiplier_audit to service_role;

CREATE OR REPLACE FUNCTION public.admin_set_player_multipliers(
 p_admin_user_id uuid,p_admin_email text,p_target_user_id uuid,
 p_luck_percent integer,p_speed_percent integer,p_fusion_percent integer,p_money_multiplier integer
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
declare
 v_admin_email text; v_username text; v_before jsonb; v_after jsonb; v_now timestamptz:=pg_catalog.clock_timestamp();
begin
 select pg_catalog.lower(u.email) into v_admin_email from auth.users u where u.id=p_admin_user_id;
 if v_admin_email is distinct from 'toby110403@gmail.com'
    or pg_catalog.lower(coalesce(p_admin_email,'')) is distinct from 'toby110403@gmail.com' then
  raise exception 'admin_only' using errcode='42501';
 end if;
 if p_target_user_id is null or p_luck_percent is null or p_luck_percent not between 0 and 600
    or p_speed_percent is null or p_speed_percent not between 0 and 600
    or p_fusion_percent is null or p_fusion_percent not between 0 and 600
    or p_money_multiplier is null or p_money_multiplier not between 0 and 600 then
  raise exception 'invalid_player_multipliers' using errcode='22023';
 end if;
 select coalesce(pp.username,au.raw_user_meta_data->>'username','玩家') into v_username
  from auth.users au left join public.player_profiles pp on pp.user_id=au.id where au.id=p_target_user_id;
 if not found then raise exception 'target_user_not_found' using errcode='P0002'; end if;
 select jsonb_build_object('luck_percent',m.luck_percent,'speed_percent',m.speed_percent,
  'fusion_percent',m.fusion_percent,'money_multiplier',m.money_multiplier) into v_before
  from public.admin_player_multipliers m where m.user_id=p_target_user_id for update;
 if v_before is null then v_before:=jsonb_build_object('luck_percent',0,'speed_percent',0,'fusion_percent',0,'money_multiplier',0); end if;
 v_after:=jsonb_build_object('luck_percent',p_luck_percent,'speed_percent',p_speed_percent,
  'fusion_percent',p_fusion_percent,'money_multiplier',p_money_multiplier);
 insert into public.admin_player_multipliers(user_id,luck_percent,speed_percent,fusion_percent,money_multiplier,updated_by,updated_by_email,updated_at)
 values(p_target_user_id,p_luck_percent,p_speed_percent,p_fusion_percent,p_money_multiplier,p_admin_user_id,v_admin_email,v_now)
 on conflict(user_id) do update set luck_percent=excluded.luck_percent,speed_percent=excluded.speed_percent,
  fusion_percent=excluded.fusion_percent,money_multiplier=excluded.money_multiplier,updated_by=excluded.updated_by,
  updated_by_email=excluded.updated_by_email,updated_at=excluded.updated_at;
 insert into public.admin_player_multiplier_audit(admin_user_id,admin_email,target_user_id,target_username,before_settings,after_settings,created_at)
 values(p_admin_user_id,v_admin_email,p_target_user_id,v_username,v_before,v_after,v_now);
 return jsonb_build_object('success',true,'username',v_username,'settings',v_after,'updated_at',v_now);
end;
$function$;

revoke all on function public.admin_set_player_multipliers(uuid,text,uuid,integer,integer,integer,integer) from public,anon,authenticated;
grant execute on function public.admin_set_player_multipliers(uuid,text,uuid,integer,integer,integer,integer) to service_role;

CREATE OR REPLACE FUNCTION public.get_coin_boost_status(p_user_id uuid)
 RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO ''
AS $function$
 select jsonb_build_object(
  'global',(select a.details from public.admin_actions a where a.action_type='coin_boost' and a.details->>'scope'='all'
   and a.created_at>pg_catalog.now()-interval '24 hours'
   and nullif(a.details->>'expires_at','')::timestamptz>pg_catalog.now() order by a.created_at desc limit 1),
  'personal',(select a.details from public.admin_actions a where a.action_type='coin_boost' and a.details->>'scope'='single'
   and a.details->>'target_user_id'=coalesce(auth.uid(),p_user_id)::text and a.created_at>pg_catalog.now()-interval '24 hours'
   and nullif(a.details->>'expires_at','')::timestamptz>pg_catalog.now() order by a.created_at desc limit 1),
  'player_multipliers',coalesce((select jsonb_build_object('luck_percent',m.luck_percent,'speed_percent',m.speed_percent,
   'fusion_percent',m.fusion_percent,'money_multiplier',m.money_multiplier) from public.admin_player_multipliers m
   where m.user_id=coalesce(auth.uid(),p_user_id)),jsonb_build_object('luck_percent',0,'speed_percent',0,'fusion_percent',0,'money_multiplier',0))
 );
$function$;
revoke all on function public.get_coin_boost_status(uuid) from public,anon,authenticated;
grant execute on function public.get_coin_boost_status(uuid) to service_role;

CREATE OR REPLACE FUNCTION public.roll_dice(p_request_id uuid, p_device_id text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := auth.uid();
  v_now timestamptz := clock_timestamp();
  v_local_date date := (v_now at time zone 'Asia/Taipei')::date;
  v_save jsonb;
  v_next jsonb;
  v_potions jsonb;
  v_bag jsonb;
  v_first jsonb;
  v_counts jsonb;
  v_history jsonb;
  v_best jsonb;
  v_quest jsonb;
  v_materials jsonb;
  v_pet_daily jsonb;
  v_weather_types text[] := array['sunny']::text[];
  v_weather_type text := 'sunny';
  v_weather_until timestamptz;
  v_minute bigint;
  v_day_start bigint;
  v_m bigint;
  v_stamp timestamptz;
  v_roll numeric;
  v_state_type text;
  v_state_type_2 text;
  v_glove_id text;
  v_glove_luck numeric := 0;
  v_pet_luck numeric := 0;
  v_mutation numeric;
  v_pet_rarity text;
  v_pet record;
  v_equipped text[];
  v_global_luck numeric := 0;
  v_luck_potion_id text;
  v_luck_potion_bonus numeric := 0;
  v_money_potion_id text;
  v_money_potion_multiplier numeric := 1;
  v_coin_boost numeric := 1;
  v_coin_multiplier numeric := 1;
  v_admin_luck numeric := 0;
  v_admin_money_multiplier numeric := 0;
  v_heaven_mode text;
  v_heaven2 boolean := false;
  v_high_luck boolean := false;
  v_luck numeric := 0;
  v_effective_luck numeric := 0;
  v_tenth boolean := false;
  v_rolls bigint;
  v_roll_count bigint;
  v_bag_count bigint;
  v_capacity integer;
  v_entries jsonb := '[]'::jsonb;
  v_middle_ids text[] := array[
    'd13','d14','d15','d16','d29','d17','d18','d73','d19','d67','d74','d72',
    'd30','d20','d21','d22','d58','d65','d69','d71','d23','d25','d75','d26',
    'd31','d68','d66','d76','d24','d77','d27','d59','d32','d78','d70','d79','d80','d81'
  ];
  v_fixed_id text;
  v_error_percent numeric;
  v_fixed_percent numeric;
  v_remaining numeric;
  v_target_id text;
  v_target_index integer;
  v_low numeric := 0;
  v_high numeric := 1;
  v_ratio numeric;
  v_factor numeric;
  v_total_factor numeric;
  v_target_factor numeric;
  v_allocated numeric;
  v_middle_count integer;
  v_index integer;
  v_index2 integer;
  v_weather_threshold bigint;
  v_weather_reserve integer;
  v_base_total numeric;
  v_donor_total numeric;
  v_weight_total bigint := 0;
  v_draw bigint;
  v_cumulative bigint := 0;
  v_scaled bigint;
  v_dice_id text;
  v_dice_name text;
  v_den bigint;
  v_weather_key text;
  v_glitch_bonus boolean;
  v_is_new boolean;
  v_auto_sold boolean := false;
  v_auto_collected boolean := false;
  v_auto_weather boolean := false;
  v_gift_coin_won boolean := false;
  v_dumpling_reward boolean := false;
  v_pet_skill_reward numeric := 0;
  v_pet_skill_base numeric := 0;
  v_s4_daily numeric := 0;
  v_s5_daily numeric := 0;
  v_pet_s4 boolean := false;
  v_pet_s5 boolean := false;
  v_pet_s6 boolean := false;
  v_pet_m1 boolean := false;
  v_charge integer := 0;
  v_charge_bonus integer := 0;
  v_money_remainder numeric := 0;
  v_sale_income bigint := 0;
  v_coins bigint := 0;
  v_gift_coins bigint := 0;
  v_unique integer := 0;
  v_updated timestamptz := v_now;
  v_result jsonb;
  v_existing jsonb;
  v_existing_device text;
  v_weather_bonus numeric;
  v_potion_multiplier numeric;
  v_item record;
  v_profile_name text;
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  if p_request_id is null then raise exception 'roll_request_id_required' using errcode='22023'; end if;
  select save_data, updated_at into v_save, v_updated from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;

  select result,device_id into v_existing,v_existing_device
    from private.player_roll_requests
   where user_id=v_uid and request_id=p_request_id;
  if found then
    if v_existing_device is distinct from p_device_id then
      raise exception 'roll_request_parameter_mismatch' using errcode='22023';
    end if;
    return v_existing || jsonb_build_object('duplicate',true,'save_data',v_save,'updated_at',v_updated);
  end if;

  -- Refresh transaction time only after the save row is locked and duplicate retries have returned.
  v_now := clock_timestamp();
  v_local_date := (v_now at time zone 'Asia/Taipei')::date;
  v_updated := v_now;

  if p_device_id is null or length(p_device_id)<8 or length(p_device_id)>128 then
    raise exception 'device_lock_required' using errcode='42501';
  end if;
  perform 1 from public.account_device_locks
   where user_id=v_uid and device_id=p_device_id
     and heartbeat_at>clock_timestamp()-interval '45 seconds'
   for key share;
  if not found then raise exception 'device_lock_expired' using errcode='42501'; end if;

  if not exists(select 1 from private.player_roll_authority where user_id=v_uid) then
    insert into private.player_roll_authority(user_id,legacy_bootstrap) values(v_uid,true)
    on conflict(user_id) do nothing;
  end if;

  select coalesce(nullif(v_save->>'bagCapacity','')::integer,35) into v_capacity;
  v_capacity := greatest(1,least(200,v_capacity));
  select coalesce(sum(greatest(0,coalesce(nullif(value,'')::bigint,0))),0)
    into v_bag_count from jsonb_each_text(coalesce(v_save->'bag','{}'::jsonb));
  if v_bag_count>=v_capacity then raise exception 'bag_full' using errcode='55000'; end if;

  -- Authoritative weather: player override, then shared override, then deterministic world cycle.
  select weather_type,ends_at into v_state_type,v_weather_until
    from public.player_weather_overrides
   where user_id=v_uid and ends_at>v_now;
  if found then
    v_weather_type := v_state_type;
    v_weather_types := array[v_state_type];
  else
    select weather_type,weather_type_2,ends_at into v_state_type,v_state_type_2,v_weather_until
      from public.realm_weather_state where singleton=true;
    if found and v_weather_until>v_now
       and (v_state_type<>'sunny' or coalesce(v_state_type_2,'sunny')<>'sunny') then
      v_weather_type := v_state_type;
      v_weather_types := array[v_state_type];
      if v_state_type_2 is not null and v_state_type_2<>v_state_type then
        v_weather_types := array_append(v_weather_types,v_state_type_2);
      end if;
    else
      v_minute := floor(extract(epoch from v_now)/60)::bigint;
      v_day_start := floor(v_minute::numeric/1440)::bigint*1440-5;
      v_weather_type := 'sunny';
      v_weather_until := null;
      for v_m in v_day_start..v_minute loop
        v_stamp := to_timestamp(v_m*60);
        if v_weather_type<>'sunny' and v_stamp<v_weather_until then continue; end if;
        v_weather_type := 'sunny';
        v_weather_until := null;
        v_roll := private.roll_weather_minute(v_m);
        if v_roll<0.08 then
          v_weather_type := 'rain'; v_weather_until := v_stamp+interval '5 minutes';
        elsif v_roll<0.14 then
          v_weather_type := 'snow'; v_weather_until := v_stamp+interval '5 minutes';
        elsif v_roll<0.18 then
          v_weather_type := 'thunder'; v_weather_until := v_stamp+interval '5 minutes';
        end if;
      end loop;
      if v_weather_type<>'sunny' and v_now>=v_weather_until then v_weather_type:='sunny'; end if;
      v_weather_types := array[v_weather_type];
    end if;
  end if;

  select coalesce(luck_percent,0) into v_global_luck
    from public.realm_global_boost
   where singleton=true and starts_at<=v_now and ends_at>v_now;

  select coalesce(m.luck_percent,0),coalesce(m.money_multiplier,0)
    into v_admin_luck,v_admin_money_multiplier
    from public.admin_player_multipliers m where m.user_id=v_uid;
  if not found then v_admin_luck:=0; v_admin_money_multiplier:=0; end if;

  v_glove_id := coalesce(v_save->>'equipped','g0');
  v_glove_luck := case v_glove_id
    when 'g1' then 10 when 'g2' then 15 when 'g3' then 20 when 'g4' then 22
    when 'g5' then 26 when 'g6' then 33 when 'g8' then 35 when 'g9' then 38
    else 0 end;

  select luck_potion_id into v_luck_potion_id
    from private.player_timed_potion_effects
   where user_id=v_uid and luck_expires_at>v_now;
  v_luck_potion_bonus := case v_luck_potion_id when 'luck1' then 10 when 'luck2' then 20 when 'luck3' then 33 else 0 end;

  select money_potion_id into v_money_potion_id
    from private.player_timed_potion_effects
   where user_id=v_uid and money_expires_at>v_now;
  v_money_potion_multiplier := case v_money_potion_id when 'money1' then 2.5 when 'money2' then 5 else 1 end;

  select greatest(
    coalesce((select nullif(a.details->>'multiplier','')::numeric
      from public.admin_actions a where a.action_type='coin_boost' and a.details->>'scope'='all'
        and a.created_at>v_now-interval '24 hours'
        and nullif(a.details->>'expires_at','')::timestamptz>v_now
      order by a.created_at desc limit 1),1),
    coalesce((select nullif(a.details->>'multiplier','')::numeric
      from public.admin_actions a where a.action_type='coin_boost' and a.details->>'scope'='single'
        and a.details->>'target_user_id'=v_uid::text
        and a.created_at>v_now-interval '24 hours'
        and nullif(a.details->>'expires_at','')::timestamptz>v_now
      order by a.created_at desc limit 1),1)
    ,case when v_admin_money_multiplier>0 then v_admin_money_multiplier else 1 end
  ) into v_coin_boost;
  v_coin_multiplier := greatest(1,least(5000,v_coin_boost*v_money_potion_multiplier));

  v_equipped := array(select jsonb_array_elements_text(coalesce(v_save->'equippedPetUids','[]'::jsonb)));
  for v_pet in
    select p.value as pet
      from jsonb_array_elements(coalesce(v_save->'pets','[]'::jsonb)) p(value)
     where p.value->>'uid'=any(v_equipped)
  loop
    v_pet_rarity := case
      when v_pet.pet->>'id' like 'eternal_%' then 'eternal'
      when v_pet.pet->>'id' in ('christmas_snowball_rabbit','christmas_penguin') then 'common'
      when v_pet.pet->>'id'='christmas_snowman' then 'rare'
      when v_pet.pet->>'id'='christmas_sleigh_reindeer' then 'legendary'
      when v_pet.pet->>'id'='christmas_candy_cane_elf' then 'mythic'
      when v_pet.pet->>'id' in ('christmas_reindeer_king','guild_rarest_gold_a','guild_rarest_diamond_a','guild_rarest_a') then 'secret'
      when v_pet.pet->>'id' like 'c%' then 'common'
      when v_pet.pet->>'id' like 'r%' then 'rare'
      when v_pet.pet->>'id' like 'l%' then 'legendary'
      when v_pet.pet->>'id' like 'm%' then 'mythic'
      when v_pet.pet->>'id' like 's%' then 'secret'
      when v_pet.pet->>'id' in ('dumpling_mythic','lion_king_mythic') then 'mythic'
      else null end;
    if v_pet_rarity is not null then
      v_mutation := case v_pet.pet->>'mutation'
        when 'rain' then 1.2 when 'snow' then 1.3 when 'thunder' then 1.4
        when 'crystal' then 1.7 when 'hell' then 2 else 1 end;
      if v_pet_rarity='eternal' then v_mutation:=1;
      else v_mutation:=v_mutation*private.pet_weight_skill_multiplier(coalesce(nullif(v_pet.pet->>'kg','')::numeric,1)); end if;
      v_pet_luck := v_pet_luck + (case v_pet_rarity
        when 'common' then 1 when 'rare' then 1 when 'legendary' then 2
        when 'mythic' then 3 when 'secret' then 7 when 'eternal' then 35 else 0 end)*v_mutation;
    end if;
    if v_pet.pet->>'id'='s4' then v_pet_s4:=true; end if;
    if v_pet.pet->>'id'='s5' then v_pet_s5:=true; end if;
    if v_pet.pet->>'id'='s6' then v_pet_s6:=true; end if;
    if v_pet.pet->>'id'='m1' then v_pet_m1:=true; end if;
  end loop;

  select coalesce(remaining_rolls,0),potion_id into v_charge,v_heaven_mode
    from private.player_heaven_potion_effects where user_id=v_uid for update;
  v_charge:=coalesce(v_charge,0);
  if v_charge<1 then v_heaven_mode:=null; v_charge:=0; end if;
  -- Consume one Heaven Potion charge in the same transaction as the roll result.
  if v_heaven_mode is not null then
    if v_charge<=1 then
      delete from private.player_heaven_potion_effects where user_id=v_uid;
    else
      update private.player_heaven_potion_effects set remaining_rolls=v_charge-1,updated_at=v_now
       where user_id=v_uid;
    end if;
  end if;
  v_heaven2 := v_heaven_mode in ('angel2','angel3');
  select greatest(coalesce(nullif(v_save->>'rolls','')::bigint,0),coalesce(total_rolls,0))+1
    into v_rolls from public.player_profiles where user_id=v_uid;
  if v_rolls is null then v_rolls:=greatest(0,coalesce(nullif(v_save->>'rolls','')::bigint,0))+1; end if;
  v_tenth := mod(v_rolls,10)=0;
  v_charge_bonus := case when coalesce(nullif(v_save->>'petSkillLuckCharges','')::integer,0)>0
    then case when coalesce(nullif(v_save->>'petSkillLuckBonus','')::integer,0)>0 then nullif(v_save->>'petSkillLuckBonus','')::integer else 100 end else 0 end;
  v_luck := least(600,v_glove_luck+v_luck_potion_bonus+v_pet_luck+v_global_luck+v_charge_bonus+v_admin_luck);
  v_high_luck := v_luck>100;
  v_effective_luck := least(600,v_luck+case when v_tenth then 100 else 0 end);

  if v_heaven_mode is not null then
    v_fixed_id := case when v_heaven2 then (case when v_high_luck then 'd15' else 'd14' end)
                       else (case when v_high_luck then 'd13' else 'd12' end) end;
    v_fixed_percent := case when v_heaven2 then (case when v_high_luck then 17 else 15 end)
                            else (case when v_high_luck then 19 else 20 end) end;
    v_error_percent := case when v_heaven2 then 0.07 else 0.005 end;
    v_target_id := case when v_heaven2 then 'd23' else 'd21' end;
    select array_agg(x.id order by x.ordinality) into v_middle_ids
      from unnest(v_middle_ids) with ordinality x(id,ordinality)
      join private.pet_fusion_dice_catalog c on c.dice_id=x.id
     where x.id<>v_fixed_id and (not v_heaven2 or c.denominator>=16384);
    v_middle_count := coalesce(array_length(v_middle_ids,1),0);
    v_remaining := 100-v_fixed_percent-v_error_percent;
    v_target_index := array_position(v_middle_ids,v_target_id);
    if v_middle_count<1 or v_target_index is null then raise exception 'heaven_dice_catalog_incomplete' using errcode='55000'; end if;
    for v_index in 1..48 loop
      v_ratio := (v_low+v_high)/2;
      v_factor := 1;
      v_total_factor := 0;
      v_target_factor := 0;
      for v_index2 in 1..v_middle_count loop
        v_total_factor := v_total_factor+v_factor;
        if v_index2=v_target_index then v_target_factor:=v_factor; end if;
        v_factor := v_factor*v_ratio;
      end loop;
      if v_remaining*v_target_factor/v_total_factor<1.5 then v_low:=v_ratio; else v_high:=v_ratio; end if;
    end loop;
    v_ratio := (v_low+v_high)/2;
    v_factor := 1;
    v_total_factor := 0;
    for v_index2 in 1..v_middle_count loop
      v_total_factor := v_total_factor+v_factor;
      v_factor := v_factor*v_ratio;
    end loop;
    v_entries := jsonb_build_array(
      jsonb_build_object('id',v_fixed_id,'weight',v_fixed_percent),
      jsonb_build_object('id','d64','weight',v_error_percent)
    );
    v_factor := 1;
    v_allocated := 0;
    for v_index2 in 1..v_middle_count loop
      select denominator into v_den from private.pet_fusion_dice_catalog where dice_id=v_middle_ids[v_index2];
      v_roll := case when v_index2=v_middle_count then v_remaining-v_allocated
        else v_remaining*v_factor/v_total_factor end;
      v_allocated := v_allocated+v_roll;
      v_entries := v_entries || jsonb_build_array(jsonb_build_object('id',v_middle_ids[v_index2],'weight',v_roll));
      v_factor := v_factor*v_ratio;
    end loop;

    select coalesce(jsonb_agg(jsonb_build_object('id',e.value->>'id','weight',
      (e.value->>'weight')::numeric *
      case
        when c.denominator >= case v_heaven_mode when 'angel1' then 10000 when 'angel2' then 70000 else 150000 end
        then case v_heaven_mode when 'angel1' then 251 when 'angel2' then 501 else 701 end
        else 1 end *
      (1+
        (case when 'hell'=any(v_weather_types) then case when v_heaven2 then 5 else 4.5 end else 0 end
        +case when 'glitch'=any(v_weather_types) then case when v_heaven2 then 7 else 6 end else 0 end)/100
      )) order by e.ordinality),'[]'::jsonb)
      into v_entries
      from jsonb_array_elements(v_entries) with ordinality e(value,ordinality)
      join private.pet_fusion_dice_catalog c on c.dice_id=e.value->>'id';
    select sum((e.value->>'weight')::numeric) into v_base_total from jsonb_array_elements(v_entries) e(value);
    select coalesce(jsonb_agg(jsonb_build_object('id',e.value->>'id','weight',(e.value->>'weight')::numeric/v_base_total*100)
      order by e.ordinality),'[]'::jsonb) into v_entries
      from jsonb_array_elements(v_entries) with ordinality e(value,ordinality);
    v_weather_threshold := case when v_heaven2 then 16384 else 2049 end;
  else
    select coalesce(jsonb_agg(jsonb_build_object('id',c.dice_id,'weight',
      (1/(greatest(2,c.denominator)::numeric/(1+
        case when c.denominator between 1000000 and 100000000 then
          (case when 'hell'=any(v_weather_types) then 4 else 0 end+
           case when 'glitch'=any(v_weather_types) then 5 else 0 end)/100
        else 0 end
      ))) *
      case when c.denominator>1024 then 1+v_effective_luck/100 else 1 end *
      case when 'glitch'=any(v_weather_types) and c.glitch_bonus then 10 else 1 end
    ) order by c.denominator,c.dice_id),'[]'::jsonb)
      into v_entries
      from private.pet_fusion_dice_catalog c
     where (c.weather_key is null or c.weather_key=any(v_weather_types))
       and not (c.dice_id in ('d33','d34','d35','d36')
         and (v_now at time zone 'Asia/Taipei')::date>=date '2026-11-01');
    v_weather_threshold := 2049;
  end if;

  -- Mirror addWeatherDiceOdds: normalize the base pool, reserve one percentage
  -- point per active weather die, redistribute from entries above 10%, then append them.
  select count(*) into v_weather_reserve
    from private.pet_fusion_dice_catalog c
   where c.weather_key=any(v_weather_types) and c.denominator>=v_weather_threshold;
  select sum((e.value->>'weight')::numeric),
         sum((e.value->>'weight')::numeric) filter(where (e.value->>'weight')::numeric>10)
    into v_base_total,v_donor_total from jsonb_array_elements(v_entries) e(value);
  if v_weather_reserve>0 and coalesce(v_donor_total,0)>v_weather_reserve and coalesce(v_base_total,0)>0 then
    select coalesce(jsonb_agg(jsonb_build_object('id',b.id,'weight',
      case when b.weight>10 then b.weight/v_base_total*100-v_weather_reserve*(b.weight/v_donor_total)
           else b.weight/v_base_total*100 end) order by b.ordinality),'[]'::jsonb)
      into v_entries
      from (
        select e.value->>'id' id,(e.value->>'weight')::numeric weight,e.ordinality
          from jsonb_array_elements(v_entries) with ordinality e(value,ordinality)
      ) b;
    for v_item in
      select dice_id from private.pet_fusion_dice_catalog
       where weather_key=any(v_weather_types) and denominator>=v_weather_threshold
       order by denominator,dice_id
    loop
      v_entries := v_entries || jsonb_build_array(jsonb_build_object('id',v_item.dice_id,'weight',1));
    end loop;
  end if;

  select sum(greatest(1,floor((e.value->>'weight')::numeric*1000000000000)::bigint))
    into v_weight_total from jsonb_array_elements(v_entries) e(value);
  if coalesce(v_weight_total,0)<=0 then raise exception 'dice_weight_pool_empty' using errcode='55000'; end if;
  v_draw := private.roll_random_below(v_weight_total);
  for v_item in
    select e.value->>'id' id,greatest(1,floor((e.value->>'weight')::numeric*1000000000000)::bigint) weight
      from jsonb_array_elements(v_entries) with ordinality e(value,ordinality)
     order by e.ordinality
  loop
    v_cumulative := v_cumulative+v_item.weight;
    if v_draw<v_cumulative then v_dice_id:=v_item.id; exit; end if;
  end loop;

  select dice_name,denominator,weather_key,glitch_bonus
    into v_dice_name,v_den,v_weather_key,v_glitch_bonus
    from private.pet_fusion_dice_catalog where dice_id=v_dice_id;
  if not found then raise exception 'dice_catalog_result_missing' using errcode='55000'; end if;

  v_bag := coalesce(v_save->'bag','{}'::jsonb);
  v_first := coalesce(v_save->'first','{}'::jsonb);
  v_counts := coalesce(v_save->'rollCounts','{}'::jsonb);
  v_history := case when jsonb_typeof(v_save->'rollHistory')='array' then v_save->'rollHistory' else '[]'::jsonb end;
  v_best := coalesce(v_save->'best','{}'::jsonb);
  v_potions := coalesce(v_save->'potions','{}'::jsonb);
  v_materials := case when jsonb_typeof(v_potions->'materials')='object' then v_potions->'materials' else '{}'::jsonb end;
  v_quest := coalesce(v_save->'quest','{}'::jsonb);
  v_coins := greatest(0,coalesce(nullif(v_save->>'coins','')::bigint,0));
  v_gift_coins := greatest(0,coalesce(nullif(v_save->>'giftCoins','')::bigint,0));
  v_money_remainder := greatest(0,coalesce(nullif(v_save->>'moneyPotionRemainder','')::numeric,0));
  v_is_new := not (v_first ? v_dice_id) and coalesce(nullif(v_bag->>v_dice_id,'')::integer,0)<=0;

  -- Auto-collect potion ingredients is a preference, but the dice and resulting
  -- material are still decided and written by the server.
  if coalesce((v_potions->>'autoAdd')::boolean,false)
     and jsonb_typeof(v_potions->'autoAddPotions')='array'
     and (select sum(greatest(0,coalesce(nullif(value,'')::integer,0))) from jsonb_each_text(v_materials))<4
     and exists (
       select 1 from jsonb_array_elements_text(v_potions->'autoAddPotions') p(id)
        where (p.id='luck1' and v_dice_id='d5')
           or (p.id='luck2' and v_dice_id in ('d7','d9'))
           or (p.id='luck3' and v_dice_id in ('d11','d14'))
           or (p.id='speed1' and v_dice_id='d7')
           or (p.id='speed2' and v_dice_id in ('d9','d8'))
           or (p.id='money1' and v_dice_id in ('d8','d10'))
           or (p.id='money2' and v_dice_id in ('d11','d14'))
           or (p.id='angel1' and v_dice_id in ('d16','d17'))
           or (p.id='angel2' and v_dice_id='d18')
           or (p.id='angel3' and v_dice_id in ('d29','d19'))
     ) then
    v_auto_collected:=true;
    v_materials:=jsonb_set(v_materials,array[v_dice_id],
      to_jsonb(coalesce(nullif(v_materials->>v_dice_id,'')::integer,0)+1),true);
  end if;

  v_auto_sold := not v_auto_collected and not v_auto_weather
    and v_dice_id=any(array['d1','d2','d3','d4','d5','d6','d7','d8','d9','d10','d11','d28','d12','d13','d14','d15','d16','d29','xmas1','xmas2','xmas3','xmas4'])
    and v_dice_id not in ('d33','d34','d35','d36')
    and exists(select 1 from jsonb_array_elements_text(coalesce(v_save->'autoDeleteDice','[]'::jsonb)) x(id) where x.id=v_dice_id);

  v_auto_weather := v_weather_key is not null
    and coalesce((v_save->>'autoDepositWeatherEnabled')::boolean,false)
    and exists(select 1 from jsonb_array_elements_text(coalesce(v_save->'autoDepositDice','[]'::jsonb)) x(id) where x.id=v_dice_id);

  if not v_auto_sold and not v_auto_collected then
    v_bag:=jsonb_set(v_bag,array[v_dice_id],to_jsonb(coalesce(nullif(v_bag->>v_dice_id,'')::integer,0)+1),true);
  end if;

  v_roll_count:=coalesce(nullif(v_counts->>v_dice_id,'')::bigint,0)+1;
  v_counts:=jsonb_set(v_counts,array[v_dice_id],to_jsonb(v_roll_count),true);
  if not (v_first ? v_dice_id) then v_first:=jsonb_set(v_first,array[v_dice_id],to_jsonb(v_now),true); end if;
  if coalesce(nullif(v_best->>'den','')::bigint,0)<v_den then
    v_best:=jsonb_build_object('id',v_dice_id,'den',v_den,'time',v_now);
  end if;

  v_history:=jsonb_build_array(jsonb_build_object(
    'diceId',v_dice_id,'name',v_dice_name,'icon','','den',v_den,'color',
    case when v_den<=1000 then '#63c9ff' when v_den<=100000 then '#65e6b2'
         when v_den<=1000000 then '#b99aff' when v_den<10000000 then '#ff829d' else '#ffd166' end,
    'time',v_now,'disposition',case when v_auto_collected then 'material' when v_auto_sold then 'sold'
      when v_auto_weather then 'weather' else 'bag' end
  )) || v_history;
  select coalesce(jsonb_agg(value),'[]'::jsonb) into v_history
    from (select value from jsonb_array_elements(v_history) with ordinality q(value,ord) where ord<=10 order by ord) limited;

  v_quest:=jsonb_set(v_quest,'{rolls}',to_jsonb(coalesce(nullif(v_quest->>'rolls','')::bigint,0)+1),true);
  if v_den>=2048 then v_quest:=jsonb_set(v_quest,'{rare}',to_jsonb(coalesce(nullif(v_quest->>'rare','')::bigint,0)+1),true); end if;

  if v_auto_sold then
    v_sale_income:=floor(greatest(1,v_coin_multiplier)+v_money_remainder)::bigint;
    v_money_remainder:=greatest(1,v_coin_multiplier)+v_money_remainder-v_sale_income;
    v_coins:=v_coins+v_sale_income;
    v_quest:=jsonb_set(v_quest,'{coinsEarned}',to_jsonb(coalesce(nullif(v_quest->>'coinsEarned','')::bigint,0)+v_sale_income),true);
  end if;

  if private.roll_random_below(10000)<200 then v_gift_coin_won:=true; v_gift_coins:=v_gift_coins+1; end if;
  if 'dumpling'=any(v_weather_types) and v_den=32000 and not coalesce((v_save->>'dumplingWeatherRewardClaimed')::boolean,false) then
    v_dumpling_reward:=true;
  end if;

  v_pet_daily:=coalesce(v_save->'petSkillDaily','{}'::jsonb);
  if v_pet_daily->>'date' is distinct from v_local_date::text then
    v_pet_daily:=jsonb_build_object('date',v_local_date,'s4',0,'s5',0);
  end if;
  v_s4_daily:=least(100000000,greatest(0,coalesce(nullif(v_pet_daily->>'s4','')::numeric,0)));
  v_s5_daily:=least(100000000,greatest(0,coalesce(nullif(v_pet_daily->>'s5','')::numeric,0)));
  if v_pet_s4 and v_den>=10000 and v_s4_daily<100000000 then
    v_pet_skill_base:=least(1000000,100000000-v_s4_daily);
    v_s4_daily:=v_s4_daily+v_pet_skill_base;
    v_pet_skill_reward:=v_pet_skill_reward+v_pet_skill_base;
    if v_s4_daily<100000000 and private.roll_random_below(1000)<100 then
      v_pet_skill_base:=least(1000000,100000000-v_s4_daily);
      v_s4_daily:=v_s4_daily+v_pet_skill_base;
      v_pet_skill_reward:=v_pet_skill_reward+v_pet_skill_base;
    end if;
  end if;
  if v_pet_s5 and v_s5_daily<100000000 and private.roll_random_below(10000)<100 then
    v_pet_skill_base:=least(500000,100000000-v_s5_daily);
    v_s5_daily:=v_s5_daily+v_pet_skill_base;
    v_pet_skill_reward:=v_pet_skill_reward+v_pet_skill_base;
  end if;
  v_pet_daily:=jsonb_build_object('date',v_local_date,'s4',v_s4_daily,'s5',v_s5_daily);
  if v_pet_skill_reward>0 then
    v_pet_skill_reward:=floor(v_pet_skill_reward*v_coin_multiplier);
    v_coins:=v_coins+v_pet_skill_reward;
    v_quest:=jsonb_set(v_quest,'{coinsEarned}',to_jsonb(coalesce(nullif(v_quest->>'coinsEarned','')::bigint,0)+v_pet_skill_reward),true);
  end if;

  v_charge:=greatest(0,coalesce(nullif(v_save->>'petSkillLuckCharges','')::integer,0));
  v_charge_bonus:=greatest(0,coalesce(nullif(v_save->>'petSkillLuckBonus','')::integer,0));
  if v_charge>0 then
    v_charge:=v_charge-1;
    if v_charge=0 then v_charge_bonus:=0; end if;
  end if;
  if mod(v_rolls,1000)=0 then
    if v_pet_s6 then v_charge:=1; v_charge_bonus:=500;
    elsif v_pet_m1 then v_charge:=1; v_charge_bonus:=100; end if;
  end if;

  v_next:=v_save;
  v_next:=jsonb_set(v_next,'{rolls}',to_jsonb(v_rolls),true);
  v_next:=jsonb_set(v_next,'{bag}',v_bag,true);
  v_next:=jsonb_set(v_next,'{first}',v_first,true);
  v_next:=jsonb_set(v_next,'{rollCounts}',v_counts,true);
  v_next:=jsonb_set(v_next,'{rollHistory}',v_history,true);
  v_next:=jsonb_set(v_next,'{best}',v_best,true);
  v_next:=jsonb_set(v_next,'{quest}',v_quest,true);
  v_next:=jsonb_set(v_next,'{coins}',to_jsonb(v_coins),true);
  v_next:=jsonb_set(v_next,'{autoSold}',to_jsonb(coalesce(nullif(v_save->>'autoSold','')::bigint,0)+case when v_auto_sold then 1 else 0 end),true);
  v_next:=jsonb_set(v_next,'{moneyPotionRemainder}',to_jsonb(v_money_remainder),true);
  v_next:=jsonb_set(v_next,'{giftCoins}',to_jsonb(v_gift_coins),true);
  v_next:=jsonb_set(v_next,'{petSkillDaily}',v_pet_daily,true);
  v_next:=jsonb_set(v_next,'{petSkillLuckCharges}',to_jsonb(v_charge),true);
  v_next:=jsonb_set(v_next,'{petSkillLuckBonus}',to_jsonb(v_charge_bonus),true);
  if v_dumpling_reward then v_next:=jsonb_set(v_next,'{dumplingWeatherRewardClaimed}','true'::jsonb,true); end if;
  v_potions:=jsonb_set(v_potions,'{materials}',v_materials,true);
  v_next:=jsonb_set(v_next,'{potions}',v_potions,true);
  v_next:=private.refresh_player_potion_save(v_uid,v_next);

  update public.game_saves set save_data=v_next,updated_at=v_updated where user_id=v_uid;
  update private.player_roll_authority set trusted_roll_count=trusted_roll_count+1,
    first_trusted_roll_at=coalesce(first_trusted_roll_at,v_now),updated_at=v_now where user_id=v_uid;
  select count(*)::integer into v_unique from jsonb_object_keys(v_first);
  insert into public.player_profiles(user_id,username,total_rolls,unique_dice,rarest_den,coins,last_seen,updated_at)
  values(v_uid,coalesce(nullif(v_save->>'name',''),'旅人'),v_rolls,v_unique,coalesce(nullif(v_best->>'den','')::bigint,0),v_coins,v_now,v_now)
  on conflict(user_id) do update set total_rolls=greatest(public.player_profiles.total_rolls,excluded.total_rolls),
    unique_dice=excluded.unique_dice,rarest_den=greatest(public.player_profiles.rarest_den,excluded.rarest_den),
    coins=excluded.coins,last_seen=excluded.last_seen,updated_at=excluded.updated_at;

  -- The trusted score helper receives only the server-selected ID and server-owned potion state.
  perform private.guild_competition_record_dice_roll(v_uid,p_request_id,v_dice_id,v_heaven_mode);

  v_result:=jsonb_build_object(
    'ok',true,'dice_id',v_dice_id,'dice_name',v_dice_name,'denominator',v_den,
    'save_data',v_next,'updated_at',v_updated,'weather_types',to_jsonb(v_weather_types),
    'heaven_potion_mode',v_heaven_mode,'is_new',v_is_new,'auto_sold',v_auto_sold,
    'auto_collected',v_auto_collected,'auto_weather_deposit',v_auto_weather,
    'gift_coin_won',v_gift_coin_won,'dumpling_weather_reward',v_dumpling_reward,
    'pet_skill_reward',v_pet_skill_reward
  );
  insert into private.player_roll_requests(user_id,request_id,device_id,result,created_at)
  values(v_uid,p_request_id,p_device_id,v_result,v_now);
  return v_result;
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
  v_admin_fusion_bonus numeric := 0;
  v_admin_money_multiplier numeric := 0;
  v_coin_multiplier numeric := 1;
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

  select coalesce(m.fusion_percent,0),coalesce(m.money_multiplier,0)
    into v_admin_fusion_bonus,v_admin_money_multiplier
    from public.admin_player_multipliers m where m.user_id=v_uid;
  if not found then v_admin_fusion_bonus:=0; v_admin_money_multiplier:=0; end if;

  select save_data, updated_at into v_save, v_updated_at
    from public.game_saves
   where user_id=v_uid
   for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;

  select result into v_existing_result
    from private.pet_fusion_transactions
   where user_id=v_uid and request_id=p_request_id;
  if found then
    return v_existing_result || jsonb_build_object('already_processed',true,'save_data',v_save,'updated_at',v_updated_at);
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
  v_bonus := least(600,
    case when coalesce(v_bonus,0)>0 and v_bonus_end>clock_timestamp()
      and (v_bonus_start is null or v_bonus_start<=clock_timestamp())
      then greatest(0,v_bonus) else 0 end + v_admin_fusion_bonus
  );
  if v_bonus>0 then
    v_bonus := least(600,greatest(0,v_bonus));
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
  v_coin_multiplier := case when v_admin_money_multiplier>0 then v_admin_money_multiplier else 1 end;
  v_coin_bonus := floor(v_coin_bonus::numeric*v_coin_multiplier)::bigint;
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



-- Keep manual dice and pet sale payouts aligned with the per-player money setting.
CREATE OR REPLACE FUNCTION public.sell_owned_dice(p_request_id uuid, p_device_id text, p_dice_counts jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_user_id uuid := auth.uid();
  v_now timestamptz := clock_timestamp();
  v_save jsonb;
  v_updated_at timestamptz;
  v_existing_device text;
  v_existing_payload jsonb;
  v_existing_result jsonb;
  v_bag jsonb;
  v_locked jsonb;
  v_quest jsonb;
  v_item record;
  v_amount integer;
  v_count integer;
  v_locked_count integer;
  v_remove_index integer;
  v_copy integer;
  v_total_sold integer := 0;
  v_money_potion_id text;
  v_money_potion_multiplier numeric := 1;
  v_coin_boost numeric := 1;
  v_coin_multiplier numeric := 1;
  v_old_coins numeric := 0;
  v_new_coins numeric := 0;
  v_old_quest_coins numeric := 0;
  v_new_quest_coins numeric := 0;
  v_coins_earned numeric := 0;
  v_result jsonb;
  v_key_count integer := 0;
begin
  if v_user_id is null then
    raise exception 'authentication_required' using errcode = '42501';
  end if;
  if p_request_id is null then
    raise exception 'dice_sale_request_id_required' using errcode = '22023';
  end if;
  if p_device_id is null or length(p_device_id) < 8 or length(p_device_id) > 128 then
    raise exception 'device_lock_required' using errcode = '42501';
  end if;
  if jsonb_typeof(p_dice_counts) is distinct from 'object' then
    raise exception 'invalid_dice_sale_counts' using errcode = '22023';
  end if;
  select count(*)::integer into v_key_count from jsonb_object_keys(p_dice_counts);
  if v_key_count < 1 or v_key_count > 100 then
    raise exception 'invalid_dice_sale_counts' using errcode = '22023';
  end if;

  -- Match roll_dice/save-sync lock order: cloud save first, profile last.
  select gs.save_data, gs.updated_at
    into v_save, v_updated_at
    from public.game_saves gs
   where gs.user_id = v_user_id
   for update;
  if not found then
    raise exception 'cloud_save_not_found' using errcode = 'P0002';
  end if;
  -- Refresh the timestamp after waiting for the authoritative save-row lock.
  v_now := clock_timestamp();

  -- Idempotent retries return the latest authoritative snapshot, not a stale
  -- snapshot from the original request.
  select r.device_id, r.request_payload, r.result
    into v_existing_device, v_existing_payload, v_existing_result
    from private.player_dice_sale_requests r
   where r.user_id = v_user_id and r.request_id = p_request_id;
  if found then
    if v_existing_device is distinct from p_device_id
       or v_existing_payload is distinct from p_dice_counts then
      raise exception 'dice_sale_request_parameter_mismatch' using errcode = '22023';
    end if;
    return v_existing_result || jsonb_build_object(
      'duplicate', true,
      'save_data', v_save,
      'updated_at', v_updated_at
    );
  end if;

  perform 1
    from public.account_device_locks
   where user_id = v_user_id
     and device_id = p_device_id
     and heartbeat_at > v_now - interval '45 seconds'
   for update;
  if not found then
    raise exception 'device_lock_expired' using errcode = '42501';
  end if;

  v_bag := case when jsonb_typeof(v_save -> 'bag') = 'object'
    then v_save -> 'bag' else '{}'::jsonb end;
  v_locked := case when jsonb_typeof(v_save -> 'lockedDice') = 'array'
    then v_save -> 'lockedDice' else '[]'::jsonb end;

  -- Remove malformed, duplicate and stale lock indexes before evaluating a sale.
  select coalesce(jsonb_agg(to_jsonb(valid.lock_key) order by valid.first_ordinal), '[]'::jsonb)
    into v_locked
    from (
      select l.key as lock_key, min(l.ordinality) as first_ordinal
        from jsonb_array_elements_text(v_locked) with ordinality as l(key, ordinality)
       where l.key ~ '^[A-Za-z0-9_-]{1,32}:(0|[1-9][0-9]{0,5})$'
         and split_part(l.key, ':', 2)::integer <
           case
             when coalesce(v_bag ->> split_part(l.key, ':', 1), '0') ~ '^[0-9]{1,9}$'
             then coalesce(v_bag ->> split_part(l.key, ':', 1), '0')::integer
             else 0
           end
       group by l.key
    ) as valid;

  for v_item in
    select e.key, e.value
      from jsonb_each(p_dice_counts) as e(key, value)
     order by e.key
  loop
    if v_item.key !~ '^[A-Za-z0-9_-]{1,32}$'
       or jsonb_typeof(v_item.value) is distinct from 'number'
       or (v_item.value #>> '{}') !~ '^[1-9][0-9]{0,2}$' then
      raise exception 'invalid_dice_sale_counts' using errcode = '22023';
    end if;

    v_amount := (v_item.value #>> '{}')::integer;
    v_total_sold := v_total_sold + v_amount;
    if v_total_sold > 200 then
      raise exception 'dice_sale_limit_exceeded' using errcode = '22023';
    end if;

    if not exists (
      select 1 from private.pet_fusion_dice_catalog c where c.dice_id = v_item.key
    ) then
      raise exception 'invalid_dice_id' using errcode = '22023';
    end if;

    if coalesce(v_bag ->> v_item.key, '0') !~ '^[0-9]{1,9}$' then
      raise exception 'invalid_cloud_inventory' using errcode = '22023';
    end if;
    v_count := coalesce(nullif(v_bag ->> v_item.key, '')::integer, 0);
    if v_count < 1 then
      raise exception 'dice_sale_inventory_out_of_sync' using errcode = 'P0002';
    end if;

    select count(*)::integer
      into v_locked_count
      from jsonb_array_elements_text(v_locked) as l(key)
     where l.key like v_item.key || ':%';
    if v_amount > v_count - v_locked_count then
      raise exception 'dice_sale_insufficient_unlocked' using errcode = '22023';
    end if;

    -- Mirror consumeUnlockedDice(): remove from the highest unlocked index and
    -- compact higher lock indexes so a star remains attached to the same copy.
    for v_copy in 1..v_amount loop
      v_remove_index := v_count - 1;
      while v_remove_index >= 0
        and v_locked ? (v_item.key || ':' || v_remove_index::text)
      loop
        v_remove_index := v_remove_index - 1;
      end loop;
      if v_remove_index < 0 then
        raise exception 'dice_sale_insufficient_unlocked' using errcode = '22023';
      end if;

      select coalesce(jsonb_agg(to_jsonb(
        case
          when split_part(l.key, ':', 1) = v_item.key
           and split_part(l.key, ':', 2) ~ '^(0|[1-9][0-9]{0,5})$'
           and split_part(l.key, ':', 2)::integer > v_remove_index
          then v_item.key || ':' || (split_part(l.key, ':', 2)::integer - 1)::text
          else l.key
        end
      ) order by l.ordinality), '[]'::jsonb)
        into v_locked
        from jsonb_array_elements_text(v_locked) with ordinality as l(key, ordinality)
       where l.key <> (v_item.key || ':' || v_remove_index::text);

      v_count := v_count - 1;
    end loop;

    if v_count > 0 then
      v_bag := jsonb_set(v_bag, array[v_item.key], to_jsonb(v_count), true);
    else
      v_bag := v_bag - v_item.key;
    end if;
  end loop;

  -- Keep manual sale pricing aligned with roll_dice: 1 coin per die, multiplied
  -- by the greater active global/personal boost and active money potion.
  select money_potion_id
    into v_money_potion_id
    from private.player_timed_potion_effects
   where user_id = v_user_id and money_expires_at > v_now;
  v_money_potion_multiplier := case v_money_potion_id
    when 'money1' then 2.5
    when 'money2' then 5
    else 1
  end;

  select greatest(
    coalesce((
      select nullif(a.details ->> 'multiplier', '')::numeric
        from public.admin_actions a
       where a.action_type = 'coin_boost'
         and a.details ->> 'scope' = 'all'
         and a.created_at > v_now - interval '24 hours'
         and nullif(a.details ->> 'expires_at', '')::timestamptz > v_now
       order by a.created_at desc limit 1
    ), 1),
    coalesce((
      select nullif(a.details ->> 'multiplier', '')::numeric
        from public.admin_actions a
       where a.action_type = 'coin_boost'
         and a.details ->> 'scope' = 'single'
         and a.details ->> 'target_user_id' = v_user_id::text
         and a.created_at > v_now - interval '24 hours'
         and nullif(a.details ->> 'expires_at', '')::timestamptz > v_now
       order by a.created_at desc limit 1
    ), 1)
    ,coalesce((select nullif(m.money_multiplier,0)::numeric from public.admin_player_multipliers m where m.user_id=v_user_id),1)
  ) into v_coin_boost;

  v_coin_multiplier := greatest(1, least(5000, v_coin_boost * v_money_potion_multiplier));
  v_coins_earned := floor(v_total_sold * v_coin_multiplier);
  v_old_coins := greatest(0, coalesce(nullif(v_save ->> 'coins', '')::numeric, 0));
  v_new_coins := v_old_coins + v_coins_earned;
  if v_new_coins > 9223372036854775807 then
    raise exception 'coin_balance_limit' using errcode = '22003';
  end if;

  v_quest := case when jsonb_typeof(v_save -> 'quest') = 'object'
    then v_save -> 'quest' else '{}'::jsonb end;
  v_old_quest_coins := greatest(0, coalesce(nullif(v_quest ->> 'coinsEarned', '')::numeric, 0));
  v_new_quest_coins := v_old_quest_coins + v_coins_earned;
  if v_new_quest_coins > 9223372036854775807 then
    raise exception 'quest_coin_total_limit' using errcode = '22003';
  end if;
  v_quest := jsonb_set(v_quest, '{coinsEarned}', to_jsonb(v_new_quest_coins::bigint), true);

  v_save := jsonb_set(v_save, '{bag}', v_bag, true);
  v_save := jsonb_set(v_save, '{lockedDice}', v_locked, true);
  v_save := jsonb_set(v_save, '{coins}', to_jsonb(v_new_coins::bigint), true);
  v_save := jsonb_set(v_save, '{quest}', v_quest, true);

  update public.game_saves
     set save_data = v_save, updated_at = v_now
   where user_id = v_user_id;

  insert into public.player_profiles(
    user_id, username, total_rolls, unique_dice, rarest_den, coins, last_seen, updated_at
  )
  values (
    v_user_id,
    coalesce(nullif(v_save ->> 'name', ''), '旅人'),
    greatest(0, coalesce(nullif(v_save ->> 'rolls', '')::bigint, 0)),
    (select count(*)::integer from jsonb_object_keys(coalesce(v_save -> 'first', '{}'::jsonb))),
    greatest(0, coalesce(nullif(v_save -> 'best' ->> 'den', '')::bigint, 0)),
    v_new_coins::bigint,
    v_now,
    v_now
  )
  on conflict (user_id) do update
    set coins = excluded.coins,
        last_seen = excluded.last_seen,
        updated_at = excluded.updated_at;

  v_result := jsonb_build_object(
    'success', true,
    'duplicate', false,
    'sold_count', v_total_sold,
    'coins_added', v_coins_earned::bigint,
    'coins', v_new_coins::bigint,
    'save_data', v_save,
    'updated_at', v_now
  );

  insert into private.player_dice_sale_requests(
    user_id, request_id, device_id, request_payload, result, created_at
  )
  values (
    v_user_id, p_request_id, p_device_id, p_dice_counts, v_result, v_now
  );

  return v_result;
end;
$function$


CREATE OR REPLACE FUNCTION public.sell_owned_pets(p_pet_uids text[])
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_user_id uuid := auth.uid();
  v_save jsonb;
  v_pet jsonb;
  v_rarity text;
  v_base_total numeric := 0;
  v_multiplier numeric := 1;
  v_payout numeric := 0;
  v_new_coins numeric := 0;
  v_sold_uids text[] := array[]::text[];
  v_requested_count integer := 0;
  v_remaining_pets jsonb;
  v_remaining_equipped jsonb;
  v_now timestamptz;
  v_updated_at timestamptz;
BEGIN
  IF v_user_id IS NULL THEN RAISE EXCEPTION '請先登入帳號'; END IF;
  IF p_pet_uids IS NULL OR cardinality(p_pet_uids) < 1 OR cardinality(p_pet_uids) > 20
     OR EXISTS (SELECT 1 FROM unnest(p_pet_uids) AS requested(uid)
                WHERE requested.uid IS NULL OR char_length(requested.uid) < 1 OR char_length(requested.uid) > 128) THEN
    RAISE EXCEPTION '出售清單格式錯誤';
  END IF;
  IF cardinality(p_pet_uids) <> (
    SELECT count(DISTINCT requested.uid) FROM unnest(p_pet_uids) AS requested(uid)
  ) THEN
    RAISE EXCEPTION '出售清單包含重複寵物識別碼' USING errcode = '22023';
  END IF;

  SELECT gs.save_data, gs.updated_at INTO v_save, v_updated_at
    FROM public.game_saves gs WHERE gs.user_id = v_user_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION '找不到雲端存檔，請重新登入後再試'; END IF;
  v_now := clock_timestamp();

  SELECT count(*) INTO v_requested_count
    FROM unnest(p_pet_uids) AS requested(uid)
   WHERE (SELECT count(*)
            FROM jsonb_array_elements(CASE WHEN jsonb_typeof(v_save->'pets') = 'array'
              THEN v_save->'pets' ELSE '[]'::jsonb END) AS owned(pet)
           WHERE owned.pet->>'uid' = requested.uid) = 1;
  IF v_requested_count <> cardinality(p_pet_uids) THEN
    RAISE EXCEPTION 'pet_sale_inventory_out_of_sync' USING errcode = 'P0002';
  END IF;

  FOR v_pet IN
    SELECT item.pet
      FROM jsonb_array_elements(CASE WHEN jsonb_typeof(v_save->'pets') = 'array'
        THEN v_save->'pets' ELSE '[]'::jsonb END) AS item(pet)
     WHERE coalesce(item.pet->>'uid', '') = ANY(p_pet_uids)
  LOOP
    IF NOT (coalesce(v_pet->>'uid', '') = ANY(v_sold_uids))
       AND NOT EXISTS (SELECT 1 FROM public.pet_sale_tombstones t
                        WHERE t.user_id = v_user_id AND t.pet_uid = v_pet->>'uid') THEN
      v_rarity := CASE
        WHEN v_pet->>'id' = 'christmas_snowball_rabbit' THEN 'common'
        WHEN v_pet->>'id' = 'christmas_penguin' THEN 'common'
        WHEN v_pet->>'id' = 'christmas_candy_cane_elf' THEN 'mythic'
        WHEN v_pet->>'id' = 'christmas_sleigh_reindeer' THEN 'legendary'
        WHEN v_pet->>'id' = 'christmas_snowman' THEN 'rare'
        WHEN v_pet->>'id' = 'christmas_reindeer_king' THEN 'secret'
        WHEN v_pet->>'id' = 'dumpling_mythic' THEN 'mythic'
        WHEN left(coalesce(v_pet->>'id', ''), 1) = 'c' THEN 'common'
        WHEN left(coalesce(v_pet->>'id', ''), 1) = 'r' THEN 'rare'
        WHEN left(coalesce(v_pet->>'id', ''), 1) = 'l' THEN 'legendary'
        WHEN left(coalesce(v_pet->>'id', ''), 1) = 'm' THEN 'mythic'
        WHEN left(coalesce(v_pet->>'id', ''), 1) = 's' THEN 'secret'
        ELSE 'common'
      END;
      v_base_total := v_base_total + CASE v_rarity
        WHEN 'common' THEN 100 WHEN 'rare' THEN 1000 WHEN 'legendary' THEN 10000
        WHEN 'mythic' THEN 50000 WHEN 'secret' THEN 100000 ELSE 100 END;
      v_sold_uids := array_append(v_sold_uids, v_pet->>'uid');
    END IF;
  END LOOP;

  IF cardinality(v_sold_uids) = 0 THEN
    RETURN jsonb_build_object(
      'success', true, 'sold_count', 0, 'coins_added', 0,
      'coins', coalesce((v_save->>'coins')::numeric, 0),
      'pets', CASE WHEN jsonb_typeof(v_save->'pets') = 'array' THEN v_save->'pets' ELSE '[]'::jsonb END,
      'equipped_pet_uids', CASE WHEN jsonb_typeof(v_save->'equippedPetUids') = 'array' THEN v_save->'equippedPetUids' ELSE '[]'::jsonb END,
      'save_data', v_save, 'updated_at', v_updated_at
    );
  END IF;

  SELECT greatest(
    1,
    coalesce((SELECT (a.details->>'multiplier')::numeric FROM public.admin_actions a
      WHERE a.action_type='coin_boost' AND a.details->>'scope'='all'
        AND (a.details->>'starts_at')::timestamptz <= v_now
        AND (a.details->>'expires_at')::timestamptz > v_now
      ORDER BY a.created_at DESC LIMIT 1), 1),
    coalesce((SELECT (a.details->>'multiplier')::numeric FROM public.admin_actions a
      WHERE a.action_type='coin_boost' AND a.details->>'scope'='single'
        AND a.details->>'target_user_id'=v_user_id::text
        AND (a.details->>'starts_at')::timestamptz <= v_now
        AND (a.details->>'expires_at')::timestamptz > v_now
      ORDER BY a.created_at DESC LIMIT 1), 1)
    ,coalesce((SELECT nullif(m.money_multiplier,0)::numeric FROM public.admin_player_multipliers m WHERE m.user_id=v_user_id),1)
  ) INTO v_multiplier;

  v_payout := floor(v_base_total * v_multiplier);
  v_new_coins := floor(coalesce((v_save->>'coins')::numeric, 0) + v_payout);

  INSERT INTO public.pet_sale_tombstones(user_id, pet_uid, sold_at)
  SELECT v_user_id, sold_uid, v_now FROM unnest(v_sold_uids) AS sold(sold_uid)
  ON CONFLICT (user_id, pet_uid) DO NOTHING;

  SELECT coalesce(jsonb_agg(x.pet ORDER BY x.ordinality), '[]'::jsonb) INTO v_remaining_pets
    FROM jsonb_array_elements(CASE WHEN jsonb_typeof(v_save->'pets') = 'array'
      THEN v_save->'pets' ELSE '[]'::jsonb END) WITH ORDINALITY AS x(pet, ordinality)
   WHERE NOT (coalesce(x.pet->>'uid', '') = ANY(v_sold_uids));

  SELECT coalesce(jsonb_agg(to_jsonb(x.uid) ORDER BY x.ordinality), '[]'::jsonb) INTO v_remaining_equipped
    FROM jsonb_array_elements_text(CASE WHEN jsonb_typeof(v_save->'equippedPetUids') = 'array'
      THEN v_save->'equippedPetUids' ELSE '[]'::jsonb END) WITH ORDINALITY AS x(uid, ordinality)
   WHERE NOT (x.uid = ANY(v_sold_uids));

  UPDATE public.game_saves
     SET save_data = jsonb_set(
       jsonb_set(jsonb_set(v_save, '{pets}', v_remaining_pets, true),
         '{equippedPetUids}', v_remaining_equipped, true),
       '{coins}', to_jsonb(v_new_coins), true),
       updated_at = v_now
   WHERE user_id = v_user_id
   RETURNING save_data, updated_at INTO v_save, v_updated_at;

  UPDATE public.player_profiles
     SET coins = least(v_new_coins, 9223372036854775807)::bigint, updated_at = v_updated_at
   WHERE user_id = v_user_id;

  RETURN jsonb_build_object(
    'success', true, 'sold_count', cardinality(v_sold_uids),
    'coins_added', v_payout, 'coins', v_new_coins,
    'pets', v_remaining_pets, 'equipped_pet_uids', v_remaining_equipped,
    'save_data', v_save, 'updated_at', v_updated_at
  );
END;
$function$

