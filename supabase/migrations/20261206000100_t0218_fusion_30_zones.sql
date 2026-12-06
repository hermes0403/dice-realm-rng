-- T-0218: 30 continuous fusion zones, tier-specific seven-pet pools, and authoritative odds.
create table if not exists private.pet_fusion_tier_pet_catalog (
  tier integer not null check (tier between 1 and 30),
  pet_id text not null,
  pet_name text not null,
  rarity text not null check (rarity in ('common','rare','legendary','mythic','secret','eternal')),
  selection_weight numeric not null check (selection_weight > 0),
  primary key (tier, pet_id)
);

revoke all on table private.pet_fusion_tier_pet_catalog from public, anon, authenticated;
truncate table private.pet_fusion_tier_pet_catalog;

with tier_rarity_counts(tier,rarity,pet_count) as (
  values
    (1,'common',3),
    (1,'rare',2),
    (1,'legendary',1),
    (1,'mythic',1),
    (2,'common',3),
    (2,'rare',2),
    (2,'legendary',1),
    (2,'mythic',1),
    (3,'common',3),
    (3,'rare',2),
    (3,'legendary',1),
    (3,'mythic',1),
    (4,'rare',2),
    (4,'legendary',3),
    (4,'mythic',2),
    (5,'rare',2),
    (5,'legendary',3),
    (5,'mythic',2),
    (6,'rare',2),
    (6,'legendary',3),
    (6,'mythic',2),
    (7,'legendary',2),
    (7,'mythic',3),
    (7,'secret',2),
    (8,'legendary',2),
    (8,'mythic',3),
    (8,'secret',2),
    (9,'legendary',2),
    (9,'mythic',3),
    (9,'secret',2),
    (10,'legendary',1),
    (10,'mythic',2),
    (10,'secret',4),
    (11,'legendary',1),
    (11,'mythic',2),
    (11,'secret',4),
    (12,'legendary',1),
    (12,'mythic',2),
    (12,'secret',4),
    (13,'legendary',1),
    (13,'mythic',2),
    (13,'secret',4),
    (14,'legendary',1),
    (14,'mythic',2),
    (14,'secret',4),
    (15,'legendary',1),
    (15,'mythic',2),
    (15,'secret',4),
    (16,'legendary',1),
    (16,'mythic',2),
    (16,'secret',4),
    (17,'legendary',1),
    (17,'mythic',2),
    (17,'secret',4),
    (18,'legendary',1),
    (18,'mythic',2),
    (18,'secret',4),
    (19,'legendary',1),
    (19,'mythic',2),
    (19,'secret',4),
    (20,'legendary',1),
    (20,'mythic',1),
    (20,'secret',4),
    (20,'eternal',1),
    (21,'legendary',1),
    (21,'mythic',1),
    (21,'secret',4),
    (21,'eternal',1),
    (22,'legendary',1),
    (22,'mythic',1),
    (22,'secret',4),
    (22,'eternal',1),
    (23,'legendary',1),
    (23,'mythic',1),
    (23,'secret',4),
    (23,'eternal',1),
    (24,'legendary',1),
    (24,'mythic',1),
    (24,'secret',4),
    (24,'eternal',1),
    (25,'legendary',1),
    (25,'mythic',1),
    (25,'secret',4),
    (25,'eternal',1),
    (26,'legendary',1),
    (26,'mythic',1),
    (26,'secret',3),
    (26,'eternal',2),
    (27,'legendary',1),
    (27,'mythic',1),
    (27,'secret',3),
    (27,'eternal',2),
    (28,'legendary',1),
    (28,'mythic',1),
    (28,'secret',3),
    (28,'eternal',2),
    (29,'legendary',1),
    (29,'mythic',1),
    (29,'secret',3),
    (29,'eternal',2),
    (30,'legendary',1),
    (30,'mythic',1),
    (30,'secret',3),
    (30,'eternal',2)
),
ranked as (
  select c.tier,c.rarity,c.pet_count,p.pet_id,p.pet_name,
         case when c.rarity='eternal' and c.tier between 20 and 25 then 100::numeric else p.selection_weight end as selection_weight,
         row_number() over(partition by c.tier,c.rarity order by p.pet_id)-1 as pet_index,
         count(*) over(partition by c.tier,c.rarity) as pool_size
    from tier_rarity_counts c
    join private.pet_fusion_pet_catalog p on p.rarity=c.rarity
   where c.rarity<>'eternal'
      or (c.tier between 20 and 25 and p.pet_id='eternal_dawn_guardian')
      or (c.tier between 26 and 30 and p.pet_id in ('eternal_dawn_guardian','eternal_starwish_deer'))
)
insert into private.pet_fusion_tier_pet_catalog(tier,pet_id,pet_name,rarity,selection_weight)
select tier,pet_id,pet_name,rarity,selection_weight
  from ranked
 where mod(pet_index-mod((tier-1)*pet_count,pool_size)+pool_size,pool_size)<pet_count;

insert into public.pet_fusion_odds(tier,min_den,max_den,rates,updated_at,updated_by)
values
  (1,2,1000,'{"common":77,"rare":20,"legendary":2.99,"mythic":0.01,"secret":0,"eternal":0}'::jsonb),
  (2,1001,3000,'{"common":65,"rare":25,"legendary":9.8,"mythic":0.2,"secret":0,"eternal":0}'::jsonb),
  (3,3001,5000,'{"common":55,"rare":28,"legendary":16,"mythic":1,"secret":0,"eternal":0}'::jsonb),
  (4,5001,10000,'{"common":0,"rare":70,"legendary":29,"mythic":1,"secret":0,"eternal":0}'::jsonb),
  (5,10001,20000,'{"common":0,"rare":50,"legendary":48,"mythic":2,"secret":0,"eternal":0}'::jsonb),
  (6,20001,40000,'{"common":0,"rare":35,"legendary":61,"mythic":4,"secret":0,"eternal":0}'::jsonb),
  (7,40001,60000,'{"common":0,"rare":0,"legendary":90.95,"mythic":9,"secret":0.05,"eternal":0}'::jsonb),
  (8,60001,100000,'{"common":0,"rare":0,"legendary":83.39,"mythic":16,"secret":0.61,"eternal":0}'::jsonb),
  (9,100001,150000,'{"common":0,"rare":0,"legendary":79.88,"mythic":19,"secret":1.12,"eternal":0}'::jsonb),
  (10,150001,200000,'{"common":0,"rare":0,"legendary":50,"mythic":42,"secret":8,"eternal":0}'::jsonb),
  (11,200001,350000,'{"common":0,"rare":0,"legendary":40,"mythic":48,"secret":12,"eternal":0}'::jsonb),
  (12,350001,550000,'{"common":0,"rare":0,"legendary":35,"mythic":50,"secret":15,"eternal":0}'::jsonb),
  (13,550001,800000,'{"common":0,"rare":0,"legendary":30,"mythic":52,"secret":18,"eternal":0}'::jsonb),
  (14,800001,1100000,'{"common":0,"rare":0,"legendary":25,"mythic":53,"secret":22,"eternal":0}'::jsonb),
  (15,1100001,2000000,'{"common":0,"rare":0,"legendary":20,"mythic":55,"secret":25,"eternal":0}'::jsonb),
  (16,2000001,5000000,'{"common":0,"rare":0,"legendary":18,"mythic":54,"secret":28,"eternal":0}'::jsonb),
  (17,5000001,10000000,'{"common":0,"rare":0,"legendary":15,"mythic":53,"secret":32,"eternal":0}'::jsonb),
  (18,10000001,15000000,'{"common":0,"rare":0,"legendary":13,"mythic":52,"secret":35,"eternal":0}'::jsonb),
  (19,15000001,25000000,'{"common":0,"rare":0,"legendary":12,"mythic":50,"secret":38,"eternal":0}'::jsonb),
  (20,25000001,40000000,'{"common":0,"rare":0,"legendary":4,"mythic":5,"secret":85,"eternal":6}'::jsonb),
  (21,40000001,60000000,'{"common":0,"rare":0,"legendary":3,"mythic":5,"secret":84,"eternal":8}'::jsonb),
  (22,60000001,80000000,'{"common":0,"rare":0,"legendary":2,"mythic":5,"secret":83,"eternal":10}'::jsonb),
  (23,80000001,100000000,'{"common":0,"rare":0,"legendary":2,"mythic":4,"secret":82,"eternal":12}'::jsonb),
  (24,100000001,120000000,'{"common":0,"rare":0,"legendary":1.5,"mythic":3.5,"secret":81,"eternal":14}'::jsonb),
  (25,120000001,150000000,'{"common":0,"rare":0,"legendary":1,"mythic":3,"secret":80,"eternal":16}'::jsonb),
  (26,150000001,200000000,'{"common":0,"rare":0,"legendary":0.8,"mythic":2.2,"secret":78,"eternal":19}'::jsonb),
  (27,200000001,300000000,'{"common":0,"rare":0,"legendary":0.5,"mythic":2,"secret":76.5,"eternal":21}'::jsonb),
  (28,300000001,500000000,'{"common":0,"rare":0,"legendary":0.5,"mythic":1.5,"secret":74,"eternal":24}'::jsonb),
  (29,500000001,750000000,'{"common":0,"rare":0,"legendary":0.3,"mythic":1.2,"secret":72.5,"eternal":26}'::jsonb),
  (30,750000001,null,'{"common":0,"rare":0,"legendary":0.2,"mythic":1.8,"secret":68,"eternal":30}'::jsonb)
on conflict (tier) do update
  set min_den=excluded.min_den,max_den=excluded.max_den,rates=excluded.rates,updated_at=clock_timestamp(),updated_by='T-0218';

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
  v_donor_key text;
  v_target_total numeric;
  v_delta numeric;
  v_applied_percent numeric;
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
    select x.key into v_donor_key
      from unnest(array['common','rare','legendary']) with ordinality as x(key,ord)
     order by coalesce((v_rates->>x.key)::numeric,0) desc,x.ord
     limit 1;
    v_target_total := coalesce((v_rates->>'mythic')::numeric,0)+coalesce((v_rates->>'secret')::numeric,0);
    v_delta := least(v_target_total*v_bonus/100,coalesce((v_rates->>v_donor_key)::numeric,0));
    v_applied_percent := case when v_target_total>0 then v_delta/v_target_total*100 else 0 end;
    if v_delta>0 then
      v_rates := jsonb_set(v_rates,'{mythic}',to_jsonb(coalesce((v_rates->>'mythic')::numeric,0)*(1+v_applied_percent/100)),true);
      v_rates := jsonb_set(v_rates,'{secret}',to_jsonb(coalesce((v_rates->>'secret')::numeric,0)*(1+v_applied_percent/100)),true);
      v_rates := jsonb_set(v_rates,array[v_donor_key],to_jsonb(greatest(0,(v_rates->>v_donor_key)::numeric-v_delta)),true);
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

