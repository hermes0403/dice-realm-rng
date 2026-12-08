-- T-0233: generate timestamps only after acquiring the per-player save lock.
-- Duplicate roll requests return the latest authoritative save snapshot.
CREATE OR REPLACE FUNCTION public.roll_dice(p_request_id uuid, p_device_id text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := auth.uid();
  v_now timestamptz;
  v_local_date date;
  v_save jsonb;
  v_save_updated_at timestamptz;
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
  v_updated timestamptz;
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
  select save_data,updated_at into v_save,v_save_updated_at from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;
  v_now := greatest(clock_timestamp(), coalesce(v_save_updated_at, '-infinity'::timestamptz) + interval '1 microsecond');
  v_local_date := (v_now at time zone 'Asia/Taipei')::date;
  v_updated := v_now;

  select result,device_id into v_existing,v_existing_device
    from private.player_roll_requests
   where user_id=v_uid and request_id=p_request_id;
  if found then
    if v_existing_device is distinct from p_device_id then
      raise exception 'roll_request_parameter_mismatch' using errcode='22023';
    end if;
    return v_existing || jsonb_build_object('duplicate',true,'save_data',v_save,'updated_at',v_save_updated_at);
  end if;

  if p_device_id is null or length(p_device_id)<8 or length(p_device_id)>128 then
    raise exception 'device_lock_required' using errcode='42501';
  end if;
  perform 1 from public.account_device_locks
   where user_id=v_uid and device_id=p_device_id
     and heartbeat_at>clock_timestamp()-interval '45 seconds'
   for update;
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
  v_luck := least(500,v_glove_luck+v_luck_potion_bonus+v_pet_luck+v_global_luck+v_charge_bonus);
  v_high_luck := v_luck>100;
  v_effective_luck := least(500,v_luck+case when v_tenth then 100 else 0 end);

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
    for v_index in 1..80 loop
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


CREATE OR REPLACE FUNCTION public.sell_owned_dice(p_request_id uuid, p_device_id text, p_dice_counts jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_user_id uuid := auth.uid();
  v_now timestamptz;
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
  v_now := greatest(clock_timestamp(), coalesce(v_updated_at, '-infinity'::timestamptz) + interval '1 microsecond');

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

