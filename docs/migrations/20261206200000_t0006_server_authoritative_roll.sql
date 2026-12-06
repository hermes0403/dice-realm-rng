-- T-0006: server-authoritative cloud roll transaction.
-- All state changes caused by one cloud roll commit atomically with its idempotency record
-- and, when eligible, the T-0221 guild rarest-dice ledger entry.

alter table private.pet_fusion_dice_catalog
  add column if not exists glitch_bonus boolean not null default false;
update private.pet_fusion_dice_catalog
   set glitch_bonus = dice_id in ('d64','d65','d66','d67');

create table if not exists private.player_potion_inventory (
  user_id uuid not null references auth.users(id) on delete cascade,
  potion_id text not null check (potion_id in ('luck1','luck2','luck3','speed1','speed2','money1','money2')),
  quantity integer not null default 0 check (quantity between 0 and 100000),
  updated_at timestamptz not null default clock_timestamp(),
  primary key(user_id,potion_id)
);
alter table private.player_potion_inventory enable row level security;
revoke all on table private.player_potion_inventory from public,anon,authenticated;

create table if not exists private.player_timed_potion_effects (
  user_id uuid primary key references auth.users(id) on delete cascade,
  luck_potion_id text check (luck_potion_id in ('luck1','luck2','luck3')),
  luck_expires_at timestamptz,
  speed_potion_id text check (speed_potion_id in ('speed1','speed2')),
  speed_expires_at timestamptz,
  money_potion_id text check (money_potion_id in ('money1','money2')),
  money_expires_at timestamptz,
  updated_at timestamptz not null default clock_timestamp(),
  check ((luck_potion_id is null) = (luck_expires_at is null)),
  check ((speed_potion_id is null) = (speed_expires_at is null)),
  check ((money_potion_id is null) = (money_expires_at is null))
);
alter table private.player_timed_potion_effects enable row level security;
revoke all on table private.player_timed_potion_effects from public,anon,authenticated;

insert into private.player_potion_inventory(user_id,potion_id,quantity)
select gs.user_id,item.key,
       case when item.value ~ '^[0-9]{1,6}$' then least(item.value::integer,100000) else 0 end
  from public.game_saves gs
  cross join lateral jsonb_each_text(
    case when jsonb_typeof(gs.save_data #> '{potions,inventory}')='object'
      then gs.save_data #> '{potions,inventory}' else '{}'::jsonb end
  ) item
 where item.key in ('luck1','luck2','luck3','speed1','speed2','money1','money2')
on conflict(user_id,potion_id) do nothing;

insert into private.player_timed_potion_effects(
  user_id,luck_potion_id,luck_expires_at,speed_potion_id,speed_expires_at,
  money_potion_id,money_expires_at
)
select gs.user_id,
       case when gs.save_data #>> '{potions,active,type}' in ('luck1','luck2','luck3')
                  and case when gs.save_data #>> '{potions,active,expiresAt}' ~ '^[0-9]+
            then gs.save_data #>> '{potions,active,type}' end,
       case when gs.save_data #>> '{potions,active,type}' in ('luck1','luck2','luck3')
                  and coalesce(nullif(gs.save_data #>> '{potions,active,expiresAt}','')::numeric,0) > extract(epoch from clock_timestamp())*1000
            then to_timestamp((gs.save_data #>> '{potions,active,expiresAt}')::numeric/1000) end,
       case when gs.save_data #>> '{potions,activeSpeed,type}' in ('speed1','speed2')
                  and case when gs.save_data #>> '{potions,activeSpeed,expiresAt}' ~ '^[0-9]+
            then gs.save_data #>> '{potions,activeSpeed,type}' end,
       case when gs.save_data #>> '{potions,activeSpeed,type}' in ('speed1','speed2')
                  and coalesce(nullif(gs.save_data #>> '{potions,activeSpeed,expiresAt}','')::numeric,0) > extract(epoch from clock_timestamp())*1000
            then to_timestamp((gs.save_data #>> '{potions,activeSpeed,expiresAt}')::numeric/1000) end,
       case when gs.save_data #>> '{potions,activeMoney,type}' in ('money1','money2')
                  and case when gs.save_data #>> '{potions,activeMoney,expiresAt}' ~ '^[0-9]+
            then gs.save_data #>> '{potions,activeMoney,type}' end,
       case when gs.save_data #>> '{potions,activeMoney,type}' in ('money1','money2')
                  and coalesce(nullif(gs.save_data #>> '{potions,activeMoney,expiresAt}','')::numeric,0) > extract(epoch from clock_timestamp())*1000
            then to_timestamp((gs.save_data #>> '{potions,activeMoney,expiresAt}')::numeric/1000) end
  from public.game_saves gs
on conflict(user_id) do nothing;

-- Preserve active legacy Heaven Potion charges exactly once, then stop trusting the save JSON.
insert into private.player_heaven_potion_effects(user_id,potion_id,remaining_rolls,activated_at,updated_at)
select gs.user_id,
       case when gs.save_data #>> '{potions,angelMode}' in ('angel1','angel2','angel3')
         then gs.save_data #>> '{potions,angelMode}' else 'angel1' end,
       least(10000,(gs.save_data #>> '{potions,angelCharges}')::integer),
       clock_timestamp(),clock_timestamp()
  from public.game_saves gs
 where gs.save_data #>> '{potions,angelCharges}' ~ '^[0-9]{1,5}
  user_id uuid not null references auth.users(id) on delete cascade,
  request_id uuid not null,
  result jsonb not null,
  created_at timestamptz not null default clock_timestamp(),
  primary key(user_id,request_id)
);
alter table private.player_roll_requests enable row level security;
revoke all on table private.player_roll_requests from public,anon,authenticated;

create or replace function private.roll_random_below(p_upper bigint)
returns bigint
language plpgsql
volatile
security definer
set search_path to ''
as $function$
declare
  v_bytes bytea;
  v_value bigint;
  v_limit numeric;
  v_i integer;
begin
  if p_upper is null or p_upper <= 0 then
    raise exception 'invalid_random_range' using errcode='22023';
  end if;
  v_limit := floor(72057594037927936::numeric / p_upper) * p_upper;
  loop
    v_bytes := extensions.gen_random_bytes(7);
    v_value := 0;
    for v_i in 0..6 loop
      v_value := v_value * 256 + get_byte(v_bytes,v_i);
    end loop;
    if v_value::numeric < v_limit then
      return mod(v_value,p_upper);
    end if;
  end loop;
end;
$function$;

create or replace function private.roll_weather_minute(p_minute bigint)
returns numeric
language plpgsql
immutable
set search_path to ''
as $function$
declare
  v_x bigint;
begin
  v_x := mod(p_minute,4294967296)::bigint # 2654435769;
  v_x := mod(((v_x # (v_x >> 16))::numeric * 569420461),4294967296)::bigint;
  v_x := mod(((v_x # (v_x >> 15))::numeric * 1935289751),4294967296)::bigint;
  v_x := (v_x # (v_x >> 15));
  return v_x::numeric / 4294967296::numeric;
end;
$function$;

create or replace function private.pet_weight_skill_multiplier(p_kg numeric)
returns numeric
language sql
immutable
set search_path to ''
as $function$
  select case
    when coalesce(p_kg,1)<100 then 1
    when p_kg<=200 then 1.2
    when p_kg<=500 then 1.5
    when p_kg<=1000 then 1.8
    when p_kg<=2000 then 2
    when p_kg<=5000 then 2.5
    when p_kg<=10000 then 2.8
    when p_kg<=40000 then 3
    when p_kg<=100000 then 3.5
    when p_kg<=500000 then 3.8
    when p_kg<=3000000 then 4
    else 4.5
  end;
$function$;

create or replace function private.refresh_player_potion_save(p_user_id uuid,p_save jsonb)
returns jsonb
language plpgsql
volatile
security definer
set search_path to ''
as $function$
declare
  v_potions jsonb := coalesce(p_save->'potions','{}'::jsonb);
  v_inventory jsonb := '{}'::jsonb;
  v_effect private.player_timed_potion_effects%rowtype;
  v_heaven private.player_heaven_potion_effects%rowtype;
  v_item record;
begin
  for v_item in
    select potion_id,quantity from private.player_potion_inventory where user_id=p_user_id
    union all
    select potion_id,quantity from private.player_heaven_potion_inventory where user_id=p_user_id
  loop
    v_inventory := jsonb_set(v_inventory,array[v_item.potion_id],to_jsonb(v_item.quantity),true);
  end loop;
  select * into v_effect from private.player_timed_potion_effects where user_id=p_user_id;
  select * into v_heaven from private.player_heaven_potion_effects where user_id=p_user_id;

  v_potions := jsonb_set(v_potions,'{inventory}',v_inventory,true);
  v_potions := jsonb_set(v_potions,'{active}',jsonb_build_object(
    'type',case when v_effect.luck_expires_at>clock_timestamp() then v_effect.luck_potion_id else '' end,
    'expiresAt',case when v_effect.luck_expires_at>clock_timestamp() then floor(extract(epoch from v_effect.luck_expires_at)*1000) else 0 end
  ),true);
  v_potions := jsonb_set(v_potions,'{activeSpeed}',jsonb_build_object(
    'type',case when v_effect.speed_expires_at>clock_timestamp() then v_effect.speed_potion_id else '' end,
    'expiresAt',case when v_effect.speed_expires_at>clock_timestamp() then floor(extract(epoch from v_effect.speed_expires_at)*1000) else 0 end
  ),true);
  v_potions := jsonb_set(v_potions,'{activeMoney}',jsonb_build_object(
    'type',case when v_effect.money_expires_at>clock_timestamp() then v_effect.money_potion_id else '' end,
    'expiresAt',case when v_effect.money_expires_at>clock_timestamp() then floor(extract(epoch from v_effect.money_expires_at)*1000) else 0 end
  ),true);
  v_potions := jsonb_set(v_potions,'{angelCharges}',to_jsonb(coalesce(v_heaven.remaining_rolls,0)),true);
  v_potions := jsonb_set(v_potions,'{angelMode}',to_jsonb(coalesce(v_heaven.potion_id,'')),true);
  return jsonb_set(coalesce(p_save,'{}'::jsonb),'{potions}',v_potions,true);
end;
$function$;

-- Materialize the one-time inventory/effect backfill into the save snapshot so
-- older clients and first render see the same server-owned potion state.
update public.game_saves gs
   set save_data=private.refresh_player_potion_save(gs.user_id,gs.save_data),
       updated_at=clock_timestamp()
 where gs.save_data->'potions' is distinct from
       (private.refresh_player_potion_save(gs.user_id,gs.save_data)->'potions');

create or replace function public.get_player_potion_state()
returns jsonb
language plpgsql
volatile
security definer
set search_path to ''
as $function$
declare v_uid uuid := auth.uid(); v_save jsonb; v_state jsonb; v_updated timestamptz;
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  select save_data,updated_at into v_save,v_updated from public.game_saves where user_id=v_uid;
  v_state := private.refresh_player_potion_save(v_uid,coalesce(v_save,'{}'::jsonb));
  return jsonb_build_object('potions',v_state->'potions','save_data',v_state,'updated_at',v_updated);
end;
$function$;

create or replace function public.craft_player_potion(p_potion_id text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_save jsonb;
  v_bag jsonb;
  v_potions jsonb;
  v_materials jsonb;
  v_recipe jsonb;
  v_item record;
  v_have integer;
  v_stash integer;
  v_need integer;
  v_take integer;
  v_updated timestamptz := clock_timestamp();
  v_cost bigint := 0;
  v_coins bigint := 0;
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  v_recipe := case p_potion_id
    when 'luck1' then '[{"id":"d5","qty":2}]'::jsonb
    when 'luck2' then '[{"id":"d7","qty":2},{"id":"d9","qty":1}]'::jsonb
    when 'luck3' then '[{"id":"d11","qty":2},{"id":"d14","qty":1}]'::jsonb
    when 'speed1' then '[{"id":"d7","qty":2}]'::jsonb
    when 'speed2' then '[{"id":"d9","qty":2},{"id":"d8","qty":1}]'::jsonb
    when 'money1' then '[{"id":"d8","qty":2},{"id":"d10","qty":1}]'::jsonb
    when 'money2' then '[{"id":"d11","qty":2},{"id":"d14","qty":1},{"id":"potion:money1","qty":1}]'::jsonb
    when 'angel1' then '[{"id":"d16","qty":2},{"id":"d17","qty":1}]'::jsonb
    when 'angel2' then '[{"id":"potion:angel1","qty":1},{"id":"potion:luck2","qty":10},{"id":"d18","qty":1}]'::jsonb
    when 'angel3' then '[{"id":"potion:angel2","qty":1},{"id":"d29","qty":1},{"id":"d19","qty":1}]'::jsonb
    else null
  end;
  if v_recipe is null then raise exception 'invalid_potion_recipe' using errcode='22023'; end if;
  v_cost := case p_potion_id when 'luck1' then 300 when 'luck2' then 2500 when 'luck3' then 15000
    when 'speed1' then 350 when 'speed2' then 2000 when 'angel1' then 75000 else 0 end;

  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;
  if v_heaven_mode is not null then
    if v_charge<=1 then
      delete from private.player_heaven_potion_effects where user_id=v_uid;
    else
      update private.player_heaven_potion_effects set remaining_rolls=v_charge-1,updated_at=v_now where user_id=v_uid;
    end if;
  end if;

  v_coins := greatest(0,coalesce(nullif(v_save->>'coins','')::bigint,0));
  if v_coins<v_cost then raise exception 'potion_coins_insufficient' using errcode='22023'; end if;
  v_bag := coalesce(v_save->'bag','{}'::jsonb);
  v_potions := coalesce(v_save->'potions','{}'::jsonb);
  v_materials := case when jsonb_typeof(v_potions->'materials')='object' then v_potions->'materials' else '{}'::jsonb end;

  for v_item in select * from jsonb_to_recordset(v_recipe) as x(id text,qty integer) loop
    if left(v_item.id,7)='potion:' then
      if right(v_item.id,length(v_item.id)-7) in ('angel1','angel2','angel3') then
        select quantity into v_have from private.player_heaven_potion_inventory
         where user_id=v_uid and potion_id=right(v_item.id,length(v_item.id)-7) for update;
      else
        select quantity into v_have from private.player_potion_inventory
         where user_id=v_uid and potion_id=right(v_item.id,length(v_item.id)-7) for update;
      end if;
      if coalesce(v_have,0)<v_item.qty then raise exception 'potion_material_insufficient' using errcode='22023'; end if;
    else
      v_have := coalesce(nullif(v_materials->>v_item.id,'')::integer,0)
              + coalesce(nullif(v_bag->>v_item.id,'')::integer,0);
      if v_have<v_item.qty then raise exception 'potion_material_insufficient' using errcode='22023'; end if;
    end if;
  end loop;

  for v_item in select * from jsonb_to_recordset(v_recipe) as x(id text,qty integer) loop
    if left(v_item.id,7)='potion:' then
      if right(v_item.id,length(v_item.id)-7) in ('angel1','angel2','angel3') then
        update private.player_heaven_potion_inventory
           set quantity=quantity-v_item.qty,updated_at=v_updated
         where user_id=v_uid and potion_id=right(v_item.id,length(v_item.id)-7);
      else
        update private.player_potion_inventory
           set quantity=quantity-v_item.qty,updated_at=v_updated
         where user_id=v_uid and potion_id=right(v_item.id,length(v_item.id)-7);
      end if;
    else
      v_stash := coalesce(nullif(v_materials->>v_item.id,'')::integer,0);
      v_take := least(v_stash,v_item.qty);
      v_need := v_item.qty-v_take;
      if v_take>0 then
        v_materials := case when v_stash=v_take then v_materials-v_item.id
          else jsonb_set(v_materials,array[v_item.id],to_jsonb(v_stash-v_take),true) end;
      end if;
      if v_need>0 then
        v_have := coalesce(nullif(v_bag->>v_item.id,'')::integer,0)-v_need;
        v_bag := case when v_have<=0 then v_bag-v_item.id
          else jsonb_set(v_bag,array[v_item.id],to_jsonb(v_have),true) end;
      end if;
    end if;
  end loop;

  if p_potion_id in ('angel1','angel2','angel3') then
    perform private.grant_player_heaven_potions(v_uid,p_potion_id,1);
  else
    insert into private.player_potion_inventory(user_id,potion_id,quantity,updated_at)
    values(v_uid,p_potion_id,1,v_updated)
    on conflict(user_id,potion_id) do update
      set quantity=private.player_potion_inventory.quantity+1,updated_at=excluded.updated_at
      where private.player_potion_inventory.quantity<100000;
    if not found then raise exception 'potion_inventory_limit' using errcode='22003'; end if;
  end if;

  v_save := jsonb_set(v_save,'{bag}',v_bag,true);
  v_save := jsonb_set(v_save,'{coins}',to_jsonb(v_coins-v_cost),true);
  v_potions := jsonb_set(v_potions,'{materials}',v_materials,true);
  v_save := jsonb_set(v_save,'{potions}',v_potions,true);
  v_save := private.refresh_player_potion_save(v_uid,v_save);
  v_save := jsonb_set(v_save,'{quest,craft}',to_jsonb(coalesce(nullif(v_save#>>'{quest,craft}','')::integer,0)+1),true);
  update public.game_saves set save_data=v_save,updated_at=v_updated where user_id=v_uid;
  update public.player_profiles set coins=v_coins-v_cost,updated_at=v_updated where user_id=v_uid;
  return jsonb_build_object('ok',true,'cost',v_cost,'save_data',v_save,'updated_at',v_updated);
end;
$function$;

create or replace function public.use_player_potion(p_potion_id text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_category text;
  v_expiry timestamptz;
  v_effect private.player_timed_potion_effects%rowtype;
  v_quantity integer;
  v_save jsonb;
  v_updated timestamptz := clock_timestamp();
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;
  v_category := case when p_potion_id in ('luck1','luck2','luck3') then 'luck'
                     when p_potion_id in ('speed1','speed2') then 'speed'
                     when p_potion_id in ('money1','money2') then 'money' end;
  if v_category is null then raise exception 'invalid_timed_potion' using errcode='22023'; end if;

  select quantity into v_quantity from private.player_potion_inventory
   where user_id=v_uid and potion_id=p_potion_id for update;
  if not found or v_quantity<1 then raise exception 'potion_not_owned' using errcode='22023'; end if;
  select * into v_effect from private.player_timed_potion_effects where user_id=v_uid for update;
  if not found then
    insert into private.player_timed_potion_effects(user_id) values(v_uid)
    on conflict(user_id) do nothing;
    select * into v_effect from private.player_timed_potion_effects where user_id=v_uid for update;
  end if;

  if v_category='luck' then
    v_expiry := case when v_effect.luck_potion_id=p_potion_id and v_effect.luck_expires_at>v_updated
      then v_effect.luck_expires_at else v_updated end + interval '5 minutes';
    update private.player_timed_potion_effects set luck_potion_id=p_potion_id,luck_expires_at=v_expiry,updated_at=v_updated where user_id=v_uid;
  elsif v_category='speed' then
    v_expiry := case when v_effect.speed_potion_id=p_potion_id and v_effect.speed_expires_at>v_updated
      then v_effect.speed_expires_at else v_updated end + interval '5 minutes';
    update private.player_timed_potion_effects set speed_potion_id=p_potion_id,speed_expires_at=v_expiry,updated_at=v_updated where user_id=v_uid;
  else
    v_expiry := case when v_effect.money_potion_id=p_potion_id and v_effect.money_expires_at>v_updated
      then v_effect.money_expires_at else v_updated end + interval '5 minutes';
    update private.player_timed_potion_effects set money_potion_id=p_potion_id,money_expires_at=v_expiry,updated_at=v_updated where user_id=v_uid;
  end if;
  update private.player_potion_inventory set quantity=quantity-1,updated_at=v_updated where user_id=v_uid and potion_id=p_potion_id;

  v_save := private.refresh_player_potion_save(v_uid,v_save);
  update public.game_saves set save_data=v_save,updated_at=v_updated where user_id=v_uid;
  return jsonb_build_object('ok',true,'potion_id',p_potion_id,'category',v_category,
    'expires_at',v_expiry,'save_data',v_save,'updated_at',v_updated);
end;
$function$;

create or replace function public.use_heaven_potion(p_potion_id text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_quantity integer;
  v_active_id text;
  v_activation jsonb;
  v_save jsonb;
  v_updated timestamptz := clock_timestamp();
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  if p_potion_id not in ('angel1','angel2','angel3') then raise exception 'invalid_heaven_potion' using errcode='22023'; end if;
  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;
  select quantity into v_quantity from private.player_heaven_potion_inventory
   where user_id=v_uid and potion_id=p_potion_id for update;
  if not found or v_quantity<1 then raise exception 'heaven_potion_not_owned' using errcode='22023'; end if;
  select potion_id into v_active_id from private.player_heaven_potion_effects where user_id=v_uid for update;
  if found and v_active_id<>p_potion_id then raise exception 'heaven_potion_already_active' using errcode='55000'; end if;
  update private.player_heaven_potion_inventory set quantity=quantity-1,updated_at=v_updated
   where user_id=v_uid and potion_id=p_potion_id;
  v_activation := private.activate_player_heaven_potion_effect(v_uid,p_potion_id,1);
  v_save := private.refresh_player_potion_save(v_uid,v_save);
  update public.game_saves set save_data=v_save,updated_at=v_updated where user_id=v_uid;
  return jsonb_build_object('ok',true,'potion_id',p_potion_id,
    'inventory_count',v_quantity-1,'remaining_rolls',(v_activation->>'remaining_rolls')::integer,
    'save_data',v_save,'updated_at',v_updated);
end;
$function$;

create or replace function public.roll_dice(p_request_id uuid,p_device_id text)
returns jsonb
language plpgsql
volatile
security definer
set search_path to ''
as $function$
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
  v_weather_bonus numeric;
  v_potion_multiplier numeric;
  v_item record;
  v_profile_name text;
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  if p_request_id is null then raise exception 'roll_request_id_required' using errcode='22023'; end if;
  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;

  select result into v_existing from private.player_roll_requests
   where user_id=v_uid and request_id=p_request_id;
  if found then return v_existing || jsonb_build_object('duplicate',true); end if;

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
      ) order by e.ordinality),'[]'::jsonb)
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
      )) *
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

  v_auto_sold := not v_auto_collected
    and not (v_weather_key is not null and coalesce((v_save->>'autoDepositWeatherEnabled')::boolean,false)
      and exists(select 1 from jsonb_array_elements_text(coalesce(v_save->'autoDepositDice','[]'::jsonb)) x(id) where x.id=v_dice_id))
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
  insert into private.player_roll_requests(user_id,request_id,result,created_at)
  values(v_uid,p_request_id,v_result,v_now);
  return v_result;
end;
$function$;

revoke all on function private.roll_random_below(bigint) from public,anon,authenticated;
revoke all on function private.roll_weather_minute(bigint) from public,anon,authenticated;
revoke all on function private.pet_weight_skill_multiplier(numeric) from public,anon,authenticated;
revoke all on function private.refresh_player_potion_save(uuid,jsonb) from public,anon,authenticated;
grant usage on schema private to service_role;
grant execute on function private.roll_random_below(bigint) to service_role;
grant execute on function private.roll_weather_minute(bigint) to service_role;
grant execute on function private.pet_weight_skill_multiplier(numeric) to service_role;
grant execute on function private.refresh_player_potion_save(uuid,jsonb) to service_role;

revoke all on function public.get_player_potion_state() from public,anon,authenticated;
revoke all on function public.craft_player_potion(text) from public,anon,authenticated;
revoke all on function public.use_player_potion(text) from public,anon,authenticated;
revoke all on function public.use_heaven_potion(text) from public,anon,authenticated;
revoke all on function public.roll_dice(uuid,text) from public,anon,authenticated;
grant execute on function public.get_player_potion_state() to authenticated;
grant execute on function public.craft_player_potion(text) to authenticated;
grant execute on function public.use_player_potion(text) to authenticated;
grant execute on function public.use_heaven_potion(text) to authenticated;
grant execute on function public.roll_dice(uuid,text) to authenticated;

-- The full-save legacy RPC is no longer an allowed write path. All cloud clients use delta sync.
revoke all on function public.sync_player_game_save(timestamptz,jsonb,jsonb) from public,anon,authenticated;

-- Rebuild the delta save boundary so only preferences may be client-patched. Roll results,
-- inventory, currency, pet ownership, potion inventory/effects and skill charges are server-owned.
create or replace function public.sync_player_game_save_delta(
  p_expected_updated_at timestamptz,
  p_save_patch jsonb,
  p_profile jsonb
)
returns jsonb
language plpgsql
security definer
set search_path to 'public','pg_temp'
as $function$
declare
  v_user_id uuid := auth.uid();
  v_now timestamptz := clock_timestamp();
  v_current_updated_at timestamptz;
  v_current_save jsonb;
  v_next_save jsonb;
  v_saved_data jsonb;
  v_safe_patch jsonb;
  v_safe_potions jsonb;
  v_effective_rolls bigint;
begin
  if v_user_id is null then raise exception 'Authentication required' using errcode='42501'; end if;
  if jsonb_typeof(p_save_patch) is distinct from 'object'
     or jsonb_typeof(p_profile) is distinct from 'object' then
    raise exception 'Invalid save patch' using errcode='22023';
  end if;
  if exists(select 1 from jsonb_object_keys(p_save_patch) k(key) where key not in (
    'dumplingWeatherRewardClaimed','pets','equippedPetUids','petDiscovered','rollHistory',
    'petSkillLuckCharges','petSkillLuckBonus','petSkillDaily','petSkillLogin','petSkillSpeed',
    'name','joined','rolls','bag','bagCapacity','first','rollCounts','lockedDice','gloves',
    'equipped','items','equippedItem','best','coins','currencyVersion','adminGrantApplied',
    'autoSellThreshold','autoDeleteDice','autoSold','autoDepositWeatherEnabled','autoDepositThreshold',
    'autoDepositDice','questDate','quest','dailyQuestCompletions','weatherConvertAt','achievements',
    'achievementRulesVersion','potions','petAutoSellRarities','halloweenUnlocked','dailyShop',
    'giftCoins','purchasedEventEggs','moneyPotionRemainder','moneyPotionRemainder'
  )) then raise exception 'Save patch contains unsupported fields' using errcode='22023'; end if;
  if exists(select 1 from jsonb_object_keys(p_profile) k(key) where key not in (
    'username','unique_dice','rarest_den','pet_income_per_second','achievement_count','achievement_reached_at'
  )) then raise exception 'Profile patch contains unsupported fields' using errcode='22023'; end if;
  if pg_column_size(p_save_patch)>2097152 then raise exception 'Save patch is too large' using errcode='22023'; end if;

  v_safe_patch:=p_save_patch-array[
    'dumplingWeatherRewardClaimed','pets','petDiscovered','potions','petSkillLuckCharges',
    'petSkillLuckBonus','petSkillDaily','petSkillLogin','petSkillSpeed','rolls','bag','first',
    'rollCounts','gloves','items','equippedItem','best','coins','currencyVersion','adminGrantApplied',
    'autoSold','giftCoins','purchasedEventEggs','halloweenUnlocked','moneyPotionRemainder'
  ]::text[];
  if p_save_patch ? 'potions' then
    v_safe_potions:=coalesce(p_save_patch->'potions','{}'::jsonb)
      - array['inventory','materials','active','activeSpeed','activeMoney','angelCharges','angelMode']::text[];
  else
    v_safe_potions:=null;
  end if;

  select save_data,updated_at into v_current_save,v_current_updated_at
    from public.game_saves where user_id=v_user_id for update;

  if not found then
    if p_expected_updated_at is not null then
      return jsonb_build_object('ok',false,'conflict',true,'updated_at',null);
    end if;
    -- New cloud accounts begin with a clean server-issued baseline. Local snapshots
    -- cannot bootstrap dice, coins, pets, equipment, potion inventory or roll counts.
    v_next_save:=jsonb_build_object(
      'bag','{}'::jsonb,'rolls',0,'coins',0,'first','{}'::jsonb,'rollCounts','{}'::jsonb,
      'best','{}'::jsonb,'gloves',jsonb_build_object('g0',1),'equipped','g0',
      'pets','[]'::jsonb,'equippedPetUids','[]'::jsonb,'petSkillLuckCharges',0,
      'petSkillLuckBonus',0,'petSkillDaily',jsonb_build_object('date',(v_now at time zone 'Asia/Taipei')::date,'s4',0,'s5',0),
      'potions',jsonb_build_object('inventory','{}'::jsonb,'materials','{}'::jsonb,
        'active',jsonb_build_object('type','','expiresAt',0),
        'activeSpeed',jsonb_build_object('type','','expiresAt',0),
        'activeMoney',jsonb_build_object('type','','expiresAt',0),'angelCharges',0,'angelMode',''),
      'bagCapacity',35
    ) || (v_safe_patch-array['equipped','equippedPetUids']::text[]);
    if v_safe_potions is not null then
      v_next_save:=jsonb_set(v_next_save,'{potions}',coalesce(v_next_save->'potions','{}'::jsonb)||v_safe_potions,true);
    end if;
    insert into private.player_roll_authority(user_id,legacy_bootstrap)
    values(v_user_id,true) on conflict(user_id) do nothing;
    insert into public.game_saves(user_id,save_data,updated_at) values(v_user_id,v_next_save,v_now)
    on conflict(user_id) do nothing returning save_data,updated_at into v_saved_data,v_current_updated_at;
    if not found then
      select updated_at into v_current_updated_at from public.game_saves where user_id=v_user_id;
      return jsonb_build_object('ok',false,'conflict',true,'updated_at',v_current_updated_at);
    end if;
  else
    if p_expected_updated_at is null or v_current_updated_at is distinct from p_expected_updated_at then
      return jsonb_build_object('ok',false,'conflict',true,'updated_at',v_current_updated_at);
    end if;
    v_next_save:=coalesce(v_current_save,'{}'::jsonb)||v_safe_patch;
    if v_safe_potions is not null then
      v_next_save:=jsonb_set(v_next_save,'{potions}',
        coalesce(v_current_save->'potions','{}'::jsonb)||v_safe_potions,true);
    end if;
    if v_safe_patch ? 'equipped' and coalesce((v_current_save->'gloves'->>(v_safe_patch->>'equipped'))::integer,0)<=0 then
      v_next_save:=jsonb_set(v_next_save,'{equipped}',coalesce(v_current_save->'equipped','"g0"'::jsonb),true);
    end if;
    if v_safe_patch ? 'equippedPetUids' and (
      jsonb_typeof(v_safe_patch->'equippedPetUids') is distinct from 'array'
      or jsonb_array_length(v_safe_patch->'equippedPetUids')>3
      or exists(
        select 1 from jsonb_array_elements_text(v_safe_patch->'equippedPetUids') requested(uid)
        where not exists(select 1 from jsonb_array_elements(coalesce(v_current_save->'pets','[]'::jsonb)) owned(pet)
          where pet->>'uid'=requested.uid)
      )
    ) then
      v_next_save:=jsonb_set(v_next_save,'{equippedPetUids}',coalesce(v_current_save->'equippedPetUids','[]'::jsonb),true);
    end if;
  end if;

  v_effective_rolls:=greatest(
    coalesce(nullif(v_next_save->>'rolls','')::bigint,0),
    coalesce((select total_rolls from public.player_profiles where user_id=v_user_id),0)
  );
  v_next_save:=jsonb_set(v_next_save,'{rolls}',to_jsonb(v_effective_rolls),true);
  update public.game_saves set save_data=v_next_save,updated_at=v_now
   where user_id=v_user_id and (v_current_updated_at is null or updated_at=v_current_updated_at)
  returning save_data,updated_at into v_saved_data,v_current_updated_at;
  if not found then return jsonb_build_object('ok',false,'conflict',true,'updated_at',null); end if;

  insert into public.player_profiles(user_id,username,total_rolls,unique_dice,rarest_den,coins,
    pet_income_per_second,achievement_count,achievement_reached_at,last_seen,updated_at)
  values(v_user_id,coalesce(nullif(v_saved_data->>'name',''),'旅人'),v_effective_rolls,
    (select count(*)::integer from jsonb_object_keys(coalesce(v_saved_data->'first','{}'::jsonb))),
    coalesce(nullif(v_saved_data->'best'->>'den','')::bigint,0),
    greatest(0,coalesce(nullif(v_saved_data->>'coins','')::bigint,0)),
    greatest(0,coalesce(nullif(p_profile->>'pet_income_per_second','')::bigint,0)),
    greatest(0,coalesce(nullif(p_profile->>'achievement_count','')::integer,0)),
    nullif(p_profile->>'achievement_reached_at','')::timestamptz,v_now,v_now)
  on conflict(user_id) do update set
    username=excluded.username,total_rolls=greatest(public.player_profiles.total_rolls,excluded.total_rolls),
    unique_dice=excluded.unique_dice,rarest_den=greatest(public.player_profiles.rarest_den,excluded.rarest_den),
    coins=excluded.coins,pet_income_per_second=excluded.pet_income_per_second,
    achievement_count=excluded.achievement_count,achievement_reached_at=excluded.achievement_reached_at,
    last_seen=excluded.last_seen,updated_at=excluded.updated_at;

  return jsonb_build_object('ok',true,'conflict',false,'updated_at',v_current_updated_at,'total_rolls',v_effective_rolls);
end;
$function$;

revoke all on function public.sync_player_game_save_delta(timestamptz,jsonb,jsonb) from public,anon;
grant execute on function public.sync_player_game_save_delta(timestamptz,jsonb,jsonb) to authenticated;

comment on function public.roll_dice(uuid,text) is
  'T-0006 atomic server-authoritative CSPRNG roll. Result, inventory, counters, potion/skill consumption and rarest guild scoring commit together.';
comment on table private.player_roll_requests is
  'T-0006 idempotency ledger: one authoritative result per user/request UUID.';
 then (gs.save_data #>> '{potions,active,expiresAt}')::numeric else 0 end > extract(epoch from clock_timestamp())*1000
            then gs.save_data #>> '{potions,active,type}' end,
       case when gs.save_data #>> '{potions,active,type}' in ('luck1','luck2','luck3')
                  and coalesce(nullif(gs.save_data #>> '{potions,active,expiresAt}','')::numeric,0) > extract(epoch from clock_timestamp())*1000
            then to_timestamp((gs.save_data #>> '{potions,active,expiresAt}')::numeric/1000) end,
       case when gs.save_data #>> '{potions,activeSpeed,type}' in ('speed1','speed2')
                  and coalesce(nullif(gs.save_data #>> '{potions,activeSpeed,expiresAt}','')::numeric,0) > extract(epoch from clock_timestamp())*1000
            then gs.save_data #>> '{potions,activeSpeed,type}' end,
       case when gs.save_data #>> '{potions,activeSpeed,type}' in ('speed1','speed2')
                  and coalesce(nullif(gs.save_data #>> '{potions,activeSpeed,expiresAt}','')::numeric,0) > extract(epoch from clock_timestamp())*1000
            then to_timestamp((gs.save_data #>> '{potions,activeSpeed,expiresAt}')::numeric/1000) end,
       case when gs.save_data #>> '{potions,activeMoney,type}' in ('money1','money2')
                  and coalesce(nullif(gs.save_data #>> '{potions,activeMoney,expiresAt}','')::numeric,0) > extract(epoch from clock_timestamp())*1000
            then gs.save_data #>> '{potions,activeMoney,type}' end,
       case when gs.save_data #>> '{potions,activeMoney,type}' in ('money1','money2')
                  and coalesce(nullif(gs.save_data #>> '{potions,activeMoney,expiresAt}','')::numeric,0) > extract(epoch from clock_timestamp())*1000
            then to_timestamp((gs.save_data #>> '{potions,activeMoney,expiresAt}')::numeric/1000) end
  from public.game_saves gs
on conflict(user_id) do nothing;

create table if not exists private.player_roll_requests (
  user_id uuid not null references auth.users(id) on delete cascade,
  request_id uuid not null,
  result jsonb not null,
  created_at timestamptz not null default clock_timestamp(),
  primary key(user_id,request_id)
);
alter table private.player_roll_requests enable row level security;
revoke all on table private.player_roll_requests from public,anon,authenticated;

create or replace function private.roll_random_below(p_upper bigint)
returns bigint
language plpgsql
volatile
security definer
set search_path to ''
as $function$
declare
  v_bytes bytea;
  v_value bigint;
  v_limit numeric;
  v_i integer;
begin
  if p_upper is null or p_upper <= 0 then
    raise exception 'invalid_random_range' using errcode='22023';
  end if;
  v_limit := floor(72057594037927936::numeric / p_upper) * p_upper;
  loop
    v_bytes := extensions.gen_random_bytes(7);
    v_value := 0;
    for v_i in 0..6 loop
      v_value := v_value * 256 + get_byte(v_bytes,v_i);
    end loop;
    if v_value::numeric < v_limit then
      return mod(v_value,p_upper);
    end if;
  end loop;
end;
$function$;

create or replace function private.roll_weather_minute(p_minute bigint)
returns numeric
language plpgsql
immutable
set search_path to ''
as $function$
declare
  v_x bigint;
begin
  v_x := mod(p_minute,4294967296)::bigint # 2654435769;
  v_x := mod(((v_x # (v_x >> 16))::numeric * 569420461),4294967296)::bigint;
  v_x := mod(((v_x # (v_x >> 15))::numeric * 1935289751),4294967296)::bigint;
  v_x := (v_x # (v_x >> 15));
  return v_x::numeric / 4294967296::numeric;
end;
$function$;

create or replace function private.pet_weight_skill_multiplier(p_kg numeric)
returns numeric
language sql
immutable
set search_path to ''
as $function$
  select case
    when coalesce(p_kg,1)<100 then 1
    when p_kg<=200 then 1.2
    when p_kg<=500 then 1.5
    when p_kg<=1000 then 1.8
    when p_kg<=2000 then 2
    when p_kg<=5000 then 2.5
    when p_kg<=10000 then 2.8
    when p_kg<=40000 then 3
    when p_kg<=100000 then 3.5
    when p_kg<=500000 then 3.8
    when p_kg<=3000000 then 4
    else 4.5
  end;
$function$;

create or replace function private.refresh_player_potion_save(p_user_id uuid,p_save jsonb)
returns jsonb
language plpgsql
volatile
security definer
set search_path to ''
as $function$
declare
  v_potions jsonb := coalesce(p_save->'potions','{}'::jsonb);
  v_inventory jsonb := '{}'::jsonb;
  v_effect private.player_timed_potion_effects%rowtype;
  v_heaven private.player_heaven_potion_effects%rowtype;
  v_item record;
begin
  for v_item in
    select potion_id,quantity from private.player_potion_inventory where user_id=p_user_id
    union all
    select potion_id,quantity from private.player_heaven_potion_inventory where user_id=p_user_id
  loop
    v_inventory := jsonb_set(v_inventory,array[v_item.potion_id],to_jsonb(v_item.quantity),true);
  end loop;
  select * into v_effect from private.player_timed_potion_effects where user_id=p_user_id;
  select * into v_heaven from private.player_heaven_potion_effects where user_id=p_user_id;

  v_potions := jsonb_set(v_potions,'{inventory}',v_inventory,true);
  v_potions := jsonb_set(v_potions,'{active}',jsonb_build_object(
    'type',case when v_effect.luck_expires_at>clock_timestamp() then v_effect.luck_potion_id else '' end,
    'expiresAt',case when v_effect.luck_expires_at>clock_timestamp() then floor(extract(epoch from v_effect.luck_expires_at)*1000) else 0 end
  ),true);
  v_potions := jsonb_set(v_potions,'{activeSpeed}',jsonb_build_object(
    'type',case when v_effect.speed_expires_at>clock_timestamp() then v_effect.speed_potion_id else '' end,
    'expiresAt',case when v_effect.speed_expires_at>clock_timestamp() then floor(extract(epoch from v_effect.speed_expires_at)*1000) else 0 end
  ),true);
  v_potions := jsonb_set(v_potions,'{activeMoney}',jsonb_build_object(
    'type',case when v_effect.money_expires_at>clock_timestamp() then v_effect.money_potion_id else '' end,
    'expiresAt',case when v_effect.money_expires_at>clock_timestamp() then floor(extract(epoch from v_effect.money_expires_at)*1000) else 0 end
  ),true);
  v_potions := jsonb_set(v_potions,'{angelCharges}',to_jsonb(coalesce(v_heaven.remaining_rolls,0)),true);
  v_potions := jsonb_set(v_potions,'{angelMode}',to_jsonb(coalesce(v_heaven.potion_id,'')),true);
  return jsonb_set(coalesce(p_save,'{}'::jsonb),'{potions}',v_potions,true);
end;
$function$;

create or replace function public.get_player_potion_state()
returns jsonb
language plpgsql
stable
security definer
set search_path to ''
as $function$
declare v_uid uuid := auth.uid(); v_save jsonb; v_state jsonb; v_updated timestamptz;
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  select save_data,updated_at into v_save,v_updated from public.game_saves where user_id=v_uid;
  v_state := private.refresh_player_potion_save(v_uid,coalesce(v_save,'{}'::jsonb));
  return jsonb_build_object('potions',v_state->'potions','save_data',v_state,'updated_at',v_updated);
end;
$function$;

create or replace function public.craft_player_potion(p_potion_id text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_save jsonb;
  v_bag jsonb;
  v_potions jsonb;
  v_materials jsonb;
  v_recipe jsonb;
  v_item record;
  v_have integer;
  v_stash integer;
  v_need integer;
  v_take integer;
  v_updated timestamptz := clock_timestamp();
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  v_recipe := case p_potion_id
    when 'luck1' then '[{"id":"d5","qty":2}]'::jsonb
    when 'luck2' then '[{"id":"d7","qty":2},{"id":"d9","qty":1}]'::jsonb
    when 'luck3' then '[{"id":"d11","qty":2},{"id":"d14","qty":1}]'::jsonb
    when 'speed1' then '[{"id":"d7","qty":2}]'::jsonb
    when 'speed2' then '[{"id":"d9","qty":2},{"id":"d8","qty":1}]'::jsonb
    when 'money1' then '[{"id":"d8","qty":2},{"id":"d10","qty":1}]'::jsonb
    when 'money2' then '[{"id":"d11","qty":2},{"id":"d14","qty":1},{"id":"potion:money1","qty":1}]'::jsonb
    when 'angel1' then '[{"id":"d16","qty":2},{"id":"d17","qty":1}]'::jsonb
    when 'angel2' then '[{"id":"potion:angel1","qty":1},{"id":"potion:luck2","qty":10},{"id":"d18","qty":1}]'::jsonb
    when 'angel3' then '[{"id":"potion:angel2","qty":1},{"id":"d29","qty":1},{"id":"d19","qty":1}]'::jsonb
    else null
  end;
  if v_recipe is null then raise exception 'invalid_potion_recipe' using errcode='22023'; end if;

  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;
  if v_heaven_mode is not null then
    if v_charge<=1 then
      delete from private.player_heaven_potion_effects where user_id=v_uid;
    else
      update private.player_heaven_potion_effects set remaining_rolls=v_charge-1,updated_at=v_now where user_id=v_uid;
    end if;
  end if;

  v_bag := coalesce(v_save->'bag','{}'::jsonb);
  v_potions := coalesce(v_save->'potions','{}'::jsonb);
  v_materials := case when jsonb_typeof(v_potions->'materials')='object' then v_potions->'materials' else '{}'::jsonb end;

  for v_item in select * from jsonb_to_recordset(v_recipe) as x(id text,qty integer) loop
    if left(v_item.id,7)='potion:' then
      if right(v_item.id,length(v_item.id)-7) in ('angel1','angel2','angel3') then
        select quantity into v_have from private.player_heaven_potion_inventory
         where user_id=v_uid and potion_id=right(v_item.id,length(v_item.id)-7) for update;
      else
        select quantity into v_have from private.player_potion_inventory
         where user_id=v_uid and potion_id=right(v_item.id,length(v_item.id)-7) for update;
      end if;
      if coalesce(v_have,0)<v_item.qty then raise exception 'potion_material_insufficient' using errcode='22023'; end if;
    else
      v_have := coalesce(nullif(v_materials->>v_item.id,'')::integer,0)
              + coalesce(nullif(v_bag->>v_item.id,'')::integer,0);
      if v_have<v_item.qty then raise exception 'potion_material_insufficient' using errcode='22023'; end if;
    end if;
  end loop;

  for v_item in select * from jsonb_to_recordset(v_recipe) as x(id text,qty integer) loop
    if left(v_item.id,7)='potion:' then
      if right(v_item.id,length(v_item.id)-7) in ('angel1','angel2','angel3') then
        update private.player_heaven_potion_inventory
           set quantity=quantity-v_item.qty,updated_at=v_updated
         where user_id=v_uid and potion_id=right(v_item.id,length(v_item.id)-7);
      else
        update private.player_potion_inventory
           set quantity=quantity-v_item.qty,updated_at=v_updated
         where user_id=v_uid and potion_id=right(v_item.id,length(v_item.id)-7);
      end if;
    else
      v_stash := coalesce(nullif(v_materials->>v_item.id,'')::integer,0);
      v_take := least(v_stash,v_item.qty);
      v_need := v_item.qty-v_take;
      if v_take>0 then
        v_materials := case when v_stash=v_take then v_materials-v_item.id
          else jsonb_set(v_materials,array[v_item.id],to_jsonb(v_stash-v_take),true) end;
      end if;
      if v_need>0 then
        v_have := coalesce(nullif(v_bag->>v_item.id,'')::integer,0)-v_need;
        v_bag := case when v_have<=0 then v_bag-v_item.id
          else jsonb_set(v_bag,array[v_item.id],to_jsonb(v_have),true) end;
      end if;
    end if;
  end loop;

  if p_potion_id in ('angel1','angel2','angel3') then
    perform private.grant_player_heaven_potions(v_uid,p_potion_id,1);
  else
    insert into private.player_potion_inventory(user_id,potion_id,quantity,updated_at)
    values(v_uid,p_potion_id,1,v_updated)
    on conflict(user_id,potion_id) do update
      set quantity=private.player_potion_inventory.quantity+1,updated_at=excluded.updated_at
      where private.player_potion_inventory.quantity<100000;
    if not found then raise exception 'potion_inventory_limit' using errcode='22003'; end if;
  end if;

  v_save := jsonb_set(v_save,'{bag}',v_bag,true);
  v_potions := jsonb_set(v_potions,'{materials}',v_materials,true);
  v_save := jsonb_set(v_save,'{potions}',v_potions,true);
  v_save := private.refresh_player_potion_save(v_uid,v_save);
  v_save := jsonb_set(v_save,'{quest,craft}',to_jsonb(coalesce(nullif(v_save#>>'{quest,craft}','')::integer,0)+1),true);
  update public.game_saves set save_data=v_save,updated_at=v_updated where user_id=v_uid;
  return jsonb_build_object('ok',true,'save_data',v_save,'updated_at',v_updated);
end;
$function$;

create or replace function public.use_player_potion(p_potion_id text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_category text;
  v_expiry timestamptz;
  v_effect private.player_timed_potion_effects%rowtype;
  v_quantity integer;
  v_save jsonb;
  v_updated timestamptz := clock_timestamp();
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;
  v_category := case when p_potion_id in ('luck1','luck2','luck3') then 'luck'
                     when p_potion_id in ('speed1','speed2') then 'speed'
                     when p_potion_id in ('money1','money2') then 'money' end;
  if v_category is null then raise exception 'invalid_timed_potion' using errcode='22023'; end if;

  select quantity into v_quantity from private.player_potion_inventory
   where user_id=v_uid and potion_id=p_potion_id for update;
  if not found or v_quantity<1 then raise exception 'potion_not_owned' using errcode='22023'; end if;
  select * into v_effect from private.player_timed_potion_effects where user_id=v_uid for update;
  if not found then
    insert into private.player_timed_potion_effects(user_id) values(v_uid)
    on conflict(user_id) do nothing;
    select * into v_effect from private.player_timed_potion_effects where user_id=v_uid for update;
  end if;

  if v_category='luck' then
    v_expiry := case when v_effect.luck_potion_id=p_potion_id and v_effect.luck_expires_at>v_updated
      then v_effect.luck_expires_at else v_updated end + interval '5 minutes';
    update private.player_timed_potion_effects set luck_potion_id=p_potion_id,luck_expires_at=v_expiry,updated_at=v_updated where user_id=v_uid;
  elsif v_category='speed' then
    v_expiry := case when v_effect.speed_potion_id=p_potion_id and v_effect.speed_expires_at>v_updated
      then v_effect.speed_expires_at else v_updated end + interval '5 minutes';
    update private.player_timed_potion_effects set speed_potion_id=p_potion_id,speed_expires_at=v_expiry,updated_at=v_updated where user_id=v_uid;
  else
    v_expiry := case when v_effect.money_potion_id=p_potion_id and v_effect.money_expires_at>v_updated
      then v_effect.money_expires_at else v_updated end + interval '5 minutes';
    update private.player_timed_potion_effects set money_potion_id=p_potion_id,money_expires_at=v_expiry,updated_at=v_updated where user_id=v_uid;
  end if;
  update private.player_potion_inventory set quantity=quantity-1,updated_at=v_updated where user_id=v_uid and potion_id=p_potion_id;

  v_save := private.refresh_player_potion_save(v_uid,v_save);
  update public.game_saves set save_data=v_save,updated_at=v_updated where user_id=v_uid;
  return jsonb_build_object('ok',true,'potion_id',p_potion_id,'category',v_category,
    'expires_at',v_expiry,'save_data',v_save,'updated_at',v_updated);
end;
$function$;

create or replace function public.use_heaven_potion(p_potion_id text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_quantity integer;
  v_active_id text;
  v_activation jsonb;
  v_save jsonb;
  v_updated timestamptz := clock_timestamp();
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  if p_potion_id not in ('angel1','angel2','angel3') then raise exception 'invalid_heaven_potion' using errcode='22023'; end if;
  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;
  select quantity into v_quantity from private.player_heaven_potion_inventory
   where user_id=v_uid and potion_id=p_potion_id for update;
  if not found or v_quantity<1 then raise exception 'heaven_potion_not_owned' using errcode='22023'; end if;
  select potion_id into v_active_id from private.player_heaven_potion_effects where user_id=v_uid for update;
  if found and v_active_id<>p_potion_id then raise exception 'heaven_potion_already_active' using errcode='55000'; end if;
  update private.player_heaven_potion_inventory set quantity=quantity-1,updated_at=v_updated
   where user_id=v_uid and potion_id=p_potion_id;
  v_activation := private.activate_player_heaven_potion_effect(v_uid,p_potion_id,1);
  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;
  v_save := private.refresh_player_potion_save(v_uid,v_save);
  update public.game_saves set save_data=v_save,updated_at=v_updated where user_id=v_uid;
  return jsonb_build_object('ok',true,'potion_id',p_potion_id,
    'inventory_count',v_quantity-1,'remaining_rolls',(v_activation->>'remaining_rolls')::integer,
    'save_data',v_save,'updated_at',v_updated);
end;
$function$;

create or replace function public.roll_dice(p_request_id uuid,p_device_id text)
returns jsonb
language plpgsql
volatile
security definer
set search_path to ''
as $function$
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
  v_weather_bonus numeric;
  v_potion_multiplier numeric;
  v_item record;
  v_profile_name text;
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  if p_request_id is null then raise exception 'roll_request_id_required' using errcode='22023'; end if;
  if p_device_id is null or length(p_device_id)<8 or length(p_device_id)>128 then
    raise exception 'device_lock_required' using errcode='42501';
  end if;
  perform 1 from public.account_device_locks
   where user_id=v_uid and device_id=p_device_id
     and heartbeat_at>v_now-interval '45 seconds'
   for update;
  if not found then raise exception 'device_lock_expired' using errcode='42501'; end if;

  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;

  select result into v_existing from private.player_roll_requests
   where user_id=v_uid and request_id=p_request_id;
  if found then return v_existing || jsonb_build_object('duplicate',true); end if;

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

  select coalesce(max(nullif(a.details->>'multiplier','')::numeric),1)
    into v_coin_boost
    from public.admin_actions a
   where a.action_type='coin_boost'
     and a.created_at>v_now-interval '24 hours'
     and nullif(a.details->>'starts_at','')::timestamptz<=v_now
     and nullif(a.details->>'expires_at','')::timestamptz>v_now
     and (a.details->>'scope'='all'
       or (a.details->>'scope'='single' and a.details->>'target_user_id'=v_uid::text));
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
  v_heaven2 := v_heaven_mode in ('angel2','angel3');
  select greatest(coalesce(nullif(v_save->>'rolls','')::bigint,0),coalesce(total_rolls,0))+1
    into v_rolls from public.player_profiles where user_id=v_uid;
  if v_rolls is null then v_rolls:=greatest(0,coalesce(nullif(v_save->>'rolls','')::bigint,0))+1; end if;
  v_tenth := mod(v_rolls,10)=0;
  v_charge_bonus := case when coalesce(nullif(v_save->>'petSkillLuckCharges','')::integer,0)>0
    then greatest(0,coalesce(nullif(v_save->>'petSkillLuckBonus','')::integer,100)) else 0 end;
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
      ) order by e.ordinality),'[]'::jsonb)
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
      )) *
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

  v_auto_sold := not v_auto_collected
    and not (v_weather_key is not null and coalesce((v_save->>'autoDepositWeatherEnabled')::boolean,false)
      and exists(select 1 from jsonb_array_elements_text(coalesce(v_save->'autoDepositDice','[]'::jsonb)) x(id) where x.id=v_dice_id))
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
  insert into private.player_roll_requests(user_id,request_id,result,created_at)
  values(v_uid,p_request_id,v_result,v_now);
  return v_result;
end;
$function$;

revoke all on function private.roll_random_below(bigint) from public,anon,authenticated;
revoke all on function private.roll_weather_minute(bigint) from public,anon,authenticated;
revoke all on function private.pet_weight_skill_multiplier(numeric) from public,anon,authenticated;
revoke all on function private.refresh_player_potion_save(uuid,jsonb) from public,anon,authenticated;
grant usage on schema private to service_role;
grant execute on function private.roll_random_below(bigint) to service_role;
grant execute on function private.roll_weather_minute(bigint) to service_role;
grant execute on function private.pet_weight_skill_multiplier(numeric) to service_role;
grant execute on function private.refresh_player_potion_save(uuid,jsonb) to service_role;

revoke all on function public.get_player_potion_state() from public,anon,authenticated;
revoke all on function public.craft_player_potion(text) from public,anon,authenticated;
revoke all on function public.use_player_potion(text) from public,anon,authenticated;
revoke all on function public.use_heaven_potion(text) from public,anon,authenticated;
revoke all on function public.roll_dice(uuid,text) from public,anon,authenticated;
grant execute on function public.get_player_potion_state() to authenticated;
grant execute on function public.craft_player_potion(text) to authenticated;
grant execute on function public.use_player_potion(text) to authenticated;
grant execute on function public.use_heaven_potion(text) to authenticated;
grant execute on function public.roll_dice(uuid,text) to authenticated;

-- The full-save legacy RPC is no longer an allowed write path. All cloud clients use delta sync.
revoke all on function public.sync_player_game_save(timestamptz,jsonb,jsonb) from public,anon,authenticated;

-- Rebuild the delta save boundary so only preferences may be client-patched. Roll results,
-- inventory, currency, pet ownership, potion inventory/effects and skill charges are server-owned.
create or replace function public.sync_player_game_save_delta(
  p_expected_updated_at timestamptz,
  p_save_patch jsonb,
  p_profile jsonb
)
returns jsonb
language plpgsql
security definer
set search_path to 'public','pg_temp'
as $function$
declare
  v_user_id uuid := auth.uid();
  v_now timestamptz := clock_timestamp();
  v_current_updated_at timestamptz;
  v_current_save jsonb;
  v_next_save jsonb;
  v_saved_data jsonb;
  v_safe_patch jsonb;
  v_safe_potions jsonb;
  v_effective_rolls bigint;
begin
  if v_user_id is null then raise exception 'Authentication required' using errcode='42501'; end if;
  if jsonb_typeof(p_save_patch) is distinct from 'object'
     or jsonb_typeof(p_profile) is distinct from 'object' then
    raise exception 'Invalid save patch' using errcode='22023';
  end if;
  if exists(select 1 from jsonb_object_keys(p_save_patch) k(key) where key not in (
    'dumplingWeatherRewardClaimed','pets','equippedPetUids','petDiscovered','rollHistory',
    'petSkillLuckCharges','petSkillLuckBonus','petSkillDaily','petSkillLogin','petSkillSpeed',
    'name','joined','rolls','bag','bagCapacity','first','rollCounts','lockedDice','gloves',
    'equipped','items','equippedItem','best','coins','currencyVersion','adminGrantApplied',
    'autoSellThreshold','autoDeleteDice','autoSold','autoDepositWeatherEnabled','autoDepositThreshold',
    'autoDepositDice','questDate','quest','dailyQuestCompletions','weatherConvertAt','achievements',
    'achievementRulesVersion','potions','petAutoSellRarities','halloweenUnlocked','dailyShop',
    'giftCoins','purchasedEventEggs','moneyPotionRemainder','moneyPotionRemainder'
  )) then raise exception 'Save patch contains unsupported fields' using errcode='22023'; end if;
  if exists(select 1 from jsonb_object_keys(p_profile) k(key) where key not in (
    'username','unique_dice','rarest_den','pet_income_per_second','achievement_count','achievement_reached_at'
  )) then raise exception 'Profile patch contains unsupported fields' using errcode='22023'; end if;
  if pg_column_size(p_save_patch)>2097152 then raise exception 'Save patch is too large' using errcode='22023'; end if;

  v_safe_patch:=p_save_patch-array[
    'dumplingWeatherRewardClaimed','pets','petDiscovered','potions','petSkillLuckCharges',
    'petSkillLuckBonus','petSkillDaily','petSkillLogin','petSkillSpeed','rolls','bag','first',
    'rollCounts','gloves','items','equippedItem','best','coins','currencyVersion','adminGrantApplied',
    'autoSold','giftCoins','purchasedEventEggs','halloweenUnlocked','moneyPotionRemainder'
  ]::text[];
  if p_save_patch ? 'potions' then
    v_safe_potions:=coalesce(p_save_patch->'potions','{}'::jsonb)
      - array['inventory','materials','active','activeSpeed','activeMoney','angelCharges','angelMode']::text[];
  else
    v_safe_potions:=null;
  end if;

  select save_data,updated_at into v_current_save,v_current_updated_at
    from public.game_saves where user_id=v_user_id for update;

  if not found then
    if p_expected_updated_at is not null then
      return jsonb_build_object('ok',false,'conflict',true,'updated_at',null);
    end if;
    -- New cloud accounts begin with a clean server-issued baseline. Local snapshots
    -- cannot bootstrap dice, coins, pets, equipment, potion inventory or roll counts.
    v_next_save:=jsonb_build_object(
      'bag','{}'::jsonb,'rolls',0,'coins',0,'first','{}'::jsonb,'rollCounts','{}'::jsonb,
      'best','{}'::jsonb,'gloves',jsonb_build_object('g0',1),'equipped','g0',
      'pets','[]'::jsonb,'equippedPetUids','[]'::jsonb,'petSkillLuckCharges',0,
      'petSkillLuckBonus',0,'petSkillDaily',jsonb_build_object('date',(v_now at time zone 'Asia/Taipei')::date,'s4',0,'s5',0),
      'potions',jsonb_build_object('inventory','{}'::jsonb,'materials','{}'::jsonb,
        'active',jsonb_build_object('type','','expiresAt',0),
        'activeSpeed',jsonb_build_object('type','','expiresAt',0),
        'activeMoney',jsonb_build_object('type','','expiresAt',0),'angelCharges',0,'angelMode',''),
      'bagCapacity',35
    ) || (v_safe_patch-array['equipped','equippedPetUids']::text[]);
    if v_safe_potions is not null then
      v_next_save:=jsonb_set(v_next_save,'{potions}',coalesce(v_next_save->'potions','{}'::jsonb)||v_safe_potions,true);
    end if;
    insert into private.player_roll_authority(user_id,legacy_bootstrap)
    values(v_user_id,true) on conflict(user_id) do nothing;
    insert into public.game_saves(user_id,save_data,updated_at) values(v_user_id,v_next_save,v_now)
    on conflict(user_id) do nothing returning save_data,updated_at into v_saved_data,v_current_updated_at;
    if not found then
      select updated_at into v_current_updated_at from public.game_saves where user_id=v_user_id;
      return jsonb_build_object('ok',false,'conflict',true,'updated_at',v_current_updated_at);
    end if;
  else
    if p_expected_updated_at is null or v_current_updated_at is distinct from p_expected_updated_at then
      return jsonb_build_object('ok',false,'conflict',true,'updated_at',v_current_updated_at);
    end if;
    v_next_save:=coalesce(v_current_save,'{}'::jsonb)||v_safe_patch;
    if v_safe_potions is not null then
      v_next_save:=jsonb_set(v_next_save,'{potions}',
        coalesce(v_current_save->'potions','{}'::jsonb)||v_safe_potions,true);
    end if;
    if v_safe_patch ? 'equipped' and coalesce((v_current_save->'gloves'->>(v_safe_patch->>'equipped'))::integer,0)<=0 then
      v_next_save:=jsonb_set(v_next_save,'{equipped}',coalesce(v_current_save->'equipped','"g0"'::jsonb),true);
    end if;
    if v_safe_patch ? 'equippedPetUids' and (
      jsonb_typeof(v_safe_patch->'equippedPetUids') is distinct from 'array'
      or jsonb_array_length(v_safe_patch->'equippedPetUids')>3
      or exists(
        select 1 from jsonb_array_elements_text(v_safe_patch->'equippedPetUids') requested(uid)
        where not exists(select 1 from jsonb_array_elements(coalesce(v_current_save->'pets','[]'::jsonb)) owned(pet)
          where pet->>'uid'=requested.uid)
      )
    ) then
      v_next_save:=jsonb_set(v_next_save,'{equippedPetUids}',coalesce(v_current_save->'equippedPetUids','[]'::jsonb),true);
    end if;
  end if;

  v_effective_rolls:=greatest(
    coalesce(nullif(v_next_save->>'rolls','')::bigint,0),
    coalesce((select total_rolls from public.player_profiles where user_id=v_user_id),0)
  );
  v_next_save:=jsonb_set(v_next_save,'{rolls}',to_jsonb(v_effective_rolls),true);
  update public.game_saves set save_data=v_next_save,updated_at=v_now
   where user_id=v_user_id and (v_current_updated_at is null or updated_at=v_current_updated_at)
  returning save_data,updated_at into v_saved_data,v_current_updated_at;
  if not found then return jsonb_build_object('ok',false,'conflict',true,'updated_at',null); end if;

  insert into public.player_profiles(user_id,username,total_rolls,unique_dice,rarest_den,coins,
    pet_income_per_second,achievement_count,achievement_reached_at,last_seen,updated_at)
  values(v_user_id,coalesce(nullif(v_saved_data->>'name',''),'旅人'),v_effective_rolls,
    (select count(*)::integer from jsonb_object_keys(coalesce(v_saved_data->'first','{}'::jsonb))),
    coalesce(nullif(v_saved_data->'best'->>'den','')::bigint,0),
    greatest(0,coalesce(nullif(v_saved_data->>'coins','')::bigint,0)),
    greatest(0,coalesce(nullif(p_profile->>'pet_income_per_second','')::bigint,0)),
    greatest(0,coalesce(nullif(p_profile->>'achievement_count','')::integer,0)),
    nullif(p_profile->>'achievement_reached_at','')::timestamptz,v_now,v_now)
  on conflict(user_id) do update set
    username=excluded.username,total_rolls=greatest(public.player_profiles.total_rolls,excluded.total_rolls),
    unique_dice=excluded.unique_dice,rarest_den=greatest(public.player_profiles.rarest_den,excluded.rarest_den),
    coins=excluded.coins,pet_income_per_second=excluded.pet_income_per_second,
    achievement_count=excluded.achievement_count,achievement_reached_at=excluded.achievement_reached_at,
    last_seen=excluded.last_seen,updated_at=excluded.updated_at;

  return jsonb_build_object('ok',true,'conflict',false,'updated_at',v_current_updated_at,'total_rolls',v_effective_rolls);
end;
$function$;

revoke all on function public.sync_player_game_save_delta(timestamptz,jsonb,jsonb) from public,anon;
grant execute on function public.sync_player_game_save_delta(timestamptz,jsonb,jsonb) to authenticated;

comment on function public.roll_dice(uuid,text) is
  'T-0006 atomic server-authoritative CSPRNG roll. Result, inventory, counters, potion/skill consumption and rarest guild scoring commit together.';
comment on table private.player_roll_requests is
  'T-0006 idempotency ledger: one authoritative result per user/request UUID.';
 then (gs.save_data #>> '{potions,activeSpeed,expiresAt}')::numeric else 0 end > extract(epoch from clock_timestamp())*1000
            then gs.save_data #>> '{potions,activeSpeed,type}' end,
       case when gs.save_data #>> '{potions,activeSpeed,type}' in ('speed1','speed2')
                  and coalesce(nullif(gs.save_data #>> '{potions,activeSpeed,expiresAt}','')::numeric,0) > extract(epoch from clock_timestamp())*1000
            then to_timestamp((gs.save_data #>> '{potions,activeSpeed,expiresAt}')::numeric/1000) end,
       case when gs.save_data #>> '{potions,activeMoney,type}' in ('money1','money2')
                  and coalesce(nullif(gs.save_data #>> '{potions,activeMoney,expiresAt}','')::numeric,0) > extract(epoch from clock_timestamp())*1000
            then gs.save_data #>> '{potions,activeMoney,type}' end,
       case when gs.save_data #>> '{potions,activeMoney,type}' in ('money1','money2')
                  and coalesce(nullif(gs.save_data #>> '{potions,activeMoney,expiresAt}','')::numeric,0) > extract(epoch from clock_timestamp())*1000
            then to_timestamp((gs.save_data #>> '{potions,activeMoney,expiresAt}')::numeric/1000) end
  from public.game_saves gs
on conflict(user_id) do nothing;

create table if not exists private.player_roll_requests (
  user_id uuid not null references auth.users(id) on delete cascade,
  request_id uuid not null,
  result jsonb not null,
  created_at timestamptz not null default clock_timestamp(),
  primary key(user_id,request_id)
);
alter table private.player_roll_requests enable row level security;
revoke all on table private.player_roll_requests from public,anon,authenticated;

create or replace function private.roll_random_below(p_upper bigint)
returns bigint
language plpgsql
volatile
security definer
set search_path to ''
as $function$
declare
  v_bytes bytea;
  v_value bigint;
  v_limit numeric;
  v_i integer;
begin
  if p_upper is null or p_upper <= 0 then
    raise exception 'invalid_random_range' using errcode='22023';
  end if;
  v_limit := floor(72057594037927936::numeric / p_upper) * p_upper;
  loop
    v_bytes := extensions.gen_random_bytes(7);
    v_value := 0;
    for v_i in 0..6 loop
      v_value := v_value * 256 + get_byte(v_bytes,v_i);
    end loop;
    if v_value::numeric < v_limit then
      return mod(v_value,p_upper);
    end if;
  end loop;
end;
$function$;

create or replace function private.roll_weather_minute(p_minute bigint)
returns numeric
language plpgsql
immutable
set search_path to ''
as $function$
declare
  v_x bigint;
begin
  v_x := mod(p_minute,4294967296)::bigint # 2654435769;
  v_x := mod(((v_x # (v_x >> 16))::numeric * 569420461),4294967296)::bigint;
  v_x := mod(((v_x # (v_x >> 15))::numeric * 1935289751),4294967296)::bigint;
  v_x := (v_x # (v_x >> 15));
  return v_x::numeric / 4294967296::numeric;
end;
$function$;

create or replace function private.pet_weight_skill_multiplier(p_kg numeric)
returns numeric
language sql
immutable
set search_path to ''
as $function$
  select case
    when coalesce(p_kg,1)<100 then 1
    when p_kg<=200 then 1.2
    when p_kg<=500 then 1.5
    when p_kg<=1000 then 1.8
    when p_kg<=2000 then 2
    when p_kg<=5000 then 2.5
    when p_kg<=10000 then 2.8
    when p_kg<=40000 then 3
    when p_kg<=100000 then 3.5
    when p_kg<=500000 then 3.8
    when p_kg<=3000000 then 4
    else 4.5
  end;
$function$;

create or replace function private.refresh_player_potion_save(p_user_id uuid,p_save jsonb)
returns jsonb
language plpgsql
volatile
security definer
set search_path to ''
as $function$
declare
  v_potions jsonb := coalesce(p_save->'potions','{}'::jsonb);
  v_inventory jsonb := '{}'::jsonb;
  v_effect private.player_timed_potion_effects%rowtype;
  v_heaven private.player_heaven_potion_effects%rowtype;
  v_item record;
begin
  for v_item in
    select potion_id,quantity from private.player_potion_inventory where user_id=p_user_id
    union all
    select potion_id,quantity from private.player_heaven_potion_inventory where user_id=p_user_id
  loop
    v_inventory := jsonb_set(v_inventory,array[v_item.potion_id],to_jsonb(v_item.quantity),true);
  end loop;
  select * into v_effect from private.player_timed_potion_effects where user_id=p_user_id;
  select * into v_heaven from private.player_heaven_potion_effects where user_id=p_user_id;

  v_potions := jsonb_set(v_potions,'{inventory}',v_inventory,true);
  v_potions := jsonb_set(v_potions,'{active}',jsonb_build_object(
    'type',case when v_effect.luck_expires_at>clock_timestamp() then v_effect.luck_potion_id else '' end,
    'expiresAt',case when v_effect.luck_expires_at>clock_timestamp() then floor(extract(epoch from v_effect.luck_expires_at)*1000) else 0 end
  ),true);
  v_potions := jsonb_set(v_potions,'{activeSpeed}',jsonb_build_object(
    'type',case when v_effect.speed_expires_at>clock_timestamp() then v_effect.speed_potion_id else '' end,
    'expiresAt',case when v_effect.speed_expires_at>clock_timestamp() then floor(extract(epoch from v_effect.speed_expires_at)*1000) else 0 end
  ),true);
  v_potions := jsonb_set(v_potions,'{activeMoney}',jsonb_build_object(
    'type',case when v_effect.money_expires_at>clock_timestamp() then v_effect.money_potion_id else '' end,
    'expiresAt',case when v_effect.money_expires_at>clock_timestamp() then floor(extract(epoch from v_effect.money_expires_at)*1000) else 0 end
  ),true);
  v_potions := jsonb_set(v_potions,'{angelCharges}',to_jsonb(coalesce(v_heaven.remaining_rolls,0)),true);
  v_potions := jsonb_set(v_potions,'{angelMode}',to_jsonb(coalesce(v_heaven.potion_id,'')),true);
  return jsonb_set(coalesce(p_save,'{}'::jsonb),'{potions}',v_potions,true);
end;
$function$;

create or replace function public.get_player_potion_state()
returns jsonb
language plpgsql
stable
security definer
set search_path to ''
as $function$
declare v_uid uuid := auth.uid(); v_save jsonb; v_state jsonb; v_updated timestamptz;
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  select save_data,updated_at into v_save,v_updated from public.game_saves where user_id=v_uid;
  v_state := private.refresh_player_potion_save(v_uid,coalesce(v_save,'{}'::jsonb));
  return jsonb_build_object('potions',v_state->'potions','save_data',v_state,'updated_at',v_updated);
end;
$function$;

create or replace function public.craft_player_potion(p_potion_id text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_save jsonb;
  v_bag jsonb;
  v_potions jsonb;
  v_materials jsonb;
  v_recipe jsonb;
  v_item record;
  v_have integer;
  v_stash integer;
  v_need integer;
  v_take integer;
  v_updated timestamptz := clock_timestamp();
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  v_recipe := case p_potion_id
    when 'luck1' then '[{"id":"d5","qty":2}]'::jsonb
    when 'luck2' then '[{"id":"d7","qty":2},{"id":"d9","qty":1}]'::jsonb
    when 'luck3' then '[{"id":"d11","qty":2},{"id":"d14","qty":1}]'::jsonb
    when 'speed1' then '[{"id":"d7","qty":2}]'::jsonb
    when 'speed2' then '[{"id":"d9","qty":2},{"id":"d8","qty":1}]'::jsonb
    when 'money1' then '[{"id":"d8","qty":2},{"id":"d10","qty":1}]'::jsonb
    when 'money2' then '[{"id":"d11","qty":2},{"id":"d14","qty":1},{"id":"potion:money1","qty":1}]'::jsonb
    when 'angel1' then '[{"id":"d16","qty":2},{"id":"d17","qty":1}]'::jsonb
    when 'angel2' then '[{"id":"potion:angel1","qty":1},{"id":"potion:luck2","qty":10},{"id":"d18","qty":1}]'::jsonb
    when 'angel3' then '[{"id":"potion:angel2","qty":1},{"id":"d29","qty":1},{"id":"d19","qty":1}]'::jsonb
    else null
  end;
  if v_recipe is null then raise exception 'invalid_potion_recipe' using errcode='22023'; end if;

  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;
  if v_heaven_mode is not null then
    if v_charge<=1 then
      delete from private.player_heaven_potion_effects where user_id=v_uid;
    else
      update private.player_heaven_potion_effects set remaining_rolls=v_charge-1,updated_at=v_now where user_id=v_uid;
    end if;
  end if;

  v_bag := coalesce(v_save->'bag','{}'::jsonb);
  v_potions := coalesce(v_save->'potions','{}'::jsonb);
  v_materials := case when jsonb_typeof(v_potions->'materials')='object' then v_potions->'materials' else '{}'::jsonb end;

  for v_item in select * from jsonb_to_recordset(v_recipe) as x(id text,qty integer) loop
    if left(v_item.id,7)='potion:' then
      if right(v_item.id,length(v_item.id)-7) in ('angel1','angel2','angel3') then
        select quantity into v_have from private.player_heaven_potion_inventory
         where user_id=v_uid and potion_id=right(v_item.id,length(v_item.id)-7) for update;
      else
        select quantity into v_have from private.player_potion_inventory
         where user_id=v_uid and potion_id=right(v_item.id,length(v_item.id)-7) for update;
      end if;
      if coalesce(v_have,0)<v_item.qty then raise exception 'potion_material_insufficient' using errcode='22023'; end if;
    else
      v_have := coalesce(nullif(v_materials->>v_item.id,'')::integer,0)
              + coalesce(nullif(v_bag->>v_item.id,'')::integer,0);
      if v_have<v_item.qty then raise exception 'potion_material_insufficient' using errcode='22023'; end if;
    end if;
  end loop;

  for v_item in select * from jsonb_to_recordset(v_recipe) as x(id text,qty integer) loop
    if left(v_item.id,7)='potion:' then
      if right(v_item.id,length(v_item.id)-7) in ('angel1','angel2','angel3') then
        update private.player_heaven_potion_inventory
           set quantity=quantity-v_item.qty,updated_at=v_updated
         where user_id=v_uid and potion_id=right(v_item.id,length(v_item.id)-7);
      else
        update private.player_potion_inventory
           set quantity=quantity-v_item.qty,updated_at=v_updated
         where user_id=v_uid and potion_id=right(v_item.id,length(v_item.id)-7);
      end if;
    else
      v_stash := coalesce(nullif(v_materials->>v_item.id,'')::integer,0);
      v_take := least(v_stash,v_item.qty);
      v_need := v_item.qty-v_take;
      if v_take>0 then
        v_materials := case when v_stash=v_take then v_materials-v_item.id
          else jsonb_set(v_materials,array[v_item.id],to_jsonb(v_stash-v_take),true) end;
      end if;
      if v_need>0 then
        v_have := coalesce(nullif(v_bag->>v_item.id,'')::integer,0)-v_need;
        v_bag := case when v_have<=0 then v_bag-v_item.id
          else jsonb_set(v_bag,array[v_item.id],to_jsonb(v_have),true) end;
      end if;
    end if;
  end loop;

  if p_potion_id in ('angel1','angel2','angel3') then
    perform private.grant_player_heaven_potions(v_uid,p_potion_id,1);
  else
    insert into private.player_potion_inventory(user_id,potion_id,quantity,updated_at)
    values(v_uid,p_potion_id,1,v_updated)
    on conflict(user_id,potion_id) do update
      set quantity=private.player_potion_inventory.quantity+1,updated_at=excluded.updated_at
      where private.player_potion_inventory.quantity<100000;
    if not found then raise exception 'potion_inventory_limit' using errcode='22003'; end if;
  end if;

  v_save := jsonb_set(v_save,'{bag}',v_bag,true);
  v_potions := jsonb_set(v_potions,'{materials}',v_materials,true);
  v_save := jsonb_set(v_save,'{potions}',v_potions,true);
  v_save := private.refresh_player_potion_save(v_uid,v_save);
  v_save := jsonb_set(v_save,'{quest,craft}',to_jsonb(coalesce(nullif(v_save#>>'{quest,craft}','')::integer,0)+1),true);
  update public.game_saves set save_data=v_save,updated_at=v_updated where user_id=v_uid;
  return jsonb_build_object('ok',true,'save_data',v_save,'updated_at',v_updated);
end;
$function$;

create or replace function public.use_player_potion(p_potion_id text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_category text;
  v_expiry timestamptz;
  v_effect private.player_timed_potion_effects%rowtype;
  v_quantity integer;
  v_save jsonb;
  v_updated timestamptz := clock_timestamp();
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;
  v_category := case when p_potion_id in ('luck1','luck2','luck3') then 'luck'
                     when p_potion_id in ('speed1','speed2') then 'speed'
                     when p_potion_id in ('money1','money2') then 'money' end;
  if v_category is null then raise exception 'invalid_timed_potion' using errcode='22023'; end if;

  select quantity into v_quantity from private.player_potion_inventory
   where user_id=v_uid and potion_id=p_potion_id for update;
  if not found or v_quantity<1 then raise exception 'potion_not_owned' using errcode='22023'; end if;
  select * into v_effect from private.player_timed_potion_effects where user_id=v_uid for update;
  if not found then
    insert into private.player_timed_potion_effects(user_id) values(v_uid)
    on conflict(user_id) do nothing;
    select * into v_effect from private.player_timed_potion_effects where user_id=v_uid for update;
  end if;

  if v_category='luck' then
    v_expiry := case when v_effect.luck_potion_id=p_potion_id and v_effect.luck_expires_at>v_updated
      then v_effect.luck_expires_at else v_updated end + interval '5 minutes';
    update private.player_timed_potion_effects set luck_potion_id=p_potion_id,luck_expires_at=v_expiry,updated_at=v_updated where user_id=v_uid;
  elsif v_category='speed' then
    v_expiry := case when v_effect.speed_potion_id=p_potion_id and v_effect.speed_expires_at>v_updated
      then v_effect.speed_expires_at else v_updated end + interval '5 minutes';
    update private.player_timed_potion_effects set speed_potion_id=p_potion_id,speed_expires_at=v_expiry,updated_at=v_updated where user_id=v_uid;
  else
    v_expiry := case when v_effect.money_potion_id=p_potion_id and v_effect.money_expires_at>v_updated
      then v_effect.money_expires_at else v_updated end + interval '5 minutes';
    update private.player_timed_potion_effects set money_potion_id=p_potion_id,money_expires_at=v_expiry,updated_at=v_updated where user_id=v_uid;
  end if;
  update private.player_potion_inventory set quantity=quantity-1,updated_at=v_updated where user_id=v_uid and potion_id=p_potion_id;

  v_save := private.refresh_player_potion_save(v_uid,v_save);
  update public.game_saves set save_data=v_save,updated_at=v_updated where user_id=v_uid;
  return jsonb_build_object('ok',true,'potion_id',p_potion_id,'category',v_category,
    'expires_at',v_expiry,'save_data',v_save,'updated_at',v_updated);
end;
$function$;

create or replace function public.use_heaven_potion(p_potion_id text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_quantity integer;
  v_active_id text;
  v_activation jsonb;
  v_save jsonb;
  v_updated timestamptz := clock_timestamp();
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  if p_potion_id not in ('angel1','angel2','angel3') then raise exception 'invalid_heaven_potion' using errcode='22023'; end if;
  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;
  select quantity into v_quantity from private.player_heaven_potion_inventory
   where user_id=v_uid and potion_id=p_potion_id for update;
  if not found or v_quantity<1 then raise exception 'heaven_potion_not_owned' using errcode='22023'; end if;
  select potion_id into v_active_id from private.player_heaven_potion_effects where user_id=v_uid for update;
  if found and v_active_id<>p_potion_id then raise exception 'heaven_potion_already_active' using errcode='55000'; end if;
  update private.player_heaven_potion_inventory set quantity=quantity-1,updated_at=v_updated
   where user_id=v_uid and potion_id=p_potion_id;
  v_activation := private.activate_player_heaven_potion_effect(v_uid,p_potion_id,1);
  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;
  v_save := private.refresh_player_potion_save(v_uid,v_save);
  update public.game_saves set save_data=v_save,updated_at=v_updated where user_id=v_uid;
  return jsonb_build_object('ok',true,'potion_id',p_potion_id,
    'inventory_count',v_quantity-1,'remaining_rolls',(v_activation->>'remaining_rolls')::integer,
    'save_data',v_save,'updated_at',v_updated);
end;
$function$;

create or replace function public.roll_dice(p_request_id uuid,p_device_id text)
returns jsonb
language plpgsql
volatile
security definer
set search_path to ''
as $function$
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
  v_weather_bonus numeric;
  v_potion_multiplier numeric;
  v_item record;
  v_profile_name text;
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  if p_request_id is null then raise exception 'roll_request_id_required' using errcode='22023'; end if;
  if p_device_id is null or length(p_device_id)<8 or length(p_device_id)>128 then
    raise exception 'device_lock_required' using errcode='42501';
  end if;
  perform 1 from public.account_device_locks
   where user_id=v_uid and device_id=p_device_id
     and heartbeat_at>v_now-interval '45 seconds'
   for update;
  if not found then raise exception 'device_lock_expired' using errcode='42501'; end if;

  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;

  select result into v_existing from private.player_roll_requests
   where user_id=v_uid and request_id=p_request_id;
  if found then return v_existing || jsonb_build_object('duplicate',true); end if;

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

  select coalesce(max(nullif(a.details->>'multiplier','')::numeric),1)
    into v_coin_boost
    from public.admin_actions a
   where a.action_type='coin_boost'
     and a.created_at>v_now-interval '24 hours'
     and nullif(a.details->>'starts_at','')::timestamptz<=v_now
     and nullif(a.details->>'expires_at','')::timestamptz>v_now
     and (a.details->>'scope'='all'
       or (a.details->>'scope'='single' and a.details->>'target_user_id'=v_uid::text));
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
  v_heaven2 := v_heaven_mode in ('angel2','angel3');
  select greatest(coalesce(nullif(v_save->>'rolls','')::bigint,0),coalesce(total_rolls,0))+1
    into v_rolls from public.player_profiles where user_id=v_uid;
  if v_rolls is null then v_rolls:=greatest(0,coalesce(nullif(v_save->>'rolls','')::bigint,0))+1; end if;
  v_tenth := mod(v_rolls,10)=0;
  v_charge_bonus := case when coalesce(nullif(v_save->>'petSkillLuckCharges','')::integer,0)>0
    then greatest(0,coalesce(nullif(v_save->>'petSkillLuckBonus','')::integer,100)) else 0 end;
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
      ) order by e.ordinality),'[]'::jsonb)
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
      )) *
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

  v_auto_sold := not v_auto_collected
    and not (v_weather_key is not null and coalesce((v_save->>'autoDepositWeatherEnabled')::boolean,false)
      and exists(select 1 from jsonb_array_elements_text(coalesce(v_save->'autoDepositDice','[]'::jsonb)) x(id) where x.id=v_dice_id))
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
  insert into private.player_roll_requests(user_id,request_id,result,created_at)
  values(v_uid,p_request_id,v_result,v_now);
  return v_result;
end;
$function$;

revoke all on function private.roll_random_below(bigint) from public,anon,authenticated;
revoke all on function private.roll_weather_minute(bigint) from public,anon,authenticated;
revoke all on function private.pet_weight_skill_multiplier(numeric) from public,anon,authenticated;
revoke all on function private.refresh_player_potion_save(uuid,jsonb) from public,anon,authenticated;
grant usage on schema private to service_role;
grant execute on function private.roll_random_below(bigint) to service_role;
grant execute on function private.roll_weather_minute(bigint) to service_role;
grant execute on function private.pet_weight_skill_multiplier(numeric) to service_role;
grant execute on function private.refresh_player_potion_save(uuid,jsonb) to service_role;

revoke all on function public.get_player_potion_state() from public,anon,authenticated;
revoke all on function public.craft_player_potion(text) from public,anon,authenticated;
revoke all on function public.use_player_potion(text) from public,anon,authenticated;
revoke all on function public.use_heaven_potion(text) from public,anon,authenticated;
revoke all on function public.roll_dice(uuid,text) from public,anon,authenticated;
grant execute on function public.get_player_potion_state() to authenticated;
grant execute on function public.craft_player_potion(text) to authenticated;
grant execute on function public.use_player_potion(text) to authenticated;
grant execute on function public.use_heaven_potion(text) to authenticated;
grant execute on function public.roll_dice(uuid,text) to authenticated;

-- The full-save legacy RPC is no longer an allowed write path. All cloud clients use delta sync.
revoke all on function public.sync_player_game_save(timestamptz,jsonb,jsonb) from public,anon,authenticated;

-- Rebuild the delta save boundary so only preferences may be client-patched. Roll results,
-- inventory, currency, pet ownership, potion inventory/effects and skill charges are server-owned.
create or replace function public.sync_player_game_save_delta(
  p_expected_updated_at timestamptz,
  p_save_patch jsonb,
  p_profile jsonb
)
returns jsonb
language plpgsql
security definer
set search_path to 'public','pg_temp'
as $function$
declare
  v_user_id uuid := auth.uid();
  v_now timestamptz := clock_timestamp();
  v_current_updated_at timestamptz;
  v_current_save jsonb;
  v_next_save jsonb;
  v_saved_data jsonb;
  v_safe_patch jsonb;
  v_safe_potions jsonb;
  v_effective_rolls bigint;
begin
  if v_user_id is null then raise exception 'Authentication required' using errcode='42501'; end if;
  if jsonb_typeof(p_save_patch) is distinct from 'object'
     or jsonb_typeof(p_profile) is distinct from 'object' then
    raise exception 'Invalid save patch' using errcode='22023';
  end if;
  if exists(select 1 from jsonb_object_keys(p_save_patch) k(key) where key not in (
    'dumplingWeatherRewardClaimed','pets','equippedPetUids','petDiscovered','rollHistory',
    'petSkillLuckCharges','petSkillLuckBonus','petSkillDaily','petSkillLogin','petSkillSpeed',
    'name','joined','rolls','bag','bagCapacity','first','rollCounts','lockedDice','gloves',
    'equipped','items','equippedItem','best','coins','currencyVersion','adminGrantApplied',
    'autoSellThreshold','autoDeleteDice','autoSold','autoDepositWeatherEnabled','autoDepositThreshold',
    'autoDepositDice','questDate','quest','dailyQuestCompletions','weatherConvertAt','achievements',
    'achievementRulesVersion','potions','petAutoSellRarities','halloweenUnlocked','dailyShop',
    'giftCoins','purchasedEventEggs','moneyPotionRemainder','moneyPotionRemainder'
  )) then raise exception 'Save patch contains unsupported fields' using errcode='22023'; end if;
  if exists(select 1 from jsonb_object_keys(p_profile) k(key) where key not in (
    'username','unique_dice','rarest_den','pet_income_per_second','achievement_count','achievement_reached_at'
  )) then raise exception 'Profile patch contains unsupported fields' using errcode='22023'; end if;
  if pg_column_size(p_save_patch)>2097152 then raise exception 'Save patch is too large' using errcode='22023'; end if;

  v_safe_patch:=p_save_patch-array[
    'dumplingWeatherRewardClaimed','pets','petDiscovered','potions','petSkillLuckCharges',
    'petSkillLuckBonus','petSkillDaily','petSkillLogin','petSkillSpeed','rolls','bag','first',
    'rollCounts','gloves','items','equippedItem','best','coins','currencyVersion','adminGrantApplied',
    'autoSold','giftCoins','purchasedEventEggs','halloweenUnlocked','moneyPotionRemainder'
  ]::text[];
  if p_save_patch ? 'potions' then
    v_safe_potions:=coalesce(p_save_patch->'potions','{}'::jsonb)
      - array['inventory','materials','active','activeSpeed','activeMoney','angelCharges','angelMode']::text[];
  else
    v_safe_potions:=null;
  end if;

  select save_data,updated_at into v_current_save,v_current_updated_at
    from public.game_saves where user_id=v_user_id for update;

  if not found then
    if p_expected_updated_at is not null then
      return jsonb_build_object('ok',false,'conflict',true,'updated_at',null);
    end if;
    -- New cloud accounts begin with a clean server-issued baseline. Local snapshots
    -- cannot bootstrap dice, coins, pets, equipment, potion inventory or roll counts.
    v_next_save:=jsonb_build_object(
      'bag','{}'::jsonb,'rolls',0,'coins',0,'first','{}'::jsonb,'rollCounts','{}'::jsonb,
      'best','{}'::jsonb,'gloves',jsonb_build_object('g0',1),'equipped','g0',
      'pets','[]'::jsonb,'equippedPetUids','[]'::jsonb,'petSkillLuckCharges',0,
      'petSkillLuckBonus',0,'petSkillDaily',jsonb_build_object('date',(v_now at time zone 'Asia/Taipei')::date,'s4',0,'s5',0),
      'potions',jsonb_build_object('inventory','{}'::jsonb,'materials','{}'::jsonb,
        'active',jsonb_build_object('type','','expiresAt',0),
        'activeSpeed',jsonb_build_object('type','','expiresAt',0),
        'activeMoney',jsonb_build_object('type','','expiresAt',0),'angelCharges',0,'angelMode',''),
      'bagCapacity',35
    ) || (v_safe_patch-array['equipped','equippedPetUids']::text[]);
    if v_safe_potions is not null then
      v_next_save:=jsonb_set(v_next_save,'{potions}',coalesce(v_next_save->'potions','{}'::jsonb)||v_safe_potions,true);
    end if;
    insert into private.player_roll_authority(user_id,legacy_bootstrap)
    values(v_user_id,true) on conflict(user_id) do nothing;
    insert into public.game_saves(user_id,save_data,updated_at) values(v_user_id,v_next_save,v_now)
    on conflict(user_id) do nothing returning save_data,updated_at into v_saved_data,v_current_updated_at;
    if not found then
      select updated_at into v_current_updated_at from public.game_saves where user_id=v_user_id;
      return jsonb_build_object('ok',false,'conflict',true,'updated_at',v_current_updated_at);
    end if;
  else
    if p_expected_updated_at is null or v_current_updated_at is distinct from p_expected_updated_at then
      return jsonb_build_object('ok',false,'conflict',true,'updated_at',v_current_updated_at);
    end if;
    v_next_save:=coalesce(v_current_save,'{}'::jsonb)||v_safe_patch;
    if v_safe_potions is not null then
      v_next_save:=jsonb_set(v_next_save,'{potions}',
        coalesce(v_current_save->'potions','{}'::jsonb)||v_safe_potions,true);
    end if;
    if v_safe_patch ? 'equipped' and coalesce((v_current_save->'gloves'->>(v_safe_patch->>'equipped'))::integer,0)<=0 then
      v_next_save:=jsonb_set(v_next_save,'{equipped}',coalesce(v_current_save->'equipped','"g0"'::jsonb),true);
    end if;
    if v_safe_patch ? 'equippedPetUids' and (
      jsonb_typeof(v_safe_patch->'equippedPetUids') is distinct from 'array'
      or jsonb_array_length(v_safe_patch->'equippedPetUids')>3
      or exists(
        select 1 from jsonb_array_elements_text(v_safe_patch->'equippedPetUids') requested(uid)
        where not exists(select 1 from jsonb_array_elements(coalesce(v_current_save->'pets','[]'::jsonb)) owned(pet)
          where pet->>'uid'=requested.uid)
      )
    ) then
      v_next_save:=jsonb_set(v_next_save,'{equippedPetUids}',coalesce(v_current_save->'equippedPetUids','[]'::jsonb),true);
    end if;
  end if;

  v_effective_rolls:=greatest(
    coalesce(nullif(v_next_save->>'rolls','')::bigint,0),
    coalesce((select total_rolls from public.player_profiles where user_id=v_user_id),0)
  );
  v_next_save:=jsonb_set(v_next_save,'{rolls}',to_jsonb(v_effective_rolls),true);
  update public.game_saves set save_data=v_next_save,updated_at=v_now
   where user_id=v_user_id and (v_current_updated_at is null or updated_at=v_current_updated_at)
  returning save_data,updated_at into v_saved_data,v_current_updated_at;
  if not found then return jsonb_build_object('ok',false,'conflict',true,'updated_at',null); end if;

  insert into public.player_profiles(user_id,username,total_rolls,unique_dice,rarest_den,coins,
    pet_income_per_second,achievement_count,achievement_reached_at,last_seen,updated_at)
  values(v_user_id,coalesce(nullif(v_saved_data->>'name',''),'旅人'),v_effective_rolls,
    (select count(*)::integer from jsonb_object_keys(coalesce(v_saved_data->'first','{}'::jsonb))),
    coalesce(nullif(v_saved_data->'best'->>'den','')::bigint,0),
    greatest(0,coalesce(nullif(v_saved_data->>'coins','')::bigint,0)),
    greatest(0,coalesce(nullif(p_profile->>'pet_income_per_second','')::bigint,0)),
    greatest(0,coalesce(nullif(p_profile->>'achievement_count','')::integer,0)),
    nullif(p_profile->>'achievement_reached_at','')::timestamptz,v_now,v_now)
  on conflict(user_id) do update set
    username=excluded.username,total_rolls=greatest(public.player_profiles.total_rolls,excluded.total_rolls),
    unique_dice=excluded.unique_dice,rarest_den=greatest(public.player_profiles.rarest_den,excluded.rarest_den),
    coins=excluded.coins,pet_income_per_second=excluded.pet_income_per_second,
    achievement_count=excluded.achievement_count,achievement_reached_at=excluded.achievement_reached_at,
    last_seen=excluded.last_seen,updated_at=excluded.updated_at;

  return jsonb_build_object('ok',true,'conflict',false,'updated_at',v_current_updated_at,'total_rolls',v_effective_rolls);
end;
$function$;

revoke all on function public.sync_player_game_save_delta(timestamptz,jsonb,jsonb) from public,anon;
grant execute on function public.sync_player_game_save_delta(timestamptz,jsonb,jsonb) to authenticated;

comment on function public.roll_dice(uuid,text) is
  'T-0006 atomic server-authoritative CSPRNG roll. Result, inventory, counters, potion/skill consumption and rarest guild scoring commit together.';
comment on table private.player_roll_requests is
  'T-0006 idempotency ledger: one authoritative result per user/request UUID.';
 then (gs.save_data #>> '{potions,active,expiresAt}')::numeric else 0 end > extract(epoch from clock_timestamp())*1000
            then gs.save_data #>> '{potions,active,type}' end,
       case when gs.save_data #>> '{potions,active,type}' in ('luck1','luck2','luck3')
                  and coalesce(nullif(gs.save_data #>> '{potions,active,expiresAt}','')::numeric,0) > extract(epoch from clock_timestamp())*1000
            then to_timestamp((gs.save_data #>> '{potions,active,expiresAt}')::numeric/1000) end,
       case when gs.save_data #>> '{potions,activeSpeed,type}' in ('speed1','speed2')
                  and coalesce(nullif(gs.save_data #>> '{potions,activeSpeed,expiresAt}','')::numeric,0) > extract(epoch from clock_timestamp())*1000
            then gs.save_data #>> '{potions,activeSpeed,type}' end,
       case when gs.save_data #>> '{potions,activeSpeed,type}' in ('speed1','speed2')
                  and coalesce(nullif(gs.save_data #>> '{potions,activeSpeed,expiresAt}','')::numeric,0) > extract(epoch from clock_timestamp())*1000
            then to_timestamp((gs.save_data #>> '{potions,activeSpeed,expiresAt}')::numeric/1000) end,
       case when gs.save_data #>> '{potions,activeMoney,type}' in ('money1','money2')
                  and coalesce(nullif(gs.save_data #>> '{potions,activeMoney,expiresAt}','')::numeric,0) > extract(epoch from clock_timestamp())*1000
            then gs.save_data #>> '{potions,activeMoney,type}' end,
       case when gs.save_data #>> '{potions,activeMoney,type}' in ('money1','money2')
                  and coalesce(nullif(gs.save_data #>> '{potions,activeMoney,expiresAt}','')::numeric,0) > extract(epoch from clock_timestamp())*1000
            then to_timestamp((gs.save_data #>> '{potions,activeMoney,expiresAt}')::numeric/1000) end
  from public.game_saves gs
on conflict(user_id) do nothing;

create table if not exists private.player_roll_requests (
  user_id uuid not null references auth.users(id) on delete cascade,
  request_id uuid not null,
  result jsonb not null,
  created_at timestamptz not null default clock_timestamp(),
  primary key(user_id,request_id)
);
alter table private.player_roll_requests enable row level security;
revoke all on table private.player_roll_requests from public,anon,authenticated;

create or replace function private.roll_random_below(p_upper bigint)
returns bigint
language plpgsql
volatile
security definer
set search_path to ''
as $function$
declare
  v_bytes bytea;
  v_value bigint;
  v_limit numeric;
  v_i integer;
begin
  if p_upper is null or p_upper <= 0 then
    raise exception 'invalid_random_range' using errcode='22023';
  end if;
  v_limit := floor(72057594037927936::numeric / p_upper) * p_upper;
  loop
    v_bytes := extensions.gen_random_bytes(7);
    v_value := 0;
    for v_i in 0..6 loop
      v_value := v_value * 256 + get_byte(v_bytes,v_i);
    end loop;
    if v_value::numeric < v_limit then
      return mod(v_value,p_upper);
    end if;
  end loop;
end;
$function$;

create or replace function private.roll_weather_minute(p_minute bigint)
returns numeric
language plpgsql
immutable
set search_path to ''
as $function$
declare
  v_x bigint;
begin
  v_x := mod(p_minute,4294967296)::bigint # 2654435769;
  v_x := mod(((v_x # (v_x >> 16))::numeric * 569420461),4294967296)::bigint;
  v_x := mod(((v_x # (v_x >> 15))::numeric * 1935289751),4294967296)::bigint;
  v_x := (v_x # (v_x >> 15));
  return v_x::numeric / 4294967296::numeric;
end;
$function$;

create or replace function private.pet_weight_skill_multiplier(p_kg numeric)
returns numeric
language sql
immutable
set search_path to ''
as $function$
  select case
    when coalesce(p_kg,1)<100 then 1
    when p_kg<=200 then 1.2
    when p_kg<=500 then 1.5
    when p_kg<=1000 then 1.8
    when p_kg<=2000 then 2
    when p_kg<=5000 then 2.5
    when p_kg<=10000 then 2.8
    when p_kg<=40000 then 3
    when p_kg<=100000 then 3.5
    when p_kg<=500000 then 3.8
    when p_kg<=3000000 then 4
    else 4.5
  end;
$function$;

create or replace function private.refresh_player_potion_save(p_user_id uuid,p_save jsonb)
returns jsonb
language plpgsql
volatile
security definer
set search_path to ''
as $function$
declare
  v_potions jsonb := coalesce(p_save->'potions','{}'::jsonb);
  v_inventory jsonb := '{}'::jsonb;
  v_effect private.player_timed_potion_effects%rowtype;
  v_heaven private.player_heaven_potion_effects%rowtype;
  v_item record;
begin
  for v_item in
    select potion_id,quantity from private.player_potion_inventory where user_id=p_user_id
    union all
    select potion_id,quantity from private.player_heaven_potion_inventory where user_id=p_user_id
  loop
    v_inventory := jsonb_set(v_inventory,array[v_item.potion_id],to_jsonb(v_item.quantity),true);
  end loop;
  select * into v_effect from private.player_timed_potion_effects where user_id=p_user_id;
  select * into v_heaven from private.player_heaven_potion_effects where user_id=p_user_id;

  v_potions := jsonb_set(v_potions,'{inventory}',v_inventory,true);
  v_potions := jsonb_set(v_potions,'{active}',jsonb_build_object(
    'type',case when v_effect.luck_expires_at>clock_timestamp() then v_effect.luck_potion_id else '' end,
    'expiresAt',case when v_effect.luck_expires_at>clock_timestamp() then floor(extract(epoch from v_effect.luck_expires_at)*1000) else 0 end
  ),true);
  v_potions := jsonb_set(v_potions,'{activeSpeed}',jsonb_build_object(
    'type',case when v_effect.speed_expires_at>clock_timestamp() then v_effect.speed_potion_id else '' end,
    'expiresAt',case when v_effect.speed_expires_at>clock_timestamp() then floor(extract(epoch from v_effect.speed_expires_at)*1000) else 0 end
  ),true);
  v_potions := jsonb_set(v_potions,'{activeMoney}',jsonb_build_object(
    'type',case when v_effect.money_expires_at>clock_timestamp() then v_effect.money_potion_id else '' end,
    'expiresAt',case when v_effect.money_expires_at>clock_timestamp() then floor(extract(epoch from v_effect.money_expires_at)*1000) else 0 end
  ),true);
  v_potions := jsonb_set(v_potions,'{angelCharges}',to_jsonb(coalesce(v_heaven.remaining_rolls,0)),true);
  v_potions := jsonb_set(v_potions,'{angelMode}',to_jsonb(coalesce(v_heaven.potion_id,'')),true);
  return jsonb_set(coalesce(p_save,'{}'::jsonb),'{potions}',v_potions,true);
end;
$function$;

create or replace function public.get_player_potion_state()
returns jsonb
language plpgsql
stable
security definer
set search_path to ''
as $function$
declare v_uid uuid := auth.uid(); v_save jsonb; v_state jsonb; v_updated timestamptz;
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  select save_data,updated_at into v_save,v_updated from public.game_saves where user_id=v_uid;
  v_state := private.refresh_player_potion_save(v_uid,coalesce(v_save,'{}'::jsonb));
  return jsonb_build_object('potions',v_state->'potions','save_data',v_state,'updated_at',v_updated);
end;
$function$;

create or replace function public.craft_player_potion(p_potion_id text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_save jsonb;
  v_bag jsonb;
  v_potions jsonb;
  v_materials jsonb;
  v_recipe jsonb;
  v_item record;
  v_have integer;
  v_stash integer;
  v_need integer;
  v_take integer;
  v_updated timestamptz := clock_timestamp();
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  v_recipe := case p_potion_id
    when 'luck1' then '[{"id":"d5","qty":2}]'::jsonb
    when 'luck2' then '[{"id":"d7","qty":2},{"id":"d9","qty":1}]'::jsonb
    when 'luck3' then '[{"id":"d11","qty":2},{"id":"d14","qty":1}]'::jsonb
    when 'speed1' then '[{"id":"d7","qty":2}]'::jsonb
    when 'speed2' then '[{"id":"d9","qty":2},{"id":"d8","qty":1}]'::jsonb
    when 'money1' then '[{"id":"d8","qty":2},{"id":"d10","qty":1}]'::jsonb
    when 'money2' then '[{"id":"d11","qty":2},{"id":"d14","qty":1},{"id":"potion:money1","qty":1}]'::jsonb
    when 'angel1' then '[{"id":"d16","qty":2},{"id":"d17","qty":1}]'::jsonb
    when 'angel2' then '[{"id":"potion:angel1","qty":1},{"id":"potion:luck2","qty":10},{"id":"d18","qty":1}]'::jsonb
    when 'angel3' then '[{"id":"potion:angel2","qty":1},{"id":"d29","qty":1},{"id":"d19","qty":1}]'::jsonb
    else null
  end;
  if v_recipe is null then raise exception 'invalid_potion_recipe' using errcode='22023'; end if;

  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;
  if v_heaven_mode is not null then
    if v_charge<=1 then
      delete from private.player_heaven_potion_effects where user_id=v_uid;
    else
      update private.player_heaven_potion_effects set remaining_rolls=v_charge-1,updated_at=v_now where user_id=v_uid;
    end if;
  end if;

  v_bag := coalesce(v_save->'bag','{}'::jsonb);
  v_potions := coalesce(v_save->'potions','{}'::jsonb);
  v_materials := case when jsonb_typeof(v_potions->'materials')='object' then v_potions->'materials' else '{}'::jsonb end;

  for v_item in select * from jsonb_to_recordset(v_recipe) as x(id text,qty integer) loop
    if left(v_item.id,7)='potion:' then
      if right(v_item.id,length(v_item.id)-7) in ('angel1','angel2','angel3') then
        select quantity into v_have from private.player_heaven_potion_inventory
         where user_id=v_uid and potion_id=right(v_item.id,length(v_item.id)-7) for update;
      else
        select quantity into v_have from private.player_potion_inventory
         where user_id=v_uid and potion_id=right(v_item.id,length(v_item.id)-7) for update;
      end if;
      if coalesce(v_have,0)<v_item.qty then raise exception 'potion_material_insufficient' using errcode='22023'; end if;
    else
      v_have := coalesce(nullif(v_materials->>v_item.id,'')::integer,0)
              + coalesce(nullif(v_bag->>v_item.id,'')::integer,0);
      if v_have<v_item.qty then raise exception 'potion_material_insufficient' using errcode='22023'; end if;
    end if;
  end loop;

  for v_item in select * from jsonb_to_recordset(v_recipe) as x(id text,qty integer) loop
    if left(v_item.id,7)='potion:' then
      if right(v_item.id,length(v_item.id)-7) in ('angel1','angel2','angel3') then
        update private.player_heaven_potion_inventory
           set quantity=quantity-v_item.qty,updated_at=v_updated
         where user_id=v_uid and potion_id=right(v_item.id,length(v_item.id)-7);
      else
        update private.player_potion_inventory
           set quantity=quantity-v_item.qty,updated_at=v_updated
         where user_id=v_uid and potion_id=right(v_item.id,length(v_item.id)-7);
      end if;
    else
      v_stash := coalesce(nullif(v_materials->>v_item.id,'')::integer,0);
      v_take := least(v_stash,v_item.qty);
      v_need := v_item.qty-v_take;
      if v_take>0 then
        v_materials := case when v_stash=v_take then v_materials-v_item.id
          else jsonb_set(v_materials,array[v_item.id],to_jsonb(v_stash-v_take),true) end;
      end if;
      if v_need>0 then
        v_have := coalesce(nullif(v_bag->>v_item.id,'')::integer,0)-v_need;
        v_bag := case when v_have<=0 then v_bag-v_item.id
          else jsonb_set(v_bag,array[v_item.id],to_jsonb(v_have),true) end;
      end if;
    end if;
  end loop;

  if p_potion_id in ('angel1','angel2','angel3') then
    perform private.grant_player_heaven_potions(v_uid,p_potion_id,1);
  else
    insert into private.player_potion_inventory(user_id,potion_id,quantity,updated_at)
    values(v_uid,p_potion_id,1,v_updated)
    on conflict(user_id,potion_id) do update
      set quantity=private.player_potion_inventory.quantity+1,updated_at=excluded.updated_at
      where private.player_potion_inventory.quantity<100000;
    if not found then raise exception 'potion_inventory_limit' using errcode='22003'; end if;
  end if;

  v_save := jsonb_set(v_save,'{bag}',v_bag,true);
  v_potions := jsonb_set(v_potions,'{materials}',v_materials,true);
  v_save := jsonb_set(v_save,'{potions}',v_potions,true);
  v_save := private.refresh_player_potion_save(v_uid,v_save);
  v_save := jsonb_set(v_save,'{quest,craft}',to_jsonb(coalesce(nullif(v_save#>>'{quest,craft}','')::integer,0)+1),true);
  update public.game_saves set save_data=v_save,updated_at=v_updated where user_id=v_uid;
  return jsonb_build_object('ok',true,'save_data',v_save,'updated_at',v_updated);
end;
$function$;

create or replace function public.use_player_potion(p_potion_id text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_category text;
  v_expiry timestamptz;
  v_effect private.player_timed_potion_effects%rowtype;
  v_quantity integer;
  v_save jsonb;
  v_updated timestamptz := clock_timestamp();
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;
  v_category := case when p_potion_id in ('luck1','luck2','luck3') then 'luck'
                     when p_potion_id in ('speed1','speed2') then 'speed'
                     when p_potion_id in ('money1','money2') then 'money' end;
  if v_category is null then raise exception 'invalid_timed_potion' using errcode='22023'; end if;

  select quantity into v_quantity from private.player_potion_inventory
   where user_id=v_uid and potion_id=p_potion_id for update;
  if not found or v_quantity<1 then raise exception 'potion_not_owned' using errcode='22023'; end if;
  select * into v_effect from private.player_timed_potion_effects where user_id=v_uid for update;
  if not found then
    insert into private.player_timed_potion_effects(user_id) values(v_uid)
    on conflict(user_id) do nothing;
    select * into v_effect from private.player_timed_potion_effects where user_id=v_uid for update;
  end if;

  if v_category='luck' then
    v_expiry := case when v_effect.luck_potion_id=p_potion_id and v_effect.luck_expires_at>v_updated
      then v_effect.luck_expires_at else v_updated end + interval '5 minutes';
    update private.player_timed_potion_effects set luck_potion_id=p_potion_id,luck_expires_at=v_expiry,updated_at=v_updated where user_id=v_uid;
  elsif v_category='speed' then
    v_expiry := case when v_effect.speed_potion_id=p_potion_id and v_effect.speed_expires_at>v_updated
      then v_effect.speed_expires_at else v_updated end + interval '5 minutes';
    update private.player_timed_potion_effects set speed_potion_id=p_potion_id,speed_expires_at=v_expiry,updated_at=v_updated where user_id=v_uid;
  else
    v_expiry := case when v_effect.money_potion_id=p_potion_id and v_effect.money_expires_at>v_updated
      then v_effect.money_expires_at else v_updated end + interval '5 minutes';
    update private.player_timed_potion_effects set money_potion_id=p_potion_id,money_expires_at=v_expiry,updated_at=v_updated where user_id=v_uid;
  end if;
  update private.player_potion_inventory set quantity=quantity-1,updated_at=v_updated where user_id=v_uid and potion_id=p_potion_id;

  v_save := private.refresh_player_potion_save(v_uid,v_save);
  update public.game_saves set save_data=v_save,updated_at=v_updated where user_id=v_uid;
  return jsonb_build_object('ok',true,'potion_id',p_potion_id,'category',v_category,
    'expires_at',v_expiry,'save_data',v_save,'updated_at',v_updated);
end;
$function$;

create or replace function public.use_heaven_potion(p_potion_id text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_quantity integer;
  v_active_id text;
  v_activation jsonb;
  v_save jsonb;
  v_updated timestamptz := clock_timestamp();
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  if p_potion_id not in ('angel1','angel2','angel3') then raise exception 'invalid_heaven_potion' using errcode='22023'; end if;
  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;
  select quantity into v_quantity from private.player_heaven_potion_inventory
   where user_id=v_uid and potion_id=p_potion_id for update;
  if not found or v_quantity<1 then raise exception 'heaven_potion_not_owned' using errcode='22023'; end if;
  select potion_id into v_active_id from private.player_heaven_potion_effects where user_id=v_uid for update;
  if found and v_active_id<>p_potion_id then raise exception 'heaven_potion_already_active' using errcode='55000'; end if;
  update private.player_heaven_potion_inventory set quantity=quantity-1,updated_at=v_updated
   where user_id=v_uid and potion_id=p_potion_id;
  v_activation := private.activate_player_heaven_potion_effect(v_uid,p_potion_id,1);
  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;
  v_save := private.refresh_player_potion_save(v_uid,v_save);
  update public.game_saves set save_data=v_save,updated_at=v_updated where user_id=v_uid;
  return jsonb_build_object('ok',true,'potion_id',p_potion_id,
    'inventory_count',v_quantity-1,'remaining_rolls',(v_activation->>'remaining_rolls')::integer,
    'save_data',v_save,'updated_at',v_updated);
end;
$function$;

create or replace function public.roll_dice(p_request_id uuid,p_device_id text)
returns jsonb
language plpgsql
volatile
security definer
set search_path to ''
as $function$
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
  v_weather_bonus numeric;
  v_potion_multiplier numeric;
  v_item record;
  v_profile_name text;
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  if p_request_id is null then raise exception 'roll_request_id_required' using errcode='22023'; end if;
  if p_device_id is null or length(p_device_id)<8 or length(p_device_id)>128 then
    raise exception 'device_lock_required' using errcode='42501';
  end if;
  perform 1 from public.account_device_locks
   where user_id=v_uid and device_id=p_device_id
     and heartbeat_at>v_now-interval '45 seconds'
   for update;
  if not found then raise exception 'device_lock_expired' using errcode='42501'; end if;

  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;

  select result into v_existing from private.player_roll_requests
   where user_id=v_uid and request_id=p_request_id;
  if found then return v_existing || jsonb_build_object('duplicate',true); end if;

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

  select coalesce(max(nullif(a.details->>'multiplier','')::numeric),1)
    into v_coin_boost
    from public.admin_actions a
   where a.action_type='coin_boost'
     and a.created_at>v_now-interval '24 hours'
     and nullif(a.details->>'starts_at','')::timestamptz<=v_now
     and nullif(a.details->>'expires_at','')::timestamptz>v_now
     and (a.details->>'scope'='all'
       or (a.details->>'scope'='single' and a.details->>'target_user_id'=v_uid::text));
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
  v_heaven2 := v_heaven_mode in ('angel2','angel3');
  select greatest(coalesce(nullif(v_save->>'rolls','')::bigint,0),coalesce(total_rolls,0))+1
    into v_rolls from public.player_profiles where user_id=v_uid;
  if v_rolls is null then v_rolls:=greatest(0,coalesce(nullif(v_save->>'rolls','')::bigint,0))+1; end if;
  v_tenth := mod(v_rolls,10)=0;
  v_charge_bonus := case when coalesce(nullif(v_save->>'petSkillLuckCharges','')::integer,0)>0
    then greatest(0,coalesce(nullif(v_save->>'petSkillLuckBonus','')::integer,100)) else 0 end;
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
      ) order by e.ordinality),'[]'::jsonb)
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
      )) *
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

  v_auto_sold := not v_auto_collected
    and not (v_weather_key is not null and coalesce((v_save->>'autoDepositWeatherEnabled')::boolean,false)
      and exists(select 1 from jsonb_array_elements_text(coalesce(v_save->'autoDepositDice','[]'::jsonb)) x(id) where x.id=v_dice_id))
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
  insert into private.player_roll_requests(user_id,request_id,result,created_at)
  values(v_uid,p_request_id,v_result,v_now);
  return v_result;
end;
$function$;

revoke all on function private.roll_random_below(bigint) from public,anon,authenticated;
revoke all on function private.roll_weather_minute(bigint) from public,anon,authenticated;
revoke all on function private.pet_weight_skill_multiplier(numeric) from public,anon,authenticated;
revoke all on function private.refresh_player_potion_save(uuid,jsonb) from public,anon,authenticated;
grant usage on schema private to service_role;
grant execute on function private.roll_random_below(bigint) to service_role;
grant execute on function private.roll_weather_minute(bigint) to service_role;
grant execute on function private.pet_weight_skill_multiplier(numeric) to service_role;
grant execute on function private.refresh_player_potion_save(uuid,jsonb) to service_role;

revoke all on function public.get_player_potion_state() from public,anon,authenticated;
revoke all on function public.craft_player_potion(text) from public,anon,authenticated;
revoke all on function public.use_player_potion(text) from public,anon,authenticated;
revoke all on function public.use_heaven_potion(text) from public,anon,authenticated;
revoke all on function public.roll_dice(uuid,text) from public,anon,authenticated;
grant execute on function public.get_player_potion_state() to authenticated;
grant execute on function public.craft_player_potion(text) to authenticated;
grant execute on function public.use_player_potion(text) to authenticated;
grant execute on function public.use_heaven_potion(text) to authenticated;
grant execute on function public.roll_dice(uuid,text) to authenticated;

-- The full-save legacy RPC is no longer an allowed write path. All cloud clients use delta sync.
revoke all on function public.sync_player_game_save(timestamptz,jsonb,jsonb) from public,anon,authenticated;

-- Rebuild the delta save boundary so only preferences may be client-patched. Roll results,
-- inventory, currency, pet ownership, potion inventory/effects and skill charges are server-owned.
create or replace function public.sync_player_game_save_delta(
  p_expected_updated_at timestamptz,
  p_save_patch jsonb,
  p_profile jsonb
)
returns jsonb
language plpgsql
security definer
set search_path to 'public','pg_temp'
as $function$
declare
  v_user_id uuid := auth.uid();
  v_now timestamptz := clock_timestamp();
  v_current_updated_at timestamptz;
  v_current_save jsonb;
  v_next_save jsonb;
  v_saved_data jsonb;
  v_safe_patch jsonb;
  v_safe_potions jsonb;
  v_effective_rolls bigint;
begin
  if v_user_id is null then raise exception 'Authentication required' using errcode='42501'; end if;
  if jsonb_typeof(p_save_patch) is distinct from 'object'
     or jsonb_typeof(p_profile) is distinct from 'object' then
    raise exception 'Invalid save patch' using errcode='22023';
  end if;
  if exists(select 1 from jsonb_object_keys(p_save_patch) k(key) where key not in (
    'dumplingWeatherRewardClaimed','pets','equippedPetUids','petDiscovered','rollHistory',
    'petSkillLuckCharges','petSkillLuckBonus','petSkillDaily','petSkillLogin','petSkillSpeed',
    'name','joined','rolls','bag','bagCapacity','first','rollCounts','lockedDice','gloves',
    'equipped','items','equippedItem','best','coins','currencyVersion','adminGrantApplied',
    'autoSellThreshold','autoDeleteDice','autoSold','autoDepositWeatherEnabled','autoDepositThreshold',
    'autoDepositDice','questDate','quest','dailyQuestCompletions','weatherConvertAt','achievements',
    'achievementRulesVersion','potions','petAutoSellRarities','halloweenUnlocked','dailyShop',
    'giftCoins','purchasedEventEggs','moneyPotionRemainder','moneyPotionRemainder'
  )) then raise exception 'Save patch contains unsupported fields' using errcode='22023'; end if;
  if exists(select 1 from jsonb_object_keys(p_profile) k(key) where key not in (
    'username','unique_dice','rarest_den','pet_income_per_second','achievement_count','achievement_reached_at'
  )) then raise exception 'Profile patch contains unsupported fields' using errcode='22023'; end if;
  if pg_column_size(p_save_patch)>2097152 then raise exception 'Save patch is too large' using errcode='22023'; end if;

  v_safe_patch:=p_save_patch-array[
    'dumplingWeatherRewardClaimed','pets','petDiscovered','potions','petSkillLuckCharges',
    'petSkillLuckBonus','petSkillDaily','petSkillLogin','petSkillSpeed','rolls','bag','first',
    'rollCounts','gloves','items','equippedItem','best','coins','currencyVersion','adminGrantApplied',
    'autoSold','giftCoins','purchasedEventEggs','halloweenUnlocked','moneyPotionRemainder'
  ]::text[];
  if p_save_patch ? 'potions' then
    v_safe_potions:=coalesce(p_save_patch->'potions','{}'::jsonb)
      - array['inventory','materials','active','activeSpeed','activeMoney','angelCharges','angelMode']::text[];
  else
    v_safe_potions:=null;
  end if;

  select save_data,updated_at into v_current_save,v_current_updated_at
    from public.game_saves where user_id=v_user_id for update;

  if not found then
    if p_expected_updated_at is not null then
      return jsonb_build_object('ok',false,'conflict',true,'updated_at',null);
    end if;
    -- New cloud accounts begin with a clean server-issued baseline. Local snapshots
    -- cannot bootstrap dice, coins, pets, equipment, potion inventory or roll counts.
    v_next_save:=jsonb_build_object(
      'bag','{}'::jsonb,'rolls',0,'coins',0,'first','{}'::jsonb,'rollCounts','{}'::jsonb,
      'best','{}'::jsonb,'gloves',jsonb_build_object('g0',1),'equipped','g0',
      'pets','[]'::jsonb,'equippedPetUids','[]'::jsonb,'petSkillLuckCharges',0,
      'petSkillLuckBonus',0,'petSkillDaily',jsonb_build_object('date',(v_now at time zone 'Asia/Taipei')::date,'s4',0,'s5',0),
      'potions',jsonb_build_object('inventory','{}'::jsonb,'materials','{}'::jsonb,
        'active',jsonb_build_object('type','','expiresAt',0),
        'activeSpeed',jsonb_build_object('type','','expiresAt',0),
        'activeMoney',jsonb_build_object('type','','expiresAt',0),'angelCharges',0,'angelMode',''),
      'bagCapacity',35
    ) || (v_safe_patch-array['equipped','equippedPetUids']::text[]);
    if v_safe_potions is not null then
      v_next_save:=jsonb_set(v_next_save,'{potions}',coalesce(v_next_save->'potions','{}'::jsonb)||v_safe_potions,true);
    end if;
    insert into private.player_roll_authority(user_id,legacy_bootstrap)
    values(v_user_id,true) on conflict(user_id) do nothing;
    insert into public.game_saves(user_id,save_data,updated_at) values(v_user_id,v_next_save,v_now)
    on conflict(user_id) do nothing returning save_data,updated_at into v_saved_data,v_current_updated_at;
    if not found then
      select updated_at into v_current_updated_at from public.game_saves where user_id=v_user_id;
      return jsonb_build_object('ok',false,'conflict',true,'updated_at',v_current_updated_at);
    end if;
  else
    if p_expected_updated_at is null or v_current_updated_at is distinct from p_expected_updated_at then
      return jsonb_build_object('ok',false,'conflict',true,'updated_at',v_current_updated_at);
    end if;
    v_next_save:=coalesce(v_current_save,'{}'::jsonb)||v_safe_patch;
    if v_safe_potions is not null then
      v_next_save:=jsonb_set(v_next_save,'{potions}',
        coalesce(v_current_save->'potions','{}'::jsonb)||v_safe_potions,true);
    end if;
    if v_safe_patch ? 'equipped' and coalesce((v_current_save->'gloves'->>(v_safe_patch->>'equipped'))::integer,0)<=0 then
      v_next_save:=jsonb_set(v_next_save,'{equipped}',coalesce(v_current_save->'equipped','"g0"'::jsonb),true);
    end if;
    if v_safe_patch ? 'equippedPetUids' and (
      jsonb_typeof(v_safe_patch->'equippedPetUids') is distinct from 'array'
      or jsonb_array_length(v_safe_patch->'equippedPetUids')>3
      or exists(
        select 1 from jsonb_array_elements_text(v_safe_patch->'equippedPetUids') requested(uid)
        where not exists(select 1 from jsonb_array_elements(coalesce(v_current_save->'pets','[]'::jsonb)) owned(pet)
          where pet->>'uid'=requested.uid)
      )
    ) then
      v_next_save:=jsonb_set(v_next_save,'{equippedPetUids}',coalesce(v_current_save->'equippedPetUids','[]'::jsonb),true);
    end if;
  end if;

  v_effective_rolls:=greatest(
    coalesce(nullif(v_next_save->>'rolls','')::bigint,0),
    coalesce((select total_rolls from public.player_profiles where user_id=v_user_id),0)
  );
  v_next_save:=jsonb_set(v_next_save,'{rolls}',to_jsonb(v_effective_rolls),true);
  update public.game_saves set save_data=v_next_save,updated_at=v_now
   where user_id=v_user_id and (v_current_updated_at is null or updated_at=v_current_updated_at)
  returning save_data,updated_at into v_saved_data,v_current_updated_at;
  if not found then return jsonb_build_object('ok',false,'conflict',true,'updated_at',null); end if;

  insert into public.player_profiles(user_id,username,total_rolls,unique_dice,rarest_den,coins,
    pet_income_per_second,achievement_count,achievement_reached_at,last_seen,updated_at)
  values(v_user_id,coalesce(nullif(v_saved_data->>'name',''),'旅人'),v_effective_rolls,
    (select count(*)::integer from jsonb_object_keys(coalesce(v_saved_data->'first','{}'::jsonb))),
    coalesce(nullif(v_saved_data->'best'->>'den','')::bigint,0),
    greatest(0,coalesce(nullif(v_saved_data->>'coins','')::bigint,0)),
    greatest(0,coalesce(nullif(p_profile->>'pet_income_per_second','')::bigint,0)),
    greatest(0,coalesce(nullif(p_profile->>'achievement_count','')::integer,0)),
    nullif(p_profile->>'achievement_reached_at','')::timestamptz,v_now,v_now)
  on conflict(user_id) do update set
    username=excluded.username,total_rolls=greatest(public.player_profiles.total_rolls,excluded.total_rolls),
    unique_dice=excluded.unique_dice,rarest_den=greatest(public.player_profiles.rarest_den,excluded.rarest_den),
    coins=excluded.coins,pet_income_per_second=excluded.pet_income_per_second,
    achievement_count=excluded.achievement_count,achievement_reached_at=excluded.achievement_reached_at,
    last_seen=excluded.last_seen,updated_at=excluded.updated_at;

  return jsonb_build_object('ok',true,'conflict',false,'updated_at',v_current_updated_at,'total_rolls',v_effective_rolls);
end;
$function$;

revoke all on function public.sync_player_game_save_delta(timestamptz,jsonb,jsonb) from public,anon;
grant execute on function public.sync_player_game_save_delta(timestamptz,jsonb,jsonb) to authenticated;

comment on function public.roll_dice(uuid,text) is
  'T-0006 atomic server-authoritative CSPRNG roll. Result, inventory, counters, potion/skill consumption and rarest guild scoring commit together.';
comment on table private.player_roll_requests is
  'T-0006 idempotency ledger: one authoritative result per user/request UUID.';
 then (gs.save_data #>> '{potions,activeMoney,expiresAt}')::numeric else 0 end > extract(epoch from clock_timestamp())*1000
            then gs.save_data #>> '{potions,activeMoney,type}' end,
       case when gs.save_data #>> '{potions,activeMoney,type}' in ('money1','money2')
                  and coalesce(nullif(gs.save_data #>> '{potions,activeMoney,expiresAt}','')::numeric,0) > extract(epoch from clock_timestamp())*1000
            then to_timestamp((gs.save_data #>> '{potions,activeMoney,expiresAt}')::numeric/1000) end
  from public.game_saves gs
on conflict(user_id) do nothing;

create table if not exists private.player_roll_requests (
  user_id uuid not null references auth.users(id) on delete cascade,
  request_id uuid not null,
  result jsonb not null,
  created_at timestamptz not null default clock_timestamp(),
  primary key(user_id,request_id)
);
alter table private.player_roll_requests enable row level security;
revoke all on table private.player_roll_requests from public,anon,authenticated;

create or replace function private.roll_random_below(p_upper bigint)
returns bigint
language plpgsql
volatile
security definer
set search_path to ''
as $function$
declare
  v_bytes bytea;
  v_value bigint;
  v_limit numeric;
  v_i integer;
begin
  if p_upper is null or p_upper <= 0 then
    raise exception 'invalid_random_range' using errcode='22023';
  end if;
  v_limit := floor(72057594037927936::numeric / p_upper) * p_upper;
  loop
    v_bytes := extensions.gen_random_bytes(7);
    v_value := 0;
    for v_i in 0..6 loop
      v_value := v_value * 256 + get_byte(v_bytes,v_i);
    end loop;
    if v_value::numeric < v_limit then
      return mod(v_value,p_upper);
    end if;
  end loop;
end;
$function$;

create or replace function private.roll_weather_minute(p_minute bigint)
returns numeric
language plpgsql
immutable
set search_path to ''
as $function$
declare
  v_x bigint;
begin
  v_x := mod(p_minute,4294967296)::bigint # 2654435769;
  v_x := mod(((v_x # (v_x >> 16))::numeric * 569420461),4294967296)::bigint;
  v_x := mod(((v_x # (v_x >> 15))::numeric * 1935289751),4294967296)::bigint;
  v_x := (v_x # (v_x >> 15));
  return v_x::numeric / 4294967296::numeric;
end;
$function$;

create or replace function private.pet_weight_skill_multiplier(p_kg numeric)
returns numeric
language sql
immutable
set search_path to ''
as $function$
  select case
    when coalesce(p_kg,1)<100 then 1
    when p_kg<=200 then 1.2
    when p_kg<=500 then 1.5
    when p_kg<=1000 then 1.8
    when p_kg<=2000 then 2
    when p_kg<=5000 then 2.5
    when p_kg<=10000 then 2.8
    when p_kg<=40000 then 3
    when p_kg<=100000 then 3.5
    when p_kg<=500000 then 3.8
    when p_kg<=3000000 then 4
    else 4.5
  end;
$function$;

create or replace function private.refresh_player_potion_save(p_user_id uuid,p_save jsonb)
returns jsonb
language plpgsql
volatile
security definer
set search_path to ''
as $function$
declare
  v_potions jsonb := coalesce(p_save->'potions','{}'::jsonb);
  v_inventory jsonb := '{}'::jsonb;
  v_effect private.player_timed_potion_effects%rowtype;
  v_heaven private.player_heaven_potion_effects%rowtype;
  v_item record;
begin
  for v_item in
    select potion_id,quantity from private.player_potion_inventory where user_id=p_user_id
    union all
    select potion_id,quantity from private.player_heaven_potion_inventory where user_id=p_user_id
  loop
    v_inventory := jsonb_set(v_inventory,array[v_item.potion_id],to_jsonb(v_item.quantity),true);
  end loop;
  select * into v_effect from private.player_timed_potion_effects where user_id=p_user_id;
  select * into v_heaven from private.player_heaven_potion_effects where user_id=p_user_id;

  v_potions := jsonb_set(v_potions,'{inventory}',v_inventory,true);
  v_potions := jsonb_set(v_potions,'{active}',jsonb_build_object(
    'type',case when v_effect.luck_expires_at>clock_timestamp() then v_effect.luck_potion_id else '' end,
    'expiresAt',case when v_effect.luck_expires_at>clock_timestamp() then floor(extract(epoch from v_effect.luck_expires_at)*1000) else 0 end
  ),true);
  v_potions := jsonb_set(v_potions,'{activeSpeed}',jsonb_build_object(
    'type',case when v_effect.speed_expires_at>clock_timestamp() then v_effect.speed_potion_id else '' end,
    'expiresAt',case when v_effect.speed_expires_at>clock_timestamp() then floor(extract(epoch from v_effect.speed_expires_at)*1000) else 0 end
  ),true);
  v_potions := jsonb_set(v_potions,'{activeMoney}',jsonb_build_object(
    'type',case when v_effect.money_expires_at>clock_timestamp() then v_effect.money_potion_id else '' end,
    'expiresAt',case when v_effect.money_expires_at>clock_timestamp() then floor(extract(epoch from v_effect.money_expires_at)*1000) else 0 end
  ),true);
  v_potions := jsonb_set(v_potions,'{angelCharges}',to_jsonb(coalesce(v_heaven.remaining_rolls,0)),true);
  v_potions := jsonb_set(v_potions,'{angelMode}',to_jsonb(coalesce(v_heaven.potion_id,'')),true);
  return jsonb_set(coalesce(p_save,'{}'::jsonb),'{potions}',v_potions,true);
end;
$function$;

create or replace function public.get_player_potion_state()
returns jsonb
language plpgsql
stable
security definer
set search_path to ''
as $function$
declare v_uid uuid := auth.uid(); v_save jsonb; v_state jsonb; v_updated timestamptz;
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  select save_data,updated_at into v_save,v_updated from public.game_saves where user_id=v_uid;
  v_state := private.refresh_player_potion_save(v_uid,coalesce(v_save,'{}'::jsonb));
  return jsonb_build_object('potions',v_state->'potions','save_data',v_state,'updated_at',v_updated);
end;
$function$;

create or replace function public.craft_player_potion(p_potion_id text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_save jsonb;
  v_bag jsonb;
  v_potions jsonb;
  v_materials jsonb;
  v_recipe jsonb;
  v_item record;
  v_have integer;
  v_stash integer;
  v_need integer;
  v_take integer;
  v_updated timestamptz := clock_timestamp();
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  v_recipe := case p_potion_id
    when 'luck1' then '[{"id":"d5","qty":2}]'::jsonb
    when 'luck2' then '[{"id":"d7","qty":2},{"id":"d9","qty":1}]'::jsonb
    when 'luck3' then '[{"id":"d11","qty":2},{"id":"d14","qty":1}]'::jsonb
    when 'speed1' then '[{"id":"d7","qty":2}]'::jsonb
    when 'speed2' then '[{"id":"d9","qty":2},{"id":"d8","qty":1}]'::jsonb
    when 'money1' then '[{"id":"d8","qty":2},{"id":"d10","qty":1}]'::jsonb
    when 'money2' then '[{"id":"d11","qty":2},{"id":"d14","qty":1},{"id":"potion:money1","qty":1}]'::jsonb
    when 'angel1' then '[{"id":"d16","qty":2},{"id":"d17","qty":1}]'::jsonb
    when 'angel2' then '[{"id":"potion:angel1","qty":1},{"id":"potion:luck2","qty":10},{"id":"d18","qty":1}]'::jsonb
    when 'angel3' then '[{"id":"potion:angel2","qty":1},{"id":"d29","qty":1},{"id":"d19","qty":1}]'::jsonb
    else null
  end;
  if v_recipe is null then raise exception 'invalid_potion_recipe' using errcode='22023'; end if;

  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;
  if v_heaven_mode is not null then
    if v_charge<=1 then
      delete from private.player_heaven_potion_effects where user_id=v_uid;
    else
      update private.player_heaven_potion_effects set remaining_rolls=v_charge-1,updated_at=v_now where user_id=v_uid;
    end if;
  end if;

  v_bag := coalesce(v_save->'bag','{}'::jsonb);
  v_potions := coalesce(v_save->'potions','{}'::jsonb);
  v_materials := case when jsonb_typeof(v_potions->'materials')='object' then v_potions->'materials' else '{}'::jsonb end;

  for v_item in select * from jsonb_to_recordset(v_recipe) as x(id text,qty integer) loop
    if left(v_item.id,7)='potion:' then
      if right(v_item.id,length(v_item.id)-7) in ('angel1','angel2','angel3') then
        select quantity into v_have from private.player_heaven_potion_inventory
         where user_id=v_uid and potion_id=right(v_item.id,length(v_item.id)-7) for update;
      else
        select quantity into v_have from private.player_potion_inventory
         where user_id=v_uid and potion_id=right(v_item.id,length(v_item.id)-7) for update;
      end if;
      if coalesce(v_have,0)<v_item.qty then raise exception 'potion_material_insufficient' using errcode='22023'; end if;
    else
      v_have := coalesce(nullif(v_materials->>v_item.id,'')::integer,0)
              + coalesce(nullif(v_bag->>v_item.id,'')::integer,0);
      if v_have<v_item.qty then raise exception 'potion_material_insufficient' using errcode='22023'; end if;
    end if;
  end loop;

  for v_item in select * from jsonb_to_recordset(v_recipe) as x(id text,qty integer) loop
    if left(v_item.id,7)='potion:' then
      if right(v_item.id,length(v_item.id)-7) in ('angel1','angel2','angel3') then
        update private.player_heaven_potion_inventory
           set quantity=quantity-v_item.qty,updated_at=v_updated
         where user_id=v_uid and potion_id=right(v_item.id,length(v_item.id)-7);
      else
        update private.player_potion_inventory
           set quantity=quantity-v_item.qty,updated_at=v_updated
         where user_id=v_uid and potion_id=right(v_item.id,length(v_item.id)-7);
      end if;
    else
      v_stash := coalesce(nullif(v_materials->>v_item.id,'')::integer,0);
      v_take := least(v_stash,v_item.qty);
      v_need := v_item.qty-v_take;
      if v_take>0 then
        v_materials := case when v_stash=v_take then v_materials-v_item.id
          else jsonb_set(v_materials,array[v_item.id],to_jsonb(v_stash-v_take),true) end;
      end if;
      if v_need>0 then
        v_have := coalesce(nullif(v_bag->>v_item.id,'')::integer,0)-v_need;
        v_bag := case when v_have<=0 then v_bag-v_item.id
          else jsonb_set(v_bag,array[v_item.id],to_jsonb(v_have),true) end;
      end if;
    end if;
  end loop;

  if p_potion_id in ('angel1','angel2','angel3') then
    perform private.grant_player_heaven_potions(v_uid,p_potion_id,1);
  else
    insert into private.player_potion_inventory(user_id,potion_id,quantity,updated_at)
    values(v_uid,p_potion_id,1,v_updated)
    on conflict(user_id,potion_id) do update
      set quantity=private.player_potion_inventory.quantity+1,updated_at=excluded.updated_at
      where private.player_potion_inventory.quantity<100000;
    if not found then raise exception 'potion_inventory_limit' using errcode='22003'; end if;
  end if;

  v_save := jsonb_set(v_save,'{bag}',v_bag,true);
  v_potions := jsonb_set(v_potions,'{materials}',v_materials,true);
  v_save := jsonb_set(v_save,'{potions}',v_potions,true);
  v_save := private.refresh_player_potion_save(v_uid,v_save);
  v_save := jsonb_set(v_save,'{quest,craft}',to_jsonb(coalesce(nullif(v_save#>>'{quest,craft}','')::integer,0)+1),true);
  update public.game_saves set save_data=v_save,updated_at=v_updated where user_id=v_uid;
  return jsonb_build_object('ok',true,'save_data',v_save,'updated_at',v_updated);
end;
$function$;

create or replace function public.use_player_potion(p_potion_id text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_category text;
  v_expiry timestamptz;
  v_effect private.player_timed_potion_effects%rowtype;
  v_quantity integer;
  v_save jsonb;
  v_updated timestamptz := clock_timestamp();
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;
  v_category := case when p_potion_id in ('luck1','luck2','luck3') then 'luck'
                     when p_potion_id in ('speed1','speed2') then 'speed'
                     when p_potion_id in ('money1','money2') then 'money' end;
  if v_category is null then raise exception 'invalid_timed_potion' using errcode='22023'; end if;

  select quantity into v_quantity from private.player_potion_inventory
   where user_id=v_uid and potion_id=p_potion_id for update;
  if not found or v_quantity<1 then raise exception 'potion_not_owned' using errcode='22023'; end if;
  select * into v_effect from private.player_timed_potion_effects where user_id=v_uid for update;
  if not found then
    insert into private.player_timed_potion_effects(user_id) values(v_uid)
    on conflict(user_id) do nothing;
    select * into v_effect from private.player_timed_potion_effects where user_id=v_uid for update;
  end if;

  if v_category='luck' then
    v_expiry := case when v_effect.luck_potion_id=p_potion_id and v_effect.luck_expires_at>v_updated
      then v_effect.luck_expires_at else v_updated end + interval '5 minutes';
    update private.player_timed_potion_effects set luck_potion_id=p_potion_id,luck_expires_at=v_expiry,updated_at=v_updated where user_id=v_uid;
  elsif v_category='speed' then
    v_expiry := case when v_effect.speed_potion_id=p_potion_id and v_effect.speed_expires_at>v_updated
      then v_effect.speed_expires_at else v_updated end + interval '5 minutes';
    update private.player_timed_potion_effects set speed_potion_id=p_potion_id,speed_expires_at=v_expiry,updated_at=v_updated where user_id=v_uid;
  else
    v_expiry := case when v_effect.money_potion_id=p_potion_id and v_effect.money_expires_at>v_updated
      then v_effect.money_expires_at else v_updated end + interval '5 minutes';
    update private.player_timed_potion_effects set money_potion_id=p_potion_id,money_expires_at=v_expiry,updated_at=v_updated where user_id=v_uid;
  end if;
  update private.player_potion_inventory set quantity=quantity-1,updated_at=v_updated where user_id=v_uid and potion_id=p_potion_id;

  v_save := private.refresh_player_potion_save(v_uid,v_save);
  update public.game_saves set save_data=v_save,updated_at=v_updated where user_id=v_uid;
  return jsonb_build_object('ok',true,'potion_id',p_potion_id,'category',v_category,
    'expires_at',v_expiry,'save_data',v_save,'updated_at',v_updated);
end;
$function$;

create or replace function public.use_heaven_potion(p_potion_id text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_quantity integer;
  v_active_id text;
  v_activation jsonb;
  v_save jsonb;
  v_updated timestamptz := clock_timestamp();
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  if p_potion_id not in ('angel1','angel2','angel3') then raise exception 'invalid_heaven_potion' using errcode='22023'; end if;
  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;
  select quantity into v_quantity from private.player_heaven_potion_inventory
   where user_id=v_uid and potion_id=p_potion_id for update;
  if not found or v_quantity<1 then raise exception 'heaven_potion_not_owned' using errcode='22023'; end if;
  select potion_id into v_active_id from private.player_heaven_potion_effects where user_id=v_uid for update;
  if found and v_active_id<>p_potion_id then raise exception 'heaven_potion_already_active' using errcode='55000'; end if;
  update private.player_heaven_potion_inventory set quantity=quantity-1,updated_at=v_updated
   where user_id=v_uid and potion_id=p_potion_id;
  v_activation := private.activate_player_heaven_potion_effect(v_uid,p_potion_id,1);
  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;
  v_save := private.refresh_player_potion_save(v_uid,v_save);
  update public.game_saves set save_data=v_save,updated_at=v_updated where user_id=v_uid;
  return jsonb_build_object('ok',true,'potion_id',p_potion_id,
    'inventory_count',v_quantity-1,'remaining_rolls',(v_activation->>'remaining_rolls')::integer,
    'save_data',v_save,'updated_at',v_updated);
end;
$function$;

create or replace function public.roll_dice(p_request_id uuid,p_device_id text)
returns jsonb
language plpgsql
volatile
security definer
set search_path to ''
as $function$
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
  v_weather_bonus numeric;
  v_potion_multiplier numeric;
  v_item record;
  v_profile_name text;
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  if p_request_id is null then raise exception 'roll_request_id_required' using errcode='22023'; end if;
  if p_device_id is null or length(p_device_id)<8 or length(p_device_id)>128 then
    raise exception 'device_lock_required' using errcode='42501';
  end if;
  perform 1 from public.account_device_locks
   where user_id=v_uid and device_id=p_device_id
     and heartbeat_at>v_now-interval '45 seconds'
   for update;
  if not found then raise exception 'device_lock_expired' using errcode='42501'; end if;

  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;

  select result into v_existing from private.player_roll_requests
   where user_id=v_uid and request_id=p_request_id;
  if found then return v_existing || jsonb_build_object('duplicate',true); end if;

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

  select coalesce(max(nullif(a.details->>'multiplier','')::numeric),1)
    into v_coin_boost
    from public.admin_actions a
   where a.action_type='coin_boost'
     and a.created_at>v_now-interval '24 hours'
     and nullif(a.details->>'starts_at','')::timestamptz<=v_now
     and nullif(a.details->>'expires_at','')::timestamptz>v_now
     and (a.details->>'scope'='all'
       or (a.details->>'scope'='single' and a.details->>'target_user_id'=v_uid::text));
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
  v_heaven2 := v_heaven_mode in ('angel2','angel3');
  select greatest(coalesce(nullif(v_save->>'rolls','')::bigint,0),coalesce(total_rolls,0))+1
    into v_rolls from public.player_profiles where user_id=v_uid;
  if v_rolls is null then v_rolls:=greatest(0,coalesce(nullif(v_save->>'rolls','')::bigint,0))+1; end if;
  v_tenth := mod(v_rolls,10)=0;
  v_charge_bonus := case when coalesce(nullif(v_save->>'petSkillLuckCharges','')::integer,0)>0
    then greatest(0,coalesce(nullif(v_save->>'petSkillLuckBonus','')::integer,100)) else 0 end;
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
      ) order by e.ordinality),'[]'::jsonb)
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
      )) *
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

  v_auto_sold := not v_auto_collected
    and not (v_weather_key is not null and coalesce((v_save->>'autoDepositWeatherEnabled')::boolean,false)
      and exists(select 1 from jsonb_array_elements_text(coalesce(v_save->'autoDepositDice','[]'::jsonb)) x(id) where x.id=v_dice_id))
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
  insert into private.player_roll_requests(user_id,request_id,result,created_at)
  values(v_uid,p_request_id,v_result,v_now);
  return v_result;
end;
$function$;

revoke all on function private.roll_random_below(bigint) from public,anon,authenticated;
revoke all on function private.roll_weather_minute(bigint) from public,anon,authenticated;
revoke all on function private.pet_weight_skill_multiplier(numeric) from public,anon,authenticated;
revoke all on function private.refresh_player_potion_save(uuid,jsonb) from public,anon,authenticated;
grant usage on schema private to service_role;
grant execute on function private.roll_random_below(bigint) to service_role;
grant execute on function private.roll_weather_minute(bigint) to service_role;
grant execute on function private.pet_weight_skill_multiplier(numeric) to service_role;
grant execute on function private.refresh_player_potion_save(uuid,jsonb) to service_role;

revoke all on function public.get_player_potion_state() from public,anon,authenticated;
revoke all on function public.craft_player_potion(text) from public,anon,authenticated;
revoke all on function public.use_player_potion(text) from public,anon,authenticated;
revoke all on function public.use_heaven_potion(text) from public,anon,authenticated;
revoke all on function public.roll_dice(uuid,text) from public,anon,authenticated;
grant execute on function public.get_player_potion_state() to authenticated;
grant execute on function public.craft_player_potion(text) to authenticated;
grant execute on function public.use_player_potion(text) to authenticated;
grant execute on function public.use_heaven_potion(text) to authenticated;
grant execute on function public.roll_dice(uuid,text) to authenticated;

-- The full-save legacy RPC is no longer an allowed write path. All cloud clients use delta sync.
revoke all on function public.sync_player_game_save(timestamptz,jsonb,jsonb) from public,anon,authenticated;

-- Rebuild the delta save boundary so only preferences may be client-patched. Roll results,
-- inventory, currency, pet ownership, potion inventory/effects and skill charges are server-owned.
create or replace function public.sync_player_game_save_delta(
  p_expected_updated_at timestamptz,
  p_save_patch jsonb,
  p_profile jsonb
)
returns jsonb
language plpgsql
security definer
set search_path to 'public','pg_temp'
as $function$
declare
  v_user_id uuid := auth.uid();
  v_now timestamptz := clock_timestamp();
  v_current_updated_at timestamptz;
  v_current_save jsonb;
  v_next_save jsonb;
  v_saved_data jsonb;
  v_safe_patch jsonb;
  v_safe_potions jsonb;
  v_effective_rolls bigint;
begin
  if v_user_id is null then raise exception 'Authentication required' using errcode='42501'; end if;
  if jsonb_typeof(p_save_patch) is distinct from 'object'
     or jsonb_typeof(p_profile) is distinct from 'object' then
    raise exception 'Invalid save patch' using errcode='22023';
  end if;
  if exists(select 1 from jsonb_object_keys(p_save_patch) k(key) where key not in (
    'dumplingWeatherRewardClaimed','pets','equippedPetUids','petDiscovered','rollHistory',
    'petSkillLuckCharges','petSkillLuckBonus','petSkillDaily','petSkillLogin','petSkillSpeed',
    'name','joined','rolls','bag','bagCapacity','first','rollCounts','lockedDice','gloves',
    'equipped','items','equippedItem','best','coins','currencyVersion','adminGrantApplied',
    'autoSellThreshold','autoDeleteDice','autoSold','autoDepositWeatherEnabled','autoDepositThreshold',
    'autoDepositDice','questDate','quest','dailyQuestCompletions','weatherConvertAt','achievements',
    'achievementRulesVersion','potions','petAutoSellRarities','halloweenUnlocked','dailyShop',
    'giftCoins','purchasedEventEggs','moneyPotionRemainder','moneyPotionRemainder'
  )) then raise exception 'Save patch contains unsupported fields' using errcode='22023'; end if;
  if exists(select 1 from jsonb_object_keys(p_profile) k(key) where key not in (
    'username','unique_dice','rarest_den','pet_income_per_second','achievement_count','achievement_reached_at'
  )) then raise exception 'Profile patch contains unsupported fields' using errcode='22023'; end if;
  if pg_column_size(p_save_patch)>2097152 then raise exception 'Save patch is too large' using errcode='22023'; end if;

  v_safe_patch:=p_save_patch-array[
    'dumplingWeatherRewardClaimed','pets','petDiscovered','potions','petSkillLuckCharges',
    'petSkillLuckBonus','petSkillDaily','petSkillLogin','petSkillSpeed','rolls','bag','first',
    'rollCounts','gloves','items','equippedItem','best','coins','currencyVersion','adminGrantApplied',
    'autoSold','giftCoins','purchasedEventEggs','halloweenUnlocked','moneyPotionRemainder'
  ]::text[];
  if p_save_patch ? 'potions' then
    v_safe_potions:=coalesce(p_save_patch->'potions','{}'::jsonb)
      - array['inventory','materials','active','activeSpeed','activeMoney','angelCharges','angelMode']::text[];
  else
    v_safe_potions:=null;
  end if;

  select save_data,updated_at into v_current_save,v_current_updated_at
    from public.game_saves where user_id=v_user_id for update;

  if not found then
    if p_expected_updated_at is not null then
      return jsonb_build_object('ok',false,'conflict',true,'updated_at',null);
    end if;
    -- New cloud accounts begin with a clean server-issued baseline. Local snapshots
    -- cannot bootstrap dice, coins, pets, equipment, potion inventory or roll counts.
    v_next_save:=jsonb_build_object(
      'bag','{}'::jsonb,'rolls',0,'coins',0,'first','{}'::jsonb,'rollCounts','{}'::jsonb,
      'best','{}'::jsonb,'gloves',jsonb_build_object('g0',1),'equipped','g0',
      'pets','[]'::jsonb,'equippedPetUids','[]'::jsonb,'petSkillLuckCharges',0,
      'petSkillLuckBonus',0,'petSkillDaily',jsonb_build_object('date',(v_now at time zone 'Asia/Taipei')::date,'s4',0,'s5',0),
      'potions',jsonb_build_object('inventory','{}'::jsonb,'materials','{}'::jsonb,
        'active',jsonb_build_object('type','','expiresAt',0),
        'activeSpeed',jsonb_build_object('type','','expiresAt',0),
        'activeMoney',jsonb_build_object('type','','expiresAt',0),'angelCharges',0,'angelMode',''),
      'bagCapacity',35
    ) || (v_safe_patch-array['equipped','equippedPetUids']::text[]);
    if v_safe_potions is not null then
      v_next_save:=jsonb_set(v_next_save,'{potions}',coalesce(v_next_save->'potions','{}'::jsonb)||v_safe_potions,true);
    end if;
    insert into private.player_roll_authority(user_id,legacy_bootstrap)
    values(v_user_id,true) on conflict(user_id) do nothing;
    insert into public.game_saves(user_id,save_data,updated_at) values(v_user_id,v_next_save,v_now)
    on conflict(user_id) do nothing returning save_data,updated_at into v_saved_data,v_current_updated_at;
    if not found then
      select updated_at into v_current_updated_at from public.game_saves where user_id=v_user_id;
      return jsonb_build_object('ok',false,'conflict',true,'updated_at',v_current_updated_at);
    end if;
  else
    if p_expected_updated_at is null or v_current_updated_at is distinct from p_expected_updated_at then
      return jsonb_build_object('ok',false,'conflict',true,'updated_at',v_current_updated_at);
    end if;
    v_next_save:=coalesce(v_current_save,'{}'::jsonb)||v_safe_patch;
    if v_safe_potions is not null then
      v_next_save:=jsonb_set(v_next_save,'{potions}',
        coalesce(v_current_save->'potions','{}'::jsonb)||v_safe_potions,true);
    end if;
    if v_safe_patch ? 'equipped' and coalesce((v_current_save->'gloves'->>(v_safe_patch->>'equipped'))::integer,0)<=0 then
      v_next_save:=jsonb_set(v_next_save,'{equipped}',coalesce(v_current_save->'equipped','"g0"'::jsonb),true);
    end if;
    if v_safe_patch ? 'equippedPetUids' and (
      jsonb_typeof(v_safe_patch->'equippedPetUids') is distinct from 'array'
      or jsonb_array_length(v_safe_patch->'equippedPetUids')>3
      or exists(
        select 1 from jsonb_array_elements_text(v_safe_patch->'equippedPetUids') requested(uid)
        where not exists(select 1 from jsonb_array_elements(coalesce(v_current_save->'pets','[]'::jsonb)) owned(pet)
          where pet->>'uid'=requested.uid)
      )
    ) then
      v_next_save:=jsonb_set(v_next_save,'{equippedPetUids}',coalesce(v_current_save->'equippedPetUids','[]'::jsonb),true);
    end if;
  end if;

  v_effective_rolls:=greatest(
    coalesce(nullif(v_next_save->>'rolls','')::bigint,0),
    coalesce((select total_rolls from public.player_profiles where user_id=v_user_id),0)
  );
  v_next_save:=jsonb_set(v_next_save,'{rolls}',to_jsonb(v_effective_rolls),true);
  update public.game_saves set save_data=v_next_save,updated_at=v_now
   where user_id=v_user_id and (v_current_updated_at is null or updated_at=v_current_updated_at)
  returning save_data,updated_at into v_saved_data,v_current_updated_at;
  if not found then return jsonb_build_object('ok',false,'conflict',true,'updated_at',null); end if;

  insert into public.player_profiles(user_id,username,total_rolls,unique_dice,rarest_den,coins,
    pet_income_per_second,achievement_count,achievement_reached_at,last_seen,updated_at)
  values(v_user_id,coalesce(nullif(v_saved_data->>'name',''),'旅人'),v_effective_rolls,
    (select count(*)::integer from jsonb_object_keys(coalesce(v_saved_data->'first','{}'::jsonb))),
    coalesce(nullif(v_saved_data->'best'->>'den','')::bigint,0),
    greatest(0,coalesce(nullif(v_saved_data->>'coins','')::bigint,0)),
    greatest(0,coalesce(nullif(p_profile->>'pet_income_per_second','')::bigint,0)),
    greatest(0,coalesce(nullif(p_profile->>'achievement_count','')::integer,0)),
    nullif(p_profile->>'achievement_reached_at','')::timestamptz,v_now,v_now)
  on conflict(user_id) do update set
    username=excluded.username,total_rolls=greatest(public.player_profiles.total_rolls,excluded.total_rolls),
    unique_dice=excluded.unique_dice,rarest_den=greatest(public.player_profiles.rarest_den,excluded.rarest_den),
    coins=excluded.coins,pet_income_per_second=excluded.pet_income_per_second,
    achievement_count=excluded.achievement_count,achievement_reached_at=excluded.achievement_reached_at,
    last_seen=excluded.last_seen,updated_at=excluded.updated_at;

  return jsonb_build_object('ok',true,'conflict',false,'updated_at',v_current_updated_at,'total_rolls',v_effective_rolls);
end;
$function$;

revoke all on function public.sync_player_game_save_delta(timestamptz,jsonb,jsonb) from public,anon;
grant execute on function public.sync_player_game_save_delta(timestamptz,jsonb,jsonb) to authenticated;

comment on function public.roll_dice(uuid,text) is
  'T-0006 atomic server-authoritative CSPRNG roll. Result, inventory, counters, potion/skill consumption and rarest guild scoring commit together.';
comment on table private.player_roll_requests is
  'T-0006 idempotency ledger: one authoritative result per user/request UUID.';
 then (gs.save_data #>> '{potions,active,expiresAt}')::numeric else 0 end > extract(epoch from clock_timestamp())*1000
            then gs.save_data #>> '{potions,active,type}' end,
       case when gs.save_data #>> '{potions,active,type}' in ('luck1','luck2','luck3')
                  and coalesce(nullif(gs.save_data #>> '{potions,active,expiresAt}','')::numeric,0) > extract(epoch from clock_timestamp())*1000
            then to_timestamp((gs.save_data #>> '{potions,active,expiresAt}')::numeric/1000) end,
       case when gs.save_data #>> '{potions,activeSpeed,type}' in ('speed1','speed2')
                  and coalesce(nullif(gs.save_data #>> '{potions,activeSpeed,expiresAt}','')::numeric,0) > extract(epoch from clock_timestamp())*1000
            then gs.save_data #>> '{potions,activeSpeed,type}' end,
       case when gs.save_data #>> '{potions,activeSpeed,type}' in ('speed1','speed2')
                  and coalesce(nullif(gs.save_data #>> '{potions,activeSpeed,expiresAt}','')::numeric,0) > extract(epoch from clock_timestamp())*1000
            then to_timestamp((gs.save_data #>> '{potions,activeSpeed,expiresAt}')::numeric/1000) end,
       case when gs.save_data #>> '{potions,activeMoney,type}' in ('money1','money2')
                  and coalesce(nullif(gs.save_data #>> '{potions,activeMoney,expiresAt}','')::numeric,0) > extract(epoch from clock_timestamp())*1000
            then gs.save_data #>> '{potions,activeMoney,type}' end,
       case when gs.save_data #>> '{potions,activeMoney,type}' in ('money1','money2')
                  and coalesce(nullif(gs.save_data #>> '{potions,activeMoney,expiresAt}','')::numeric,0) > extract(epoch from clock_timestamp())*1000
            then to_timestamp((gs.save_data #>> '{potions,activeMoney,expiresAt}')::numeric/1000) end
  from public.game_saves gs
on conflict(user_id) do nothing;

create table if not exists private.player_roll_requests (
  user_id uuid not null references auth.users(id) on delete cascade,
  request_id uuid not null,
  result jsonb not null,
  created_at timestamptz not null default clock_timestamp(),
  primary key(user_id,request_id)
);
alter table private.player_roll_requests enable row level security;
revoke all on table private.player_roll_requests from public,anon,authenticated;

create or replace function private.roll_random_below(p_upper bigint)
returns bigint
language plpgsql
volatile
security definer
set search_path to ''
as $function$
declare
  v_bytes bytea;
  v_value bigint;
  v_limit numeric;
  v_i integer;
begin
  if p_upper is null or p_upper <= 0 then
    raise exception 'invalid_random_range' using errcode='22023';
  end if;
  v_limit := floor(72057594037927936::numeric / p_upper) * p_upper;
  loop
    v_bytes := extensions.gen_random_bytes(7);
    v_value := 0;
    for v_i in 0..6 loop
      v_value := v_value * 256 + get_byte(v_bytes,v_i);
    end loop;
    if v_value::numeric < v_limit then
      return mod(v_value,p_upper);
    end if;
  end loop;
end;
$function$;

create or replace function private.roll_weather_minute(p_minute bigint)
returns numeric
language plpgsql
immutable
set search_path to ''
as $function$
declare
  v_x bigint;
begin
  v_x := mod(p_minute,4294967296)::bigint # 2654435769;
  v_x := mod(((v_x # (v_x >> 16))::numeric * 569420461),4294967296)::bigint;
  v_x := mod(((v_x # (v_x >> 15))::numeric * 1935289751),4294967296)::bigint;
  v_x := (v_x # (v_x >> 15));
  return v_x::numeric / 4294967296::numeric;
end;
$function$;

create or replace function private.pet_weight_skill_multiplier(p_kg numeric)
returns numeric
language sql
immutable
set search_path to ''
as $function$
  select case
    when coalesce(p_kg,1)<100 then 1
    when p_kg<=200 then 1.2
    when p_kg<=500 then 1.5
    when p_kg<=1000 then 1.8
    when p_kg<=2000 then 2
    when p_kg<=5000 then 2.5
    when p_kg<=10000 then 2.8
    when p_kg<=40000 then 3
    when p_kg<=100000 then 3.5
    when p_kg<=500000 then 3.8
    when p_kg<=3000000 then 4
    else 4.5
  end;
$function$;

create or replace function private.refresh_player_potion_save(p_user_id uuid,p_save jsonb)
returns jsonb
language plpgsql
volatile
security definer
set search_path to ''
as $function$
declare
  v_potions jsonb := coalesce(p_save->'potions','{}'::jsonb);
  v_inventory jsonb := '{}'::jsonb;
  v_effect private.player_timed_potion_effects%rowtype;
  v_heaven private.player_heaven_potion_effects%rowtype;
  v_item record;
begin
  for v_item in
    select potion_id,quantity from private.player_potion_inventory where user_id=p_user_id
    union all
    select potion_id,quantity from private.player_heaven_potion_inventory where user_id=p_user_id
  loop
    v_inventory := jsonb_set(v_inventory,array[v_item.potion_id],to_jsonb(v_item.quantity),true);
  end loop;
  select * into v_effect from private.player_timed_potion_effects where user_id=p_user_id;
  select * into v_heaven from private.player_heaven_potion_effects where user_id=p_user_id;

  v_potions := jsonb_set(v_potions,'{inventory}',v_inventory,true);
  v_potions := jsonb_set(v_potions,'{active}',jsonb_build_object(
    'type',case when v_effect.luck_expires_at>clock_timestamp() then v_effect.luck_potion_id else '' end,
    'expiresAt',case when v_effect.luck_expires_at>clock_timestamp() then floor(extract(epoch from v_effect.luck_expires_at)*1000) else 0 end
  ),true);
  v_potions := jsonb_set(v_potions,'{activeSpeed}',jsonb_build_object(
    'type',case when v_effect.speed_expires_at>clock_timestamp() then v_effect.speed_potion_id else '' end,
    'expiresAt',case when v_effect.speed_expires_at>clock_timestamp() then floor(extract(epoch from v_effect.speed_expires_at)*1000) else 0 end
  ),true);
  v_potions := jsonb_set(v_potions,'{activeMoney}',jsonb_build_object(
    'type',case when v_effect.money_expires_at>clock_timestamp() then v_effect.money_potion_id else '' end,
    'expiresAt',case when v_effect.money_expires_at>clock_timestamp() then floor(extract(epoch from v_effect.money_expires_at)*1000) else 0 end
  ),true);
  v_potions := jsonb_set(v_potions,'{angelCharges}',to_jsonb(coalesce(v_heaven.remaining_rolls,0)),true);
  v_potions := jsonb_set(v_potions,'{angelMode}',to_jsonb(coalesce(v_heaven.potion_id,'')),true);
  return jsonb_set(coalesce(p_save,'{}'::jsonb),'{potions}',v_potions,true);
end;
$function$;

create or replace function public.get_player_potion_state()
returns jsonb
language plpgsql
stable
security definer
set search_path to ''
as $function$
declare v_uid uuid := auth.uid(); v_save jsonb; v_state jsonb; v_updated timestamptz;
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  select save_data,updated_at into v_save,v_updated from public.game_saves where user_id=v_uid;
  v_state := private.refresh_player_potion_save(v_uid,coalesce(v_save,'{}'::jsonb));
  return jsonb_build_object('potions',v_state->'potions','save_data',v_state,'updated_at',v_updated);
end;
$function$;

create or replace function public.craft_player_potion(p_potion_id text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_save jsonb;
  v_bag jsonb;
  v_potions jsonb;
  v_materials jsonb;
  v_recipe jsonb;
  v_item record;
  v_have integer;
  v_stash integer;
  v_need integer;
  v_take integer;
  v_updated timestamptz := clock_timestamp();
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  v_recipe := case p_potion_id
    when 'luck1' then '[{"id":"d5","qty":2}]'::jsonb
    when 'luck2' then '[{"id":"d7","qty":2},{"id":"d9","qty":1}]'::jsonb
    when 'luck3' then '[{"id":"d11","qty":2},{"id":"d14","qty":1}]'::jsonb
    when 'speed1' then '[{"id":"d7","qty":2}]'::jsonb
    when 'speed2' then '[{"id":"d9","qty":2},{"id":"d8","qty":1}]'::jsonb
    when 'money1' then '[{"id":"d8","qty":2},{"id":"d10","qty":1}]'::jsonb
    when 'money2' then '[{"id":"d11","qty":2},{"id":"d14","qty":1},{"id":"potion:money1","qty":1}]'::jsonb
    when 'angel1' then '[{"id":"d16","qty":2},{"id":"d17","qty":1}]'::jsonb
    when 'angel2' then '[{"id":"potion:angel1","qty":1},{"id":"potion:luck2","qty":10},{"id":"d18","qty":1}]'::jsonb
    when 'angel3' then '[{"id":"potion:angel2","qty":1},{"id":"d29","qty":1},{"id":"d19","qty":1}]'::jsonb
    else null
  end;
  if v_recipe is null then raise exception 'invalid_potion_recipe' using errcode='22023'; end if;

  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;
  if v_heaven_mode is not null then
    if v_charge<=1 then
      delete from private.player_heaven_potion_effects where user_id=v_uid;
    else
      update private.player_heaven_potion_effects set remaining_rolls=v_charge-1,updated_at=v_now where user_id=v_uid;
    end if;
  end if;

  v_bag := coalesce(v_save->'bag','{}'::jsonb);
  v_potions := coalesce(v_save->'potions','{}'::jsonb);
  v_materials := case when jsonb_typeof(v_potions->'materials')='object' then v_potions->'materials' else '{}'::jsonb end;

  for v_item in select * from jsonb_to_recordset(v_recipe) as x(id text,qty integer) loop
    if left(v_item.id,7)='potion:' then
      if right(v_item.id,length(v_item.id)-7) in ('angel1','angel2','angel3') then
        select quantity into v_have from private.player_heaven_potion_inventory
         where user_id=v_uid and potion_id=right(v_item.id,length(v_item.id)-7) for update;
      else
        select quantity into v_have from private.player_potion_inventory
         where user_id=v_uid and potion_id=right(v_item.id,length(v_item.id)-7) for update;
      end if;
      if coalesce(v_have,0)<v_item.qty then raise exception 'potion_material_insufficient' using errcode='22023'; end if;
    else
      v_have := coalesce(nullif(v_materials->>v_item.id,'')::integer,0)
              + coalesce(nullif(v_bag->>v_item.id,'')::integer,0);
      if v_have<v_item.qty then raise exception 'potion_material_insufficient' using errcode='22023'; end if;
    end if;
  end loop;

  for v_item in select * from jsonb_to_recordset(v_recipe) as x(id text,qty integer) loop
    if left(v_item.id,7)='potion:' then
      if right(v_item.id,length(v_item.id)-7) in ('angel1','angel2','angel3') then
        update private.player_heaven_potion_inventory
           set quantity=quantity-v_item.qty,updated_at=v_updated
         where user_id=v_uid and potion_id=right(v_item.id,length(v_item.id)-7);
      else
        update private.player_potion_inventory
           set quantity=quantity-v_item.qty,updated_at=v_updated
         where user_id=v_uid and potion_id=right(v_item.id,length(v_item.id)-7);
      end if;
    else
      v_stash := coalesce(nullif(v_materials->>v_item.id,'')::integer,0);
      v_take := least(v_stash,v_item.qty);
      v_need := v_item.qty-v_take;
      if v_take>0 then
        v_materials := case when v_stash=v_take then v_materials-v_item.id
          else jsonb_set(v_materials,array[v_item.id],to_jsonb(v_stash-v_take),true) end;
      end if;
      if v_need>0 then
        v_have := coalesce(nullif(v_bag->>v_item.id,'')::integer,0)-v_need;
        v_bag := case when v_have<=0 then v_bag-v_item.id
          else jsonb_set(v_bag,array[v_item.id],to_jsonb(v_have),true) end;
      end if;
    end if;
  end loop;

  if p_potion_id in ('angel1','angel2','angel3') then
    perform private.grant_player_heaven_potions(v_uid,p_potion_id,1);
  else
    insert into private.player_potion_inventory(user_id,potion_id,quantity,updated_at)
    values(v_uid,p_potion_id,1,v_updated)
    on conflict(user_id,potion_id) do update
      set quantity=private.player_potion_inventory.quantity+1,updated_at=excluded.updated_at
      where private.player_potion_inventory.quantity<100000;
    if not found then raise exception 'potion_inventory_limit' using errcode='22003'; end if;
  end if;

  v_save := jsonb_set(v_save,'{bag}',v_bag,true);
  v_potions := jsonb_set(v_potions,'{materials}',v_materials,true);
  v_save := jsonb_set(v_save,'{potions}',v_potions,true);
  v_save := private.refresh_player_potion_save(v_uid,v_save);
  v_save := jsonb_set(v_save,'{quest,craft}',to_jsonb(coalesce(nullif(v_save#>>'{quest,craft}','')::integer,0)+1),true);
  update public.game_saves set save_data=v_save,updated_at=v_updated where user_id=v_uid;
  return jsonb_build_object('ok',true,'save_data',v_save,'updated_at',v_updated);
end;
$function$;

create or replace function public.use_player_potion(p_potion_id text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_category text;
  v_expiry timestamptz;
  v_effect private.player_timed_potion_effects%rowtype;
  v_quantity integer;
  v_save jsonb;
  v_updated timestamptz := clock_timestamp();
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;
  v_category := case when p_potion_id in ('luck1','luck2','luck3') then 'luck'
                     when p_potion_id in ('speed1','speed2') then 'speed'
                     when p_potion_id in ('money1','money2') then 'money' end;
  if v_category is null then raise exception 'invalid_timed_potion' using errcode='22023'; end if;

  select quantity into v_quantity from private.player_potion_inventory
   where user_id=v_uid and potion_id=p_potion_id for update;
  if not found or v_quantity<1 then raise exception 'potion_not_owned' using errcode='22023'; end if;
  select * into v_effect from private.player_timed_potion_effects where user_id=v_uid for update;
  if not found then
    insert into private.player_timed_potion_effects(user_id) values(v_uid)
    on conflict(user_id) do nothing;
    select * into v_effect from private.player_timed_potion_effects where user_id=v_uid for update;
  end if;

  if v_category='luck' then
    v_expiry := case when v_effect.luck_potion_id=p_potion_id and v_effect.luck_expires_at>v_updated
      then v_effect.luck_expires_at else v_updated end + interval '5 minutes';
    update private.player_timed_potion_effects set luck_potion_id=p_potion_id,luck_expires_at=v_expiry,updated_at=v_updated where user_id=v_uid;
  elsif v_category='speed' then
    v_expiry := case when v_effect.speed_potion_id=p_potion_id and v_effect.speed_expires_at>v_updated
      then v_effect.speed_expires_at else v_updated end + interval '5 minutes';
    update private.player_timed_potion_effects set speed_potion_id=p_potion_id,speed_expires_at=v_expiry,updated_at=v_updated where user_id=v_uid;
  else
    v_expiry := case when v_effect.money_potion_id=p_potion_id and v_effect.money_expires_at>v_updated
      then v_effect.money_expires_at else v_updated end + interval '5 minutes';
    update private.player_timed_potion_effects set money_potion_id=p_potion_id,money_expires_at=v_expiry,updated_at=v_updated where user_id=v_uid;
  end if;
  update private.player_potion_inventory set quantity=quantity-1,updated_at=v_updated where user_id=v_uid and potion_id=p_potion_id;

  v_save := private.refresh_player_potion_save(v_uid,v_save);
  update public.game_saves set save_data=v_save,updated_at=v_updated where user_id=v_uid;
  return jsonb_build_object('ok',true,'potion_id',p_potion_id,'category',v_category,
    'expires_at',v_expiry,'save_data',v_save,'updated_at',v_updated);
end;
$function$;

create or replace function public.use_heaven_potion(p_potion_id text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_quantity integer;
  v_active_id text;
  v_activation jsonb;
  v_save jsonb;
  v_updated timestamptz := clock_timestamp();
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  if p_potion_id not in ('angel1','angel2','angel3') then raise exception 'invalid_heaven_potion' using errcode='22023'; end if;
  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;
  select quantity into v_quantity from private.player_heaven_potion_inventory
   where user_id=v_uid and potion_id=p_potion_id for update;
  if not found or v_quantity<1 then raise exception 'heaven_potion_not_owned' using errcode='22023'; end if;
  select potion_id into v_active_id from private.player_heaven_potion_effects where user_id=v_uid for update;
  if found and v_active_id<>p_potion_id then raise exception 'heaven_potion_already_active' using errcode='55000'; end if;
  update private.player_heaven_potion_inventory set quantity=quantity-1,updated_at=v_updated
   where user_id=v_uid and potion_id=p_potion_id;
  v_activation := private.activate_player_heaven_potion_effect(v_uid,p_potion_id,1);
  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;
  v_save := private.refresh_player_potion_save(v_uid,v_save);
  update public.game_saves set save_data=v_save,updated_at=v_updated where user_id=v_uid;
  return jsonb_build_object('ok',true,'potion_id',p_potion_id,
    'inventory_count',v_quantity-1,'remaining_rolls',(v_activation->>'remaining_rolls')::integer,
    'save_data',v_save,'updated_at',v_updated);
end;
$function$;

create or replace function public.roll_dice(p_request_id uuid,p_device_id text)
returns jsonb
language plpgsql
volatile
security definer
set search_path to ''
as $function$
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
  v_weather_bonus numeric;
  v_potion_multiplier numeric;
  v_item record;
  v_profile_name text;
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  if p_request_id is null then raise exception 'roll_request_id_required' using errcode='22023'; end if;
  if p_device_id is null or length(p_device_id)<8 or length(p_device_id)>128 then
    raise exception 'device_lock_required' using errcode='42501';
  end if;
  perform 1 from public.account_device_locks
   where user_id=v_uid and device_id=p_device_id
     and heartbeat_at>v_now-interval '45 seconds'
   for update;
  if not found then raise exception 'device_lock_expired' using errcode='42501'; end if;

  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;

  select result into v_existing from private.player_roll_requests
   where user_id=v_uid and request_id=p_request_id;
  if found then return v_existing || jsonb_build_object('duplicate',true); end if;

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

  select coalesce(max(nullif(a.details->>'multiplier','')::numeric),1)
    into v_coin_boost
    from public.admin_actions a
   where a.action_type='coin_boost'
     and a.created_at>v_now-interval '24 hours'
     and nullif(a.details->>'starts_at','')::timestamptz<=v_now
     and nullif(a.details->>'expires_at','')::timestamptz>v_now
     and (a.details->>'scope'='all'
       or (a.details->>'scope'='single' and a.details->>'target_user_id'=v_uid::text));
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
  v_heaven2 := v_heaven_mode in ('angel2','angel3');
  select greatest(coalesce(nullif(v_save->>'rolls','')::bigint,0),coalesce(total_rolls,0))+1
    into v_rolls from public.player_profiles where user_id=v_uid;
  if v_rolls is null then v_rolls:=greatest(0,coalesce(nullif(v_save->>'rolls','')::bigint,0))+1; end if;
  v_tenth := mod(v_rolls,10)=0;
  v_charge_bonus := case when coalesce(nullif(v_save->>'petSkillLuckCharges','')::integer,0)>0
    then greatest(0,coalesce(nullif(v_save->>'petSkillLuckBonus','')::integer,100)) else 0 end;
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
      ) order by e.ordinality),'[]'::jsonb)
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
      )) *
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

  v_auto_sold := not v_auto_collected
    and not (v_weather_key is not null and coalesce((v_save->>'autoDepositWeatherEnabled')::boolean,false)
      and exists(select 1 from jsonb_array_elements_text(coalesce(v_save->'autoDepositDice','[]'::jsonb)) x(id) where x.id=v_dice_id))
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
  insert into private.player_roll_requests(user_id,request_id,result,created_at)
  values(v_uid,p_request_id,v_result,v_now);
  return v_result;
end;
$function$;

revoke all on function private.roll_random_below(bigint) from public,anon,authenticated;
revoke all on function private.roll_weather_minute(bigint) from public,anon,authenticated;
revoke all on function private.pet_weight_skill_multiplier(numeric) from public,anon,authenticated;
revoke all on function private.refresh_player_potion_save(uuid,jsonb) from public,anon,authenticated;
grant usage on schema private to service_role;
grant execute on function private.roll_random_below(bigint) to service_role;
grant execute on function private.roll_weather_minute(bigint) to service_role;
grant execute on function private.pet_weight_skill_multiplier(numeric) to service_role;
grant execute on function private.refresh_player_potion_save(uuid,jsonb) to service_role;

revoke all on function public.get_player_potion_state() from public,anon,authenticated;
revoke all on function public.craft_player_potion(text) from public,anon,authenticated;
revoke all on function public.use_player_potion(text) from public,anon,authenticated;
revoke all on function public.use_heaven_potion(text) from public,anon,authenticated;
revoke all on function public.roll_dice(uuid,text) from public,anon,authenticated;
grant execute on function public.get_player_potion_state() to authenticated;
grant execute on function public.craft_player_potion(text) to authenticated;
grant execute on function public.use_player_potion(text) to authenticated;
grant execute on function public.use_heaven_potion(text) to authenticated;
grant execute on function public.roll_dice(uuid,text) to authenticated;

-- The full-save legacy RPC is no longer an allowed write path. All cloud clients use delta sync.
revoke all on function public.sync_player_game_save(timestamptz,jsonb,jsonb) from public,anon,authenticated;

-- Rebuild the delta save boundary so only preferences may be client-patched. Roll results,
-- inventory, currency, pet ownership, potion inventory/effects and skill charges are server-owned.
create or replace function public.sync_player_game_save_delta(
  p_expected_updated_at timestamptz,
  p_save_patch jsonb,
  p_profile jsonb
)
returns jsonb
language plpgsql
security definer
set search_path to 'public','pg_temp'
as $function$
declare
  v_user_id uuid := auth.uid();
  v_now timestamptz := clock_timestamp();
  v_current_updated_at timestamptz;
  v_current_save jsonb;
  v_next_save jsonb;
  v_saved_data jsonb;
  v_safe_patch jsonb;
  v_safe_potions jsonb;
  v_effective_rolls bigint;
begin
  if v_user_id is null then raise exception 'Authentication required' using errcode='42501'; end if;
  if jsonb_typeof(p_save_patch) is distinct from 'object'
     or jsonb_typeof(p_profile) is distinct from 'object' then
    raise exception 'Invalid save patch' using errcode='22023';
  end if;
  if exists(select 1 from jsonb_object_keys(p_save_patch) k(key) where key not in (
    'dumplingWeatherRewardClaimed','pets','equippedPetUids','petDiscovered','rollHistory',
    'petSkillLuckCharges','petSkillLuckBonus','petSkillDaily','petSkillLogin','petSkillSpeed',
    'name','joined','rolls','bag','bagCapacity','first','rollCounts','lockedDice','gloves',
    'equipped','items','equippedItem','best','coins','currencyVersion','adminGrantApplied',
    'autoSellThreshold','autoDeleteDice','autoSold','autoDepositWeatherEnabled','autoDepositThreshold',
    'autoDepositDice','questDate','quest','dailyQuestCompletions','weatherConvertAt','achievements',
    'achievementRulesVersion','potions','petAutoSellRarities','halloweenUnlocked','dailyShop',
    'giftCoins','purchasedEventEggs','moneyPotionRemainder','moneyPotionRemainder'
  )) then raise exception 'Save patch contains unsupported fields' using errcode='22023'; end if;
  if exists(select 1 from jsonb_object_keys(p_profile) k(key) where key not in (
    'username','unique_dice','rarest_den','pet_income_per_second','achievement_count','achievement_reached_at'
  )) then raise exception 'Profile patch contains unsupported fields' using errcode='22023'; end if;
  if pg_column_size(p_save_patch)>2097152 then raise exception 'Save patch is too large' using errcode='22023'; end if;

  v_safe_patch:=p_save_patch-array[
    'dumplingWeatherRewardClaimed','pets','petDiscovered','potions','petSkillLuckCharges',
    'petSkillLuckBonus','petSkillDaily','petSkillLogin','petSkillSpeed','rolls','bag','first',
    'rollCounts','gloves','items','equippedItem','best','coins','currencyVersion','adminGrantApplied',
    'autoSold','giftCoins','purchasedEventEggs','halloweenUnlocked','moneyPotionRemainder'
  ]::text[];
  if p_save_patch ? 'potions' then
    v_safe_potions:=coalesce(p_save_patch->'potions','{}'::jsonb)
      - array['inventory','materials','active','activeSpeed','activeMoney','angelCharges','angelMode']::text[];
  else
    v_safe_potions:=null;
  end if;

  select save_data,updated_at into v_current_save,v_current_updated_at
    from public.game_saves where user_id=v_user_id for update;

  if not found then
    if p_expected_updated_at is not null then
      return jsonb_build_object('ok',false,'conflict',true,'updated_at',null);
    end if;
    -- New cloud accounts begin with a clean server-issued baseline. Local snapshots
    -- cannot bootstrap dice, coins, pets, equipment, potion inventory or roll counts.
    v_next_save:=jsonb_build_object(
      'bag','{}'::jsonb,'rolls',0,'coins',0,'first','{}'::jsonb,'rollCounts','{}'::jsonb,
      'best','{}'::jsonb,'gloves',jsonb_build_object('g0',1),'equipped','g0',
      'pets','[]'::jsonb,'equippedPetUids','[]'::jsonb,'petSkillLuckCharges',0,
      'petSkillLuckBonus',0,'petSkillDaily',jsonb_build_object('date',(v_now at time zone 'Asia/Taipei')::date,'s4',0,'s5',0),
      'potions',jsonb_build_object('inventory','{}'::jsonb,'materials','{}'::jsonb,
        'active',jsonb_build_object('type','','expiresAt',0),
        'activeSpeed',jsonb_build_object('type','','expiresAt',0),
        'activeMoney',jsonb_build_object('type','','expiresAt',0),'angelCharges',0,'angelMode',''),
      'bagCapacity',35
    ) || (v_safe_patch-array['equipped','equippedPetUids']::text[]);
    if v_safe_potions is not null then
      v_next_save:=jsonb_set(v_next_save,'{potions}',coalesce(v_next_save->'potions','{}'::jsonb)||v_safe_potions,true);
    end if;
    insert into private.player_roll_authority(user_id,legacy_bootstrap)
    values(v_user_id,true) on conflict(user_id) do nothing;
    insert into public.game_saves(user_id,save_data,updated_at) values(v_user_id,v_next_save,v_now)
    on conflict(user_id) do nothing returning save_data,updated_at into v_saved_data,v_current_updated_at;
    if not found then
      select updated_at into v_current_updated_at from public.game_saves where user_id=v_user_id;
      return jsonb_build_object('ok',false,'conflict',true,'updated_at',v_current_updated_at);
    end if;
  else
    if p_expected_updated_at is null or v_current_updated_at is distinct from p_expected_updated_at then
      return jsonb_build_object('ok',false,'conflict',true,'updated_at',v_current_updated_at);
    end if;
    v_next_save:=coalesce(v_current_save,'{}'::jsonb)||v_safe_patch;
    if v_safe_potions is not null then
      v_next_save:=jsonb_set(v_next_save,'{potions}',
        coalesce(v_current_save->'potions','{}'::jsonb)||v_safe_potions,true);
    end if;
    if v_safe_patch ? 'equipped' and coalesce((v_current_save->'gloves'->>(v_safe_patch->>'equipped'))::integer,0)<=0 then
      v_next_save:=jsonb_set(v_next_save,'{equipped}',coalesce(v_current_save->'equipped','"g0"'::jsonb),true);
    end if;
    if v_safe_patch ? 'equippedPetUids' and (
      jsonb_typeof(v_safe_patch->'equippedPetUids') is distinct from 'array'
      or jsonb_array_length(v_safe_patch->'equippedPetUids')>3
      or exists(
        select 1 from jsonb_array_elements_text(v_safe_patch->'equippedPetUids') requested(uid)
        where not exists(select 1 from jsonb_array_elements(coalesce(v_current_save->'pets','[]'::jsonb)) owned(pet)
          where pet->>'uid'=requested.uid)
      )
    ) then
      v_next_save:=jsonb_set(v_next_save,'{equippedPetUids}',coalesce(v_current_save->'equippedPetUids','[]'::jsonb),true);
    end if;
  end if;

  v_effective_rolls:=greatest(
    coalesce(nullif(v_next_save->>'rolls','')::bigint,0),
    coalesce((select total_rolls from public.player_profiles where user_id=v_user_id),0)
  );
  v_next_save:=jsonb_set(v_next_save,'{rolls}',to_jsonb(v_effective_rolls),true);
  update public.game_saves set save_data=v_next_save,updated_at=v_now
   where user_id=v_user_id and (v_current_updated_at is null or updated_at=v_current_updated_at)
  returning save_data,updated_at into v_saved_data,v_current_updated_at;
  if not found then return jsonb_build_object('ok',false,'conflict',true,'updated_at',null); end if;

  insert into public.player_profiles(user_id,username,total_rolls,unique_dice,rarest_den,coins,
    pet_income_per_second,achievement_count,achievement_reached_at,last_seen,updated_at)
  values(v_user_id,coalesce(nullif(v_saved_data->>'name',''),'旅人'),v_effective_rolls,
    (select count(*)::integer from jsonb_object_keys(coalesce(v_saved_data->'first','{}'::jsonb))),
    coalesce(nullif(v_saved_data->'best'->>'den','')::bigint,0),
    greatest(0,coalesce(nullif(v_saved_data->>'coins','')::bigint,0)),
    greatest(0,coalesce(nullif(p_profile->>'pet_income_per_second','')::bigint,0)),
    greatest(0,coalesce(nullif(p_profile->>'achievement_count','')::integer,0)),
    nullif(p_profile->>'achievement_reached_at','')::timestamptz,v_now,v_now)
  on conflict(user_id) do update set
    username=excluded.username,total_rolls=greatest(public.player_profiles.total_rolls,excluded.total_rolls),
    unique_dice=excluded.unique_dice,rarest_den=greatest(public.player_profiles.rarest_den,excluded.rarest_den),
    coins=excluded.coins,pet_income_per_second=excluded.pet_income_per_second,
    achievement_count=excluded.achievement_count,achievement_reached_at=excluded.achievement_reached_at,
    last_seen=excluded.last_seen,updated_at=excluded.updated_at;

  return jsonb_build_object('ok',true,'conflict',false,'updated_at',v_current_updated_at,'total_rolls',v_effective_rolls);
end;
$function$;

revoke all on function public.sync_player_game_save_delta(timestamptz,jsonb,jsonb) from public,anon;
grant execute on function public.sync_player_game_save_delta(timestamptz,jsonb,jsonb) to authenticated;

comment on function public.roll_dice(uuid,text) is
  'T-0006 atomic server-authoritative CSPRNG roll. Result, inventory, counters, potion/skill consumption and rarest guild scoring commit together.';
comment on table private.player_roll_requests is
  'T-0006 idempotency ledger: one authoritative result per user/request UUID.';
 then (gs.save_data #>> '{potions,activeSpeed,expiresAt}')::numeric else 0 end > extract(epoch from clock_timestamp())*1000
            then gs.save_data #>> '{potions,activeSpeed,type}' end,
       case when gs.save_data #>> '{potions,activeSpeed,type}' in ('speed1','speed2')
                  and coalesce(nullif(gs.save_data #>> '{potions,activeSpeed,expiresAt}','')::numeric,0) > extract(epoch from clock_timestamp())*1000
            then to_timestamp((gs.save_data #>> '{potions,activeSpeed,expiresAt}')::numeric/1000) end,
       case when gs.save_data #>> '{potions,activeMoney,type}' in ('money1','money2')
                  and coalesce(nullif(gs.save_data #>> '{potions,activeMoney,expiresAt}','')::numeric,0) > extract(epoch from clock_timestamp())*1000
            then gs.save_data #>> '{potions,activeMoney,type}' end,
       case when gs.save_data #>> '{potions,activeMoney,type}' in ('money1','money2')
                  and coalesce(nullif(gs.save_data #>> '{potions,activeMoney,expiresAt}','')::numeric,0) > extract(epoch from clock_timestamp())*1000
            then to_timestamp((gs.save_data #>> '{potions,activeMoney,expiresAt}')::numeric/1000) end
  from public.game_saves gs
on conflict(user_id) do nothing;

create table if not exists private.player_roll_requests (
  user_id uuid not null references auth.users(id) on delete cascade,
  request_id uuid not null,
  result jsonb not null,
  created_at timestamptz not null default clock_timestamp(),
  primary key(user_id,request_id)
);
alter table private.player_roll_requests enable row level security;
revoke all on table private.player_roll_requests from public,anon,authenticated;

create or replace function private.roll_random_below(p_upper bigint)
returns bigint
language plpgsql
volatile
security definer
set search_path to ''
as $function$
declare
  v_bytes bytea;
  v_value bigint;
  v_limit numeric;
  v_i integer;
begin
  if p_upper is null or p_upper <= 0 then
    raise exception 'invalid_random_range' using errcode='22023';
  end if;
  v_limit := floor(72057594037927936::numeric / p_upper) * p_upper;
  loop
    v_bytes := extensions.gen_random_bytes(7);
    v_value := 0;
    for v_i in 0..6 loop
      v_value := v_value * 256 + get_byte(v_bytes,v_i);
    end loop;
    if v_value::numeric < v_limit then
      return mod(v_value,p_upper);
    end if;
  end loop;
end;
$function$;

create or replace function private.roll_weather_minute(p_minute bigint)
returns numeric
language plpgsql
immutable
set search_path to ''
as $function$
declare
  v_x bigint;
begin
  v_x := mod(p_minute,4294967296)::bigint # 2654435769;
  v_x := mod(((v_x # (v_x >> 16))::numeric * 569420461),4294967296)::bigint;
  v_x := mod(((v_x # (v_x >> 15))::numeric * 1935289751),4294967296)::bigint;
  v_x := (v_x # (v_x >> 15));
  return v_x::numeric / 4294967296::numeric;
end;
$function$;

create or replace function private.pet_weight_skill_multiplier(p_kg numeric)
returns numeric
language sql
immutable
set search_path to ''
as $function$
  select case
    when coalesce(p_kg,1)<100 then 1
    when p_kg<=200 then 1.2
    when p_kg<=500 then 1.5
    when p_kg<=1000 then 1.8
    when p_kg<=2000 then 2
    when p_kg<=5000 then 2.5
    when p_kg<=10000 then 2.8
    when p_kg<=40000 then 3
    when p_kg<=100000 then 3.5
    when p_kg<=500000 then 3.8
    when p_kg<=3000000 then 4
    else 4.5
  end;
$function$;

create or replace function private.refresh_player_potion_save(p_user_id uuid,p_save jsonb)
returns jsonb
language plpgsql
volatile
security definer
set search_path to ''
as $function$
declare
  v_potions jsonb := coalesce(p_save->'potions','{}'::jsonb);
  v_inventory jsonb := '{}'::jsonb;
  v_effect private.player_timed_potion_effects%rowtype;
  v_heaven private.player_heaven_potion_effects%rowtype;
  v_item record;
begin
  for v_item in
    select potion_id,quantity from private.player_potion_inventory where user_id=p_user_id
    union all
    select potion_id,quantity from private.player_heaven_potion_inventory where user_id=p_user_id
  loop
    v_inventory := jsonb_set(v_inventory,array[v_item.potion_id],to_jsonb(v_item.quantity),true);
  end loop;
  select * into v_effect from private.player_timed_potion_effects where user_id=p_user_id;
  select * into v_heaven from private.player_heaven_potion_effects where user_id=p_user_id;

  v_potions := jsonb_set(v_potions,'{inventory}',v_inventory,true);
  v_potions := jsonb_set(v_potions,'{active}',jsonb_build_object(
    'type',case when v_effect.luck_expires_at>clock_timestamp() then v_effect.luck_potion_id else '' end,
    'expiresAt',case when v_effect.luck_expires_at>clock_timestamp() then floor(extract(epoch from v_effect.luck_expires_at)*1000) else 0 end
  ),true);
  v_potions := jsonb_set(v_potions,'{activeSpeed}',jsonb_build_object(
    'type',case when v_effect.speed_expires_at>clock_timestamp() then v_effect.speed_potion_id else '' end,
    'expiresAt',case when v_effect.speed_expires_at>clock_timestamp() then floor(extract(epoch from v_effect.speed_expires_at)*1000) else 0 end
  ),true);
  v_potions := jsonb_set(v_potions,'{activeMoney}',jsonb_build_object(
    'type',case when v_effect.money_expires_at>clock_timestamp() then v_effect.money_potion_id else '' end,
    'expiresAt',case when v_effect.money_expires_at>clock_timestamp() then floor(extract(epoch from v_effect.money_expires_at)*1000) else 0 end
  ),true);
  v_potions := jsonb_set(v_potions,'{angelCharges}',to_jsonb(coalesce(v_heaven.remaining_rolls,0)),true);
  v_potions := jsonb_set(v_potions,'{angelMode}',to_jsonb(coalesce(v_heaven.potion_id,'')),true);
  return jsonb_set(coalesce(p_save,'{}'::jsonb),'{potions}',v_potions,true);
end;
$function$;

create or replace function public.get_player_potion_state()
returns jsonb
language plpgsql
stable
security definer
set search_path to ''
as $function$
declare v_uid uuid := auth.uid(); v_save jsonb; v_state jsonb; v_updated timestamptz;
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  select save_data,updated_at into v_save,v_updated from public.game_saves where user_id=v_uid;
  v_state := private.refresh_player_potion_save(v_uid,coalesce(v_save,'{}'::jsonb));
  return jsonb_build_object('potions',v_state->'potions','save_data',v_state,'updated_at',v_updated);
end;
$function$;

create or replace function public.craft_player_potion(p_potion_id text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_save jsonb;
  v_bag jsonb;
  v_potions jsonb;
  v_materials jsonb;
  v_recipe jsonb;
  v_item record;
  v_have integer;
  v_stash integer;
  v_need integer;
  v_take integer;
  v_updated timestamptz := clock_timestamp();
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  v_recipe := case p_potion_id
    when 'luck1' then '[{"id":"d5","qty":2}]'::jsonb
    when 'luck2' then '[{"id":"d7","qty":2},{"id":"d9","qty":1}]'::jsonb
    when 'luck3' then '[{"id":"d11","qty":2},{"id":"d14","qty":1}]'::jsonb
    when 'speed1' then '[{"id":"d7","qty":2}]'::jsonb
    when 'speed2' then '[{"id":"d9","qty":2},{"id":"d8","qty":1}]'::jsonb
    when 'money1' then '[{"id":"d8","qty":2},{"id":"d10","qty":1}]'::jsonb
    when 'money2' then '[{"id":"d11","qty":2},{"id":"d14","qty":1},{"id":"potion:money1","qty":1}]'::jsonb
    when 'angel1' then '[{"id":"d16","qty":2},{"id":"d17","qty":1}]'::jsonb
    when 'angel2' then '[{"id":"potion:angel1","qty":1},{"id":"potion:luck2","qty":10},{"id":"d18","qty":1}]'::jsonb
    when 'angel3' then '[{"id":"potion:angel2","qty":1},{"id":"d29","qty":1},{"id":"d19","qty":1}]'::jsonb
    else null
  end;
  if v_recipe is null then raise exception 'invalid_potion_recipe' using errcode='22023'; end if;

  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;
  if v_heaven_mode is not null then
    if v_charge<=1 then
      delete from private.player_heaven_potion_effects where user_id=v_uid;
    else
      update private.player_heaven_potion_effects set remaining_rolls=v_charge-1,updated_at=v_now where user_id=v_uid;
    end if;
  end if;

  v_bag := coalesce(v_save->'bag','{}'::jsonb);
  v_potions := coalesce(v_save->'potions','{}'::jsonb);
  v_materials := case when jsonb_typeof(v_potions->'materials')='object' then v_potions->'materials' else '{}'::jsonb end;

  for v_item in select * from jsonb_to_recordset(v_recipe) as x(id text,qty integer) loop
    if left(v_item.id,7)='potion:' then
      if right(v_item.id,length(v_item.id)-7) in ('angel1','angel2','angel3') then
        select quantity into v_have from private.player_heaven_potion_inventory
         where user_id=v_uid and potion_id=right(v_item.id,length(v_item.id)-7) for update;
      else
        select quantity into v_have from private.player_potion_inventory
         where user_id=v_uid and potion_id=right(v_item.id,length(v_item.id)-7) for update;
      end if;
      if coalesce(v_have,0)<v_item.qty then raise exception 'potion_material_insufficient' using errcode='22023'; end if;
    else
      v_have := coalesce(nullif(v_materials->>v_item.id,'')::integer,0)
              + coalesce(nullif(v_bag->>v_item.id,'')::integer,0);
      if v_have<v_item.qty then raise exception 'potion_material_insufficient' using errcode='22023'; end if;
    end if;
  end loop;

  for v_item in select * from jsonb_to_recordset(v_recipe) as x(id text,qty integer) loop
    if left(v_item.id,7)='potion:' then
      if right(v_item.id,length(v_item.id)-7) in ('angel1','angel2','angel3') then
        update private.player_heaven_potion_inventory
           set quantity=quantity-v_item.qty,updated_at=v_updated
         where user_id=v_uid and potion_id=right(v_item.id,length(v_item.id)-7);
      else
        update private.player_potion_inventory
           set quantity=quantity-v_item.qty,updated_at=v_updated
         where user_id=v_uid and potion_id=right(v_item.id,length(v_item.id)-7);
      end if;
    else
      v_stash := coalesce(nullif(v_materials->>v_item.id,'')::integer,0);
      v_take := least(v_stash,v_item.qty);
      v_need := v_item.qty-v_take;
      if v_take>0 then
        v_materials := case when v_stash=v_take then v_materials-v_item.id
          else jsonb_set(v_materials,array[v_item.id],to_jsonb(v_stash-v_take),true) end;
      end if;
      if v_need>0 then
        v_have := coalesce(nullif(v_bag->>v_item.id,'')::integer,0)-v_need;
        v_bag := case when v_have<=0 then v_bag-v_item.id
          else jsonb_set(v_bag,array[v_item.id],to_jsonb(v_have),true) end;
      end if;
    end if;
  end loop;

  if p_potion_id in ('angel1','angel2','angel3') then
    perform private.grant_player_heaven_potions(v_uid,p_potion_id,1);
  else
    insert into private.player_potion_inventory(user_id,potion_id,quantity,updated_at)
    values(v_uid,p_potion_id,1,v_updated)
    on conflict(user_id,potion_id) do update
      set quantity=private.player_potion_inventory.quantity+1,updated_at=excluded.updated_at
      where private.player_potion_inventory.quantity<100000;
    if not found then raise exception 'potion_inventory_limit' using errcode='22003'; end if;
  end if;

  v_save := jsonb_set(v_save,'{bag}',v_bag,true);
  v_potions := jsonb_set(v_potions,'{materials}',v_materials,true);
  v_save := jsonb_set(v_save,'{potions}',v_potions,true);
  v_save := private.refresh_player_potion_save(v_uid,v_save);
  v_save := jsonb_set(v_save,'{quest,craft}',to_jsonb(coalesce(nullif(v_save#>>'{quest,craft}','')::integer,0)+1),true);
  update public.game_saves set save_data=v_save,updated_at=v_updated where user_id=v_uid;
  return jsonb_build_object('ok',true,'save_data',v_save,'updated_at',v_updated);
end;
$function$;

create or replace function public.use_player_potion(p_potion_id text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_category text;
  v_expiry timestamptz;
  v_effect private.player_timed_potion_effects%rowtype;
  v_quantity integer;
  v_save jsonb;
  v_updated timestamptz := clock_timestamp();
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;
  v_category := case when p_potion_id in ('luck1','luck2','luck3') then 'luck'
                     when p_potion_id in ('speed1','speed2') then 'speed'
                     when p_potion_id in ('money1','money2') then 'money' end;
  if v_category is null then raise exception 'invalid_timed_potion' using errcode='22023'; end if;

  select quantity into v_quantity from private.player_potion_inventory
   where user_id=v_uid and potion_id=p_potion_id for update;
  if not found or v_quantity<1 then raise exception 'potion_not_owned' using errcode='22023'; end if;
  select * into v_effect from private.player_timed_potion_effects where user_id=v_uid for update;
  if not found then
    insert into private.player_timed_potion_effects(user_id) values(v_uid)
    on conflict(user_id) do nothing;
    select * into v_effect from private.player_timed_potion_effects where user_id=v_uid for update;
  end if;

  if v_category='luck' then
    v_expiry := case when v_effect.luck_potion_id=p_potion_id and v_effect.luck_expires_at>v_updated
      then v_effect.luck_expires_at else v_updated end + interval '5 minutes';
    update private.player_timed_potion_effects set luck_potion_id=p_potion_id,luck_expires_at=v_expiry,updated_at=v_updated where user_id=v_uid;
  elsif v_category='speed' then
    v_expiry := case when v_effect.speed_potion_id=p_potion_id and v_effect.speed_expires_at>v_updated
      then v_effect.speed_expires_at else v_updated end + interval '5 minutes';
    update private.player_timed_potion_effects set speed_potion_id=p_potion_id,speed_expires_at=v_expiry,updated_at=v_updated where user_id=v_uid;
  else
    v_expiry := case when v_effect.money_potion_id=p_potion_id and v_effect.money_expires_at>v_updated
      then v_effect.money_expires_at else v_updated end + interval '5 minutes';
    update private.player_timed_potion_effects set money_potion_id=p_potion_id,money_expires_at=v_expiry,updated_at=v_updated where user_id=v_uid;
  end if;
  update private.player_potion_inventory set quantity=quantity-1,updated_at=v_updated where user_id=v_uid and potion_id=p_potion_id;

  v_save := private.refresh_player_potion_save(v_uid,v_save);
  update public.game_saves set save_data=v_save,updated_at=v_updated where user_id=v_uid;
  return jsonb_build_object('ok',true,'potion_id',p_potion_id,'category',v_category,
    'expires_at',v_expiry,'save_data',v_save,'updated_at',v_updated);
end;
$function$;

create or replace function public.use_heaven_potion(p_potion_id text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_quantity integer;
  v_active_id text;
  v_activation jsonb;
  v_save jsonb;
  v_updated timestamptz := clock_timestamp();
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  if p_potion_id not in ('angel1','angel2','angel3') then raise exception 'invalid_heaven_potion' using errcode='22023'; end if;
  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;
  select quantity into v_quantity from private.player_heaven_potion_inventory
   where user_id=v_uid and potion_id=p_potion_id for update;
  if not found or v_quantity<1 then raise exception 'heaven_potion_not_owned' using errcode='22023'; end if;
  select potion_id into v_active_id from private.player_heaven_potion_effects where user_id=v_uid for update;
  if found and v_active_id<>p_potion_id then raise exception 'heaven_potion_already_active' using errcode='55000'; end if;
  update private.player_heaven_potion_inventory set quantity=quantity-1,updated_at=v_updated
   where user_id=v_uid and potion_id=p_potion_id;
  v_activation := private.activate_player_heaven_potion_effect(v_uid,p_potion_id,1);
  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;
  v_save := private.refresh_player_potion_save(v_uid,v_save);
  update public.game_saves set save_data=v_save,updated_at=v_updated where user_id=v_uid;
  return jsonb_build_object('ok',true,'potion_id',p_potion_id,
    'inventory_count',v_quantity-1,'remaining_rolls',(v_activation->>'remaining_rolls')::integer,
    'save_data',v_save,'updated_at',v_updated);
end;
$function$;

create or replace function public.roll_dice(p_request_id uuid,p_device_id text)
returns jsonb
language plpgsql
volatile
security definer
set search_path to ''
as $function$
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
  v_weather_bonus numeric;
  v_potion_multiplier numeric;
  v_item record;
  v_profile_name text;
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  if p_request_id is null then raise exception 'roll_request_id_required' using errcode='22023'; end if;
  if p_device_id is null or length(p_device_id)<8 or length(p_device_id)>128 then
    raise exception 'device_lock_required' using errcode='42501';
  end if;
  perform 1 from public.account_device_locks
   where user_id=v_uid and device_id=p_device_id
     and heartbeat_at>v_now-interval '45 seconds'
   for update;
  if not found then raise exception 'device_lock_expired' using errcode='42501'; end if;

  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;

  select result into v_existing from private.player_roll_requests
   where user_id=v_uid and request_id=p_request_id;
  if found then return v_existing || jsonb_build_object('duplicate',true); end if;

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

  select coalesce(max(nullif(a.details->>'multiplier','')::numeric),1)
    into v_coin_boost
    from public.admin_actions a
   where a.action_type='coin_boost'
     and a.created_at>v_now-interval '24 hours'
     and nullif(a.details->>'starts_at','')::timestamptz<=v_now
     and nullif(a.details->>'expires_at','')::timestamptz>v_now
     and (a.details->>'scope'='all'
       or (a.details->>'scope'='single' and a.details->>'target_user_id'=v_uid::text));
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
  v_heaven2 := v_heaven_mode in ('angel2','angel3');
  select greatest(coalesce(nullif(v_save->>'rolls','')::bigint,0),coalesce(total_rolls,0))+1
    into v_rolls from public.player_profiles where user_id=v_uid;
  if v_rolls is null then v_rolls:=greatest(0,coalesce(nullif(v_save->>'rolls','')::bigint,0))+1; end if;
  v_tenth := mod(v_rolls,10)=0;
  v_charge_bonus := case when coalesce(nullif(v_save->>'petSkillLuckCharges','')::integer,0)>0
    then greatest(0,coalesce(nullif(v_save->>'petSkillLuckBonus','')::integer,100)) else 0 end;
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
      ) order by e.ordinality),'[]'::jsonb)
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
      )) *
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

  v_auto_sold := not v_auto_collected
    and not (v_weather_key is not null and coalesce((v_save->>'autoDepositWeatherEnabled')::boolean,false)
      and exists(select 1 from jsonb_array_elements_text(coalesce(v_save->'autoDepositDice','[]'::jsonb)) x(id) where x.id=v_dice_id))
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
  insert into private.player_roll_requests(user_id,request_id,result,created_at)
  values(v_uid,p_request_id,v_result,v_now);
  return v_result;
end;
$function$;

revoke all on function private.roll_random_below(bigint) from public,anon,authenticated;
revoke all on function private.roll_weather_minute(bigint) from public,anon,authenticated;
revoke all on function private.pet_weight_skill_multiplier(numeric) from public,anon,authenticated;
revoke all on function private.refresh_player_potion_save(uuid,jsonb) from public,anon,authenticated;
grant usage on schema private to service_role;
grant execute on function private.roll_random_below(bigint) to service_role;
grant execute on function private.roll_weather_minute(bigint) to service_role;
grant execute on function private.pet_weight_skill_multiplier(numeric) to service_role;
grant execute on function private.refresh_player_potion_save(uuid,jsonb) to service_role;

revoke all on function public.get_player_potion_state() from public,anon,authenticated;
revoke all on function public.craft_player_potion(text) from public,anon,authenticated;
revoke all on function public.use_player_potion(text) from public,anon,authenticated;
revoke all on function public.use_heaven_potion(text) from public,anon,authenticated;
revoke all on function public.roll_dice(uuid,text) from public,anon,authenticated;
grant execute on function public.get_player_potion_state() to authenticated;
grant execute on function public.craft_player_potion(text) to authenticated;
grant execute on function public.use_player_potion(text) to authenticated;
grant execute on function public.use_heaven_potion(text) to authenticated;
grant execute on function public.roll_dice(uuid,text) to authenticated;

-- The full-save legacy RPC is no longer an allowed write path. All cloud clients use delta sync.
revoke all on function public.sync_player_game_save(timestamptz,jsonb,jsonb) from public,anon,authenticated;

-- Rebuild the delta save boundary so only preferences may be client-patched. Roll results,
-- inventory, currency, pet ownership, potion inventory/effects and skill charges are server-owned.
create or replace function public.sync_player_game_save_delta(
  p_expected_updated_at timestamptz,
  p_save_patch jsonb,
  p_profile jsonb
)
returns jsonb
language plpgsql
security definer
set search_path to 'public','pg_temp'
as $function$
declare
  v_user_id uuid := auth.uid();
  v_now timestamptz := clock_timestamp();
  v_current_updated_at timestamptz;
  v_current_save jsonb;
  v_next_save jsonb;
  v_saved_data jsonb;
  v_safe_patch jsonb;
  v_safe_potions jsonb;
  v_effective_rolls bigint;
begin
  if v_user_id is null then raise exception 'Authentication required' using errcode='42501'; end if;
  if jsonb_typeof(p_save_patch) is distinct from 'object'
     or jsonb_typeof(p_profile) is distinct from 'object' then
    raise exception 'Invalid save patch' using errcode='22023';
  end if;
  if exists(select 1 from jsonb_object_keys(p_save_patch) k(key) where key not in (
    'dumplingWeatherRewardClaimed','pets','equippedPetUids','petDiscovered','rollHistory',
    'petSkillLuckCharges','petSkillLuckBonus','petSkillDaily','petSkillLogin','petSkillSpeed',
    'name','joined','rolls','bag','bagCapacity','first','rollCounts','lockedDice','gloves',
    'equipped','items','equippedItem','best','coins','currencyVersion','adminGrantApplied',
    'autoSellThreshold','autoDeleteDice','autoSold','autoDepositWeatherEnabled','autoDepositThreshold',
    'autoDepositDice','questDate','quest','dailyQuestCompletions','weatherConvertAt','achievements',
    'achievementRulesVersion','potions','petAutoSellRarities','halloweenUnlocked','dailyShop',
    'giftCoins','purchasedEventEggs','moneyPotionRemainder','moneyPotionRemainder'
  )) then raise exception 'Save patch contains unsupported fields' using errcode='22023'; end if;
  if exists(select 1 from jsonb_object_keys(p_profile) k(key) where key not in (
    'username','unique_dice','rarest_den','pet_income_per_second','achievement_count','achievement_reached_at'
  )) then raise exception 'Profile patch contains unsupported fields' using errcode='22023'; end if;
  if pg_column_size(p_save_patch)>2097152 then raise exception 'Save patch is too large' using errcode='22023'; end if;

  v_safe_patch:=p_save_patch-array[
    'dumplingWeatherRewardClaimed','pets','petDiscovered','potions','petSkillLuckCharges',
    'petSkillLuckBonus','petSkillDaily','petSkillLogin','petSkillSpeed','rolls','bag','first',
    'rollCounts','gloves','items','equippedItem','best','coins','currencyVersion','adminGrantApplied',
    'autoSold','giftCoins','purchasedEventEggs','halloweenUnlocked','moneyPotionRemainder'
  ]::text[];
  if p_save_patch ? 'potions' then
    v_safe_potions:=coalesce(p_save_patch->'potions','{}'::jsonb)
      - array['inventory','materials','active','activeSpeed','activeMoney','angelCharges','angelMode']::text[];
  else
    v_safe_potions:=null;
  end if;

  select save_data,updated_at into v_current_save,v_current_updated_at
    from public.game_saves where user_id=v_user_id for update;

  if not found then
    if p_expected_updated_at is not null then
      return jsonb_build_object('ok',false,'conflict',true,'updated_at',null);
    end if;
    -- New cloud accounts begin with a clean server-issued baseline. Local snapshots
    -- cannot bootstrap dice, coins, pets, equipment, potion inventory or roll counts.
    v_next_save:=jsonb_build_object(
      'bag','{}'::jsonb,'rolls',0,'coins',0,'first','{}'::jsonb,'rollCounts','{}'::jsonb,
      'best','{}'::jsonb,'gloves',jsonb_build_object('g0',1),'equipped','g0',
      'pets','[]'::jsonb,'equippedPetUids','[]'::jsonb,'petSkillLuckCharges',0,
      'petSkillLuckBonus',0,'petSkillDaily',jsonb_build_object('date',(v_now at time zone 'Asia/Taipei')::date,'s4',0,'s5',0),
      'potions',jsonb_build_object('inventory','{}'::jsonb,'materials','{}'::jsonb,
        'active',jsonb_build_object('type','','expiresAt',0),
        'activeSpeed',jsonb_build_object('type','','expiresAt',0),
        'activeMoney',jsonb_build_object('type','','expiresAt',0),'angelCharges',0,'angelMode',''),
      'bagCapacity',35
    ) || (v_safe_patch-array['equipped','equippedPetUids']::text[]);
    if v_safe_potions is not null then
      v_next_save:=jsonb_set(v_next_save,'{potions}',coalesce(v_next_save->'potions','{}'::jsonb)||v_safe_potions,true);
    end if;
    insert into private.player_roll_authority(user_id,legacy_bootstrap)
    values(v_user_id,true) on conflict(user_id) do nothing;
    insert into public.game_saves(user_id,save_data,updated_at) values(v_user_id,v_next_save,v_now)
    on conflict(user_id) do nothing returning save_data,updated_at into v_saved_data,v_current_updated_at;
    if not found then
      select updated_at into v_current_updated_at from public.game_saves where user_id=v_user_id;
      return jsonb_build_object('ok',false,'conflict',true,'updated_at',v_current_updated_at);
    end if;
  else
    if p_expected_updated_at is null or v_current_updated_at is distinct from p_expected_updated_at then
      return jsonb_build_object('ok',false,'conflict',true,'updated_at',v_current_updated_at);
    end if;
    v_next_save:=coalesce(v_current_save,'{}'::jsonb)||v_safe_patch;
    if v_safe_potions is not null then
      v_next_save:=jsonb_set(v_next_save,'{potions}',
        coalesce(v_current_save->'potions','{}'::jsonb)||v_safe_potions,true);
    end if;
    if v_safe_patch ? 'equipped' and coalesce((v_current_save->'gloves'->>(v_safe_patch->>'equipped'))::integer,0)<=0 then
      v_next_save:=jsonb_set(v_next_save,'{equipped}',coalesce(v_current_save->'equipped','"g0"'::jsonb),true);
    end if;
    if v_safe_patch ? 'equippedPetUids' and (
      jsonb_typeof(v_safe_patch->'equippedPetUids') is distinct from 'array'
      or jsonb_array_length(v_safe_patch->'equippedPetUids')>3
      or exists(
        select 1 from jsonb_array_elements_text(v_safe_patch->'equippedPetUids') requested(uid)
        where not exists(select 1 from jsonb_array_elements(coalesce(v_current_save->'pets','[]'::jsonb)) owned(pet)
          where pet->>'uid'=requested.uid)
      )
    ) then
      v_next_save:=jsonb_set(v_next_save,'{equippedPetUids}',coalesce(v_current_save->'equippedPetUids','[]'::jsonb),true);
    end if;
  end if;

  v_effective_rolls:=greatest(
    coalesce(nullif(v_next_save->>'rolls','')::bigint,0),
    coalesce((select total_rolls from public.player_profiles where user_id=v_user_id),0)
  );
  v_next_save:=jsonb_set(v_next_save,'{rolls}',to_jsonb(v_effective_rolls),true);
  update public.game_saves set save_data=v_next_save,updated_at=v_now
   where user_id=v_user_id and (v_current_updated_at is null or updated_at=v_current_updated_at)
  returning save_data,updated_at into v_saved_data,v_current_updated_at;
  if not found then return jsonb_build_object('ok',false,'conflict',true,'updated_at',null); end if;

  insert into public.player_profiles(user_id,username,total_rolls,unique_dice,rarest_den,coins,
    pet_income_per_second,achievement_count,achievement_reached_at,last_seen,updated_at)
  values(v_user_id,coalesce(nullif(v_saved_data->>'name',''),'旅人'),v_effective_rolls,
    (select count(*)::integer from jsonb_object_keys(coalesce(v_saved_data->'first','{}'::jsonb))),
    coalesce(nullif(v_saved_data->'best'->>'den','')::bigint,0),
    greatest(0,coalesce(nullif(v_saved_data->>'coins','')::bigint,0)),
    greatest(0,coalesce(nullif(p_profile->>'pet_income_per_second','')::bigint,0)),
    greatest(0,coalesce(nullif(p_profile->>'achievement_count','')::integer,0)),
    nullif(p_profile->>'achievement_reached_at','')::timestamptz,v_now,v_now)
  on conflict(user_id) do update set
    username=excluded.username,total_rolls=greatest(public.player_profiles.total_rolls,excluded.total_rolls),
    unique_dice=excluded.unique_dice,rarest_den=greatest(public.player_profiles.rarest_den,excluded.rarest_den),
    coins=excluded.coins,pet_income_per_second=excluded.pet_income_per_second,
    achievement_count=excluded.achievement_count,achievement_reached_at=excluded.achievement_reached_at,
    last_seen=excluded.last_seen,updated_at=excluded.updated_at;

  return jsonb_build_object('ok',true,'conflict',false,'updated_at',v_current_updated_at,'total_rolls',v_effective_rolls);
end;
$function$;

revoke all on function public.sync_player_game_save_delta(timestamptz,jsonb,jsonb) from public,anon;
grant execute on function public.sync_player_game_save_delta(timestamptz,jsonb,jsonb) to authenticated;

comment on function public.roll_dice(uuid,text) is
  'T-0006 atomic server-authoritative CSPRNG roll. Result, inventory, counters, potion/skill consumption and rarest guild scoring commit together.';
comment on table private.player_roll_requests is
  'T-0006 idempotency ledger: one authoritative result per user/request UUID.';
 then (gs.save_data #>> '{potions,active,expiresAt}')::numeric else 0 end > extract(epoch from clock_timestamp())*1000
            then gs.save_data #>> '{potions,active,type}' end,
       case when gs.save_data #>> '{potions,active,type}' in ('luck1','luck2','luck3')
                  and coalesce(nullif(gs.save_data #>> '{potions,active,expiresAt}','')::numeric,0) > extract(epoch from clock_timestamp())*1000
            then to_timestamp((gs.save_data #>> '{potions,active,expiresAt}')::numeric/1000) end,
       case when gs.save_data #>> '{potions,activeSpeed,type}' in ('speed1','speed2')
                  and coalesce(nullif(gs.save_data #>> '{potions,activeSpeed,expiresAt}','')::numeric,0) > extract(epoch from clock_timestamp())*1000
            then gs.save_data #>> '{potions,activeSpeed,type}' end,
       case when gs.save_data #>> '{potions,activeSpeed,type}' in ('speed1','speed2')
                  and coalesce(nullif(gs.save_data #>> '{potions,activeSpeed,expiresAt}','')::numeric,0) > extract(epoch from clock_timestamp())*1000
            then to_timestamp((gs.save_data #>> '{potions,activeSpeed,expiresAt}')::numeric/1000) end,
       case when gs.save_data #>> '{potions,activeMoney,type}' in ('money1','money2')
                  and coalesce(nullif(gs.save_data #>> '{potions,activeMoney,expiresAt}','')::numeric,0) > extract(epoch from clock_timestamp())*1000
            then gs.save_data #>> '{potions,activeMoney,type}' end,
       case when gs.save_data #>> '{potions,activeMoney,type}' in ('money1','money2')
                  and coalesce(nullif(gs.save_data #>> '{potions,activeMoney,expiresAt}','')::numeric,0) > extract(epoch from clock_timestamp())*1000
            then to_timestamp((gs.save_data #>> '{potions,activeMoney,expiresAt}')::numeric/1000) end
  from public.game_saves gs
on conflict(user_id) do nothing;

create table if not exists private.player_roll_requests (
  user_id uuid not null references auth.users(id) on delete cascade,
  request_id uuid not null,
  result jsonb not null,
  created_at timestamptz not null default clock_timestamp(),
  primary key(user_id,request_id)
);
alter table private.player_roll_requests enable row level security;
revoke all on table private.player_roll_requests from public,anon,authenticated;

create or replace function private.roll_random_below(p_upper bigint)
returns bigint
language plpgsql
volatile
security definer
set search_path to ''
as $function$
declare
  v_bytes bytea;
  v_value bigint;
  v_limit numeric;
  v_i integer;
begin
  if p_upper is null or p_upper <= 0 then
    raise exception 'invalid_random_range' using errcode='22023';
  end if;
  v_limit := floor(72057594037927936::numeric / p_upper) * p_upper;
  loop
    v_bytes := extensions.gen_random_bytes(7);
    v_value := 0;
    for v_i in 0..6 loop
      v_value := v_value * 256 + get_byte(v_bytes,v_i);
    end loop;
    if v_value::numeric < v_limit then
      return mod(v_value,p_upper);
    end if;
  end loop;
end;
$function$;

create or replace function private.roll_weather_minute(p_minute bigint)
returns numeric
language plpgsql
immutable
set search_path to ''
as $function$
declare
  v_x bigint;
begin
  v_x := mod(p_minute,4294967296)::bigint # 2654435769;
  v_x := mod(((v_x # (v_x >> 16))::numeric * 569420461),4294967296)::bigint;
  v_x := mod(((v_x # (v_x >> 15))::numeric * 1935289751),4294967296)::bigint;
  v_x := (v_x # (v_x >> 15));
  return v_x::numeric / 4294967296::numeric;
end;
$function$;

create or replace function private.pet_weight_skill_multiplier(p_kg numeric)
returns numeric
language sql
immutable
set search_path to ''
as $function$
  select case
    when coalesce(p_kg,1)<100 then 1
    when p_kg<=200 then 1.2
    when p_kg<=500 then 1.5
    when p_kg<=1000 then 1.8
    when p_kg<=2000 then 2
    when p_kg<=5000 then 2.5
    when p_kg<=10000 then 2.8
    when p_kg<=40000 then 3
    when p_kg<=100000 then 3.5
    when p_kg<=500000 then 3.8
    when p_kg<=3000000 then 4
    else 4.5
  end;
$function$;

create or replace function private.refresh_player_potion_save(p_user_id uuid,p_save jsonb)
returns jsonb
language plpgsql
volatile
security definer
set search_path to ''
as $function$
declare
  v_potions jsonb := coalesce(p_save->'potions','{}'::jsonb);
  v_inventory jsonb := '{}'::jsonb;
  v_effect private.player_timed_potion_effects%rowtype;
  v_heaven private.player_heaven_potion_effects%rowtype;
  v_item record;
begin
  for v_item in
    select potion_id,quantity from private.player_potion_inventory where user_id=p_user_id
    union all
    select potion_id,quantity from private.player_heaven_potion_inventory where user_id=p_user_id
  loop
    v_inventory := jsonb_set(v_inventory,array[v_item.potion_id],to_jsonb(v_item.quantity),true);
  end loop;
  select * into v_effect from private.player_timed_potion_effects where user_id=p_user_id;
  select * into v_heaven from private.player_heaven_potion_effects where user_id=p_user_id;

  v_potions := jsonb_set(v_potions,'{inventory}',v_inventory,true);
  v_potions := jsonb_set(v_potions,'{active}',jsonb_build_object(
    'type',case when v_effect.luck_expires_at>clock_timestamp() then v_effect.luck_potion_id else '' end,
    'expiresAt',case when v_effect.luck_expires_at>clock_timestamp() then floor(extract(epoch from v_effect.luck_expires_at)*1000) else 0 end
  ),true);
  v_potions := jsonb_set(v_potions,'{activeSpeed}',jsonb_build_object(
    'type',case when v_effect.speed_expires_at>clock_timestamp() then v_effect.speed_potion_id else '' end,
    'expiresAt',case when v_effect.speed_expires_at>clock_timestamp() then floor(extract(epoch from v_effect.speed_expires_at)*1000) else 0 end
  ),true);
  v_potions := jsonb_set(v_potions,'{activeMoney}',jsonb_build_object(
    'type',case when v_effect.money_expires_at>clock_timestamp() then v_effect.money_potion_id else '' end,
    'expiresAt',case when v_effect.money_expires_at>clock_timestamp() then floor(extract(epoch from v_effect.money_expires_at)*1000) else 0 end
  ),true);
  v_potions := jsonb_set(v_potions,'{angelCharges}',to_jsonb(coalesce(v_heaven.remaining_rolls,0)),true);
  v_potions := jsonb_set(v_potions,'{angelMode}',to_jsonb(coalesce(v_heaven.potion_id,'')),true);
  return jsonb_set(coalesce(p_save,'{}'::jsonb),'{potions}',v_potions,true);
end;
$function$;

create or replace function public.get_player_potion_state()
returns jsonb
language plpgsql
stable
security definer
set search_path to ''
as $function$
declare v_uid uuid := auth.uid(); v_save jsonb; v_state jsonb; v_updated timestamptz;
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  select save_data,updated_at into v_save,v_updated from public.game_saves where user_id=v_uid;
  v_state := private.refresh_player_potion_save(v_uid,coalesce(v_save,'{}'::jsonb));
  return jsonb_build_object('potions',v_state->'potions','save_data',v_state,'updated_at',v_updated);
end;
$function$;

create or replace function public.craft_player_potion(p_potion_id text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_save jsonb;
  v_bag jsonb;
  v_potions jsonb;
  v_materials jsonb;
  v_recipe jsonb;
  v_item record;
  v_have integer;
  v_stash integer;
  v_need integer;
  v_take integer;
  v_updated timestamptz := clock_timestamp();
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  v_recipe := case p_potion_id
    when 'luck1' then '[{"id":"d5","qty":2}]'::jsonb
    when 'luck2' then '[{"id":"d7","qty":2},{"id":"d9","qty":1}]'::jsonb
    when 'luck3' then '[{"id":"d11","qty":2},{"id":"d14","qty":1}]'::jsonb
    when 'speed1' then '[{"id":"d7","qty":2}]'::jsonb
    when 'speed2' then '[{"id":"d9","qty":2},{"id":"d8","qty":1}]'::jsonb
    when 'money1' then '[{"id":"d8","qty":2},{"id":"d10","qty":1}]'::jsonb
    when 'money2' then '[{"id":"d11","qty":2},{"id":"d14","qty":1},{"id":"potion:money1","qty":1}]'::jsonb
    when 'angel1' then '[{"id":"d16","qty":2},{"id":"d17","qty":1}]'::jsonb
    when 'angel2' then '[{"id":"potion:angel1","qty":1},{"id":"potion:luck2","qty":10},{"id":"d18","qty":1}]'::jsonb
    when 'angel3' then '[{"id":"potion:angel2","qty":1},{"id":"d29","qty":1},{"id":"d19","qty":1}]'::jsonb
    else null
  end;
  if v_recipe is null then raise exception 'invalid_potion_recipe' using errcode='22023'; end if;

  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;
  if v_heaven_mode is not null then
    if v_charge<=1 then
      delete from private.player_heaven_potion_effects where user_id=v_uid;
    else
      update private.player_heaven_potion_effects set remaining_rolls=v_charge-1,updated_at=v_now where user_id=v_uid;
    end if;
  end if;

  v_bag := coalesce(v_save->'bag','{}'::jsonb);
  v_potions := coalesce(v_save->'potions','{}'::jsonb);
  v_materials := case when jsonb_typeof(v_potions->'materials')='object' then v_potions->'materials' else '{}'::jsonb end;

  for v_item in select * from jsonb_to_recordset(v_recipe) as x(id text,qty integer) loop
    if left(v_item.id,7)='potion:' then
      if right(v_item.id,length(v_item.id)-7) in ('angel1','angel2','angel3') then
        select quantity into v_have from private.player_heaven_potion_inventory
         where user_id=v_uid and potion_id=right(v_item.id,length(v_item.id)-7) for update;
      else
        select quantity into v_have from private.player_potion_inventory
         where user_id=v_uid and potion_id=right(v_item.id,length(v_item.id)-7) for update;
      end if;
      if coalesce(v_have,0)<v_item.qty then raise exception 'potion_material_insufficient' using errcode='22023'; end if;
    else
      v_have := coalesce(nullif(v_materials->>v_item.id,'')::integer,0)
              + coalesce(nullif(v_bag->>v_item.id,'')::integer,0);
      if v_have<v_item.qty then raise exception 'potion_material_insufficient' using errcode='22023'; end if;
    end if;
  end loop;

  for v_item in select * from jsonb_to_recordset(v_recipe) as x(id text,qty integer) loop
    if left(v_item.id,7)='potion:' then
      if right(v_item.id,length(v_item.id)-7) in ('angel1','angel2','angel3') then
        update private.player_heaven_potion_inventory
           set quantity=quantity-v_item.qty,updated_at=v_updated
         where user_id=v_uid and potion_id=right(v_item.id,length(v_item.id)-7);
      else
        update private.player_potion_inventory
           set quantity=quantity-v_item.qty,updated_at=v_updated
         where user_id=v_uid and potion_id=right(v_item.id,length(v_item.id)-7);
      end if;
    else
      v_stash := coalesce(nullif(v_materials->>v_item.id,'')::integer,0);
      v_take := least(v_stash,v_item.qty);
      v_need := v_item.qty-v_take;
      if v_take>0 then
        v_materials := case when v_stash=v_take then v_materials-v_item.id
          else jsonb_set(v_materials,array[v_item.id],to_jsonb(v_stash-v_take),true) end;
      end if;
      if v_need>0 then
        v_have := coalesce(nullif(v_bag->>v_item.id,'')::integer,0)-v_need;
        v_bag := case when v_have<=0 then v_bag-v_item.id
          else jsonb_set(v_bag,array[v_item.id],to_jsonb(v_have),true) end;
      end if;
    end if;
  end loop;

  if p_potion_id in ('angel1','angel2','angel3') then
    perform private.grant_player_heaven_potions(v_uid,p_potion_id,1);
  else
    insert into private.player_potion_inventory(user_id,potion_id,quantity,updated_at)
    values(v_uid,p_potion_id,1,v_updated)
    on conflict(user_id,potion_id) do update
      set quantity=private.player_potion_inventory.quantity+1,updated_at=excluded.updated_at
      where private.player_potion_inventory.quantity<100000;
    if not found then raise exception 'potion_inventory_limit' using errcode='22003'; end if;
  end if;

  v_save := jsonb_set(v_save,'{bag}',v_bag,true);
  v_potions := jsonb_set(v_potions,'{materials}',v_materials,true);
  v_save := jsonb_set(v_save,'{potions}',v_potions,true);
  v_save := private.refresh_player_potion_save(v_uid,v_save);
  v_save := jsonb_set(v_save,'{quest,craft}',to_jsonb(coalesce(nullif(v_save#>>'{quest,craft}','')::integer,0)+1),true);
  update public.game_saves set save_data=v_save,updated_at=v_updated where user_id=v_uid;
  return jsonb_build_object('ok',true,'save_data',v_save,'updated_at',v_updated);
end;
$function$;

create or replace function public.use_player_potion(p_potion_id text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_category text;
  v_expiry timestamptz;
  v_effect private.player_timed_potion_effects%rowtype;
  v_quantity integer;
  v_save jsonb;
  v_updated timestamptz := clock_timestamp();
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;
  v_category := case when p_potion_id in ('luck1','luck2','luck3') then 'luck'
                     when p_potion_id in ('speed1','speed2') then 'speed'
                     when p_potion_id in ('money1','money2') then 'money' end;
  if v_category is null then raise exception 'invalid_timed_potion' using errcode='22023'; end if;

  select quantity into v_quantity from private.player_potion_inventory
   where user_id=v_uid and potion_id=p_potion_id for update;
  if not found or v_quantity<1 then raise exception 'potion_not_owned' using errcode='22023'; end if;
  select * into v_effect from private.player_timed_potion_effects where user_id=v_uid for update;
  if not found then
    insert into private.player_timed_potion_effects(user_id) values(v_uid)
    on conflict(user_id) do nothing;
    select * into v_effect from private.player_timed_potion_effects where user_id=v_uid for update;
  end if;

  if v_category='luck' then
    v_expiry := case when v_effect.luck_potion_id=p_potion_id and v_effect.luck_expires_at>v_updated
      then v_effect.luck_expires_at else v_updated end + interval '5 minutes';
    update private.player_timed_potion_effects set luck_potion_id=p_potion_id,luck_expires_at=v_expiry,updated_at=v_updated where user_id=v_uid;
  elsif v_category='speed' then
    v_expiry := case when v_effect.speed_potion_id=p_potion_id and v_effect.speed_expires_at>v_updated
      then v_effect.speed_expires_at else v_updated end + interval '5 minutes';
    update private.player_timed_potion_effects set speed_potion_id=p_potion_id,speed_expires_at=v_expiry,updated_at=v_updated where user_id=v_uid;
  else
    v_expiry := case when v_effect.money_potion_id=p_potion_id and v_effect.money_expires_at>v_updated
      then v_effect.money_expires_at else v_updated end + interval '5 minutes';
    update private.player_timed_potion_effects set money_potion_id=p_potion_id,money_expires_at=v_expiry,updated_at=v_updated where user_id=v_uid;
  end if;
  update private.player_potion_inventory set quantity=quantity-1,updated_at=v_updated where user_id=v_uid and potion_id=p_potion_id;

  v_save := private.refresh_player_potion_save(v_uid,v_save);
  update public.game_saves set save_data=v_save,updated_at=v_updated where user_id=v_uid;
  return jsonb_build_object('ok',true,'potion_id',p_potion_id,'category',v_category,
    'expires_at',v_expiry,'save_data',v_save,'updated_at',v_updated);
end;
$function$;

create or replace function public.use_heaven_potion(p_potion_id text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_quantity integer;
  v_active_id text;
  v_activation jsonb;
  v_save jsonb;
  v_updated timestamptz := clock_timestamp();
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  if p_potion_id not in ('angel1','angel2','angel3') then raise exception 'invalid_heaven_potion' using errcode='22023'; end if;
  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;
  select quantity into v_quantity from private.player_heaven_potion_inventory
   where user_id=v_uid and potion_id=p_potion_id for update;
  if not found or v_quantity<1 then raise exception 'heaven_potion_not_owned' using errcode='22023'; end if;
  select potion_id into v_active_id from private.player_heaven_potion_effects where user_id=v_uid for update;
  if found and v_active_id<>p_potion_id then raise exception 'heaven_potion_already_active' using errcode='55000'; end if;
  update private.player_heaven_potion_inventory set quantity=quantity-1,updated_at=v_updated
   where user_id=v_uid and potion_id=p_potion_id;
  v_activation := private.activate_player_heaven_potion_effect(v_uid,p_potion_id,1);
  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;
  v_save := private.refresh_player_potion_save(v_uid,v_save);
  update public.game_saves set save_data=v_save,updated_at=v_updated where user_id=v_uid;
  return jsonb_build_object('ok',true,'potion_id',p_potion_id,
    'inventory_count',v_quantity-1,'remaining_rolls',(v_activation->>'remaining_rolls')::integer,
    'save_data',v_save,'updated_at',v_updated);
end;
$function$;

create or replace function public.roll_dice(p_request_id uuid,p_device_id text)
returns jsonb
language plpgsql
volatile
security definer
set search_path to ''
as $function$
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
  v_weather_bonus numeric;
  v_potion_multiplier numeric;
  v_item record;
  v_profile_name text;
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  if p_request_id is null then raise exception 'roll_request_id_required' using errcode='22023'; end if;
  if p_device_id is null or length(p_device_id)<8 or length(p_device_id)>128 then
    raise exception 'device_lock_required' using errcode='42501';
  end if;
  perform 1 from public.account_device_locks
   where user_id=v_uid and device_id=p_device_id
     and heartbeat_at>v_now-interval '45 seconds'
   for update;
  if not found then raise exception 'device_lock_expired' using errcode='42501'; end if;

  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;

  select result into v_existing from private.player_roll_requests
   where user_id=v_uid and request_id=p_request_id;
  if found then return v_existing || jsonb_build_object('duplicate',true); end if;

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

  select coalesce(max(nullif(a.details->>'multiplier','')::numeric),1)
    into v_coin_boost
    from public.admin_actions a
   where a.action_type='coin_boost'
     and a.created_at>v_now-interval '24 hours'
     and nullif(a.details->>'starts_at','')::timestamptz<=v_now
     and nullif(a.details->>'expires_at','')::timestamptz>v_now
     and (a.details->>'scope'='all'
       or (a.details->>'scope'='single' and a.details->>'target_user_id'=v_uid::text));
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
  v_heaven2 := v_heaven_mode in ('angel2','angel3');
  select greatest(coalesce(nullif(v_save->>'rolls','')::bigint,0),coalesce(total_rolls,0))+1
    into v_rolls from public.player_profiles where user_id=v_uid;
  if v_rolls is null then v_rolls:=greatest(0,coalesce(nullif(v_save->>'rolls','')::bigint,0))+1; end if;
  v_tenth := mod(v_rolls,10)=0;
  v_charge_bonus := case when coalesce(nullif(v_save->>'petSkillLuckCharges','')::integer,0)>0
    then greatest(0,coalesce(nullif(v_save->>'petSkillLuckBonus','')::integer,100)) else 0 end;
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
      ) order by e.ordinality),'[]'::jsonb)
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
      )) *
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

  v_auto_sold := not v_auto_collected
    and not (v_weather_key is not null and coalesce((v_save->>'autoDepositWeatherEnabled')::boolean,false)
      and exists(select 1 from jsonb_array_elements_text(coalesce(v_save->'autoDepositDice','[]'::jsonb)) x(id) where x.id=v_dice_id))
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
  insert into private.player_roll_requests(user_id,request_id,result,created_at)
  values(v_uid,p_request_id,v_result,v_now);
  return v_result;
end;
$function$;

revoke all on function private.roll_random_below(bigint) from public,anon,authenticated;
revoke all on function private.roll_weather_minute(bigint) from public,anon,authenticated;
revoke all on function private.pet_weight_skill_multiplier(numeric) from public,anon,authenticated;
revoke all on function private.refresh_player_potion_save(uuid,jsonb) from public,anon,authenticated;
grant usage on schema private to service_role;
grant execute on function private.roll_random_below(bigint) to service_role;
grant execute on function private.roll_weather_minute(bigint) to service_role;
grant execute on function private.pet_weight_skill_multiplier(numeric) to service_role;
grant execute on function private.refresh_player_potion_save(uuid,jsonb) to service_role;

revoke all on function public.get_player_potion_state() from public,anon,authenticated;
revoke all on function public.craft_player_potion(text) from public,anon,authenticated;
revoke all on function public.use_player_potion(text) from public,anon,authenticated;
revoke all on function public.use_heaven_potion(text) from public,anon,authenticated;
revoke all on function public.roll_dice(uuid,text) from public,anon,authenticated;
grant execute on function public.get_player_potion_state() to authenticated;
grant execute on function public.craft_player_potion(text) to authenticated;
grant execute on function public.use_player_potion(text) to authenticated;
grant execute on function public.use_heaven_potion(text) to authenticated;
grant execute on function public.roll_dice(uuid,text) to authenticated;

-- The full-save legacy RPC is no longer an allowed write path. All cloud clients use delta sync.
revoke all on function public.sync_player_game_save(timestamptz,jsonb,jsonb) from public,anon,authenticated;

-- Rebuild the delta save boundary so only preferences may be client-patched. Roll results,
-- inventory, currency, pet ownership, potion inventory/effects and skill charges are server-owned.
create or replace function public.sync_player_game_save_delta(
  p_expected_updated_at timestamptz,
  p_save_patch jsonb,
  p_profile jsonb
)
returns jsonb
language plpgsql
security definer
set search_path to 'public','pg_temp'
as $function$
declare
  v_user_id uuid := auth.uid();
  v_now timestamptz := clock_timestamp();
  v_current_updated_at timestamptz;
  v_current_save jsonb;
  v_next_save jsonb;
  v_saved_data jsonb;
  v_safe_patch jsonb;
  v_safe_potions jsonb;
  v_effective_rolls bigint;
begin
  if v_user_id is null then raise exception 'Authentication required' using errcode='42501'; end if;
  if jsonb_typeof(p_save_patch) is distinct from 'object'
     or jsonb_typeof(p_profile) is distinct from 'object' then
    raise exception 'Invalid save patch' using errcode='22023';
  end if;
  if exists(select 1 from jsonb_object_keys(p_save_patch) k(key) where key not in (
    'dumplingWeatherRewardClaimed','pets','equippedPetUids','petDiscovered','rollHistory',
    'petSkillLuckCharges','petSkillLuckBonus','petSkillDaily','petSkillLogin','petSkillSpeed',
    'name','joined','rolls','bag','bagCapacity','first','rollCounts','lockedDice','gloves',
    'equipped','items','equippedItem','best','coins','currencyVersion','adminGrantApplied',
    'autoSellThreshold','autoDeleteDice','autoSold','autoDepositWeatherEnabled','autoDepositThreshold',
    'autoDepositDice','questDate','quest','dailyQuestCompletions','weatherConvertAt','achievements',
    'achievementRulesVersion','potions','petAutoSellRarities','halloweenUnlocked','dailyShop',
    'giftCoins','purchasedEventEggs','moneyPotionRemainder','moneyPotionRemainder'
  )) then raise exception 'Save patch contains unsupported fields' using errcode='22023'; end if;
  if exists(select 1 from jsonb_object_keys(p_profile) k(key) where key not in (
    'username','unique_dice','rarest_den','pet_income_per_second','achievement_count','achievement_reached_at'
  )) then raise exception 'Profile patch contains unsupported fields' using errcode='22023'; end if;
  if pg_column_size(p_save_patch)>2097152 then raise exception 'Save patch is too large' using errcode='22023'; end if;

  v_safe_patch:=p_save_patch-array[
    'dumplingWeatherRewardClaimed','pets','petDiscovered','potions','petSkillLuckCharges',
    'petSkillLuckBonus','petSkillDaily','petSkillLogin','petSkillSpeed','rolls','bag','first',
    'rollCounts','gloves','items','equippedItem','best','coins','currencyVersion','adminGrantApplied',
    'autoSold','giftCoins','purchasedEventEggs','halloweenUnlocked','moneyPotionRemainder'
  ]::text[];
  if p_save_patch ? 'potions' then
    v_safe_potions:=coalesce(p_save_patch->'potions','{}'::jsonb)
      - array['inventory','materials','active','activeSpeed','activeMoney','angelCharges','angelMode']::text[];
  else
    v_safe_potions:=null;
  end if;

  select save_data,updated_at into v_current_save,v_current_updated_at
    from public.game_saves where user_id=v_user_id for update;

  if not found then
    if p_expected_updated_at is not null then
      return jsonb_build_object('ok',false,'conflict',true,'updated_at',null);
    end if;
    -- New cloud accounts begin with a clean server-issued baseline. Local snapshots
    -- cannot bootstrap dice, coins, pets, equipment, potion inventory or roll counts.
    v_next_save:=jsonb_build_object(
      'bag','{}'::jsonb,'rolls',0,'coins',0,'first','{}'::jsonb,'rollCounts','{}'::jsonb,
      'best','{}'::jsonb,'gloves',jsonb_build_object('g0',1),'equipped','g0',
      'pets','[]'::jsonb,'equippedPetUids','[]'::jsonb,'petSkillLuckCharges',0,
      'petSkillLuckBonus',0,'petSkillDaily',jsonb_build_object('date',(v_now at time zone 'Asia/Taipei')::date,'s4',0,'s5',0),
      'potions',jsonb_build_object('inventory','{}'::jsonb,'materials','{}'::jsonb,
        'active',jsonb_build_object('type','','expiresAt',0),
        'activeSpeed',jsonb_build_object('type','','expiresAt',0),
        'activeMoney',jsonb_build_object('type','','expiresAt',0),'angelCharges',0,'angelMode',''),
      'bagCapacity',35
    ) || (v_safe_patch-array['equipped','equippedPetUids']::text[]);
    if v_safe_potions is not null then
      v_next_save:=jsonb_set(v_next_save,'{potions}',coalesce(v_next_save->'potions','{}'::jsonb)||v_safe_potions,true);
    end if;
    insert into private.player_roll_authority(user_id,legacy_bootstrap)
    values(v_user_id,true) on conflict(user_id) do nothing;
    insert into public.game_saves(user_id,save_data,updated_at) values(v_user_id,v_next_save,v_now)
    on conflict(user_id) do nothing returning save_data,updated_at into v_saved_data,v_current_updated_at;
    if not found then
      select updated_at into v_current_updated_at from public.game_saves where user_id=v_user_id;
      return jsonb_build_object('ok',false,'conflict',true,'updated_at',v_current_updated_at);
    end if;
  else
    if p_expected_updated_at is null or v_current_updated_at is distinct from p_expected_updated_at then
      return jsonb_build_object('ok',false,'conflict',true,'updated_at',v_current_updated_at);
    end if;
    v_next_save:=coalesce(v_current_save,'{}'::jsonb)||v_safe_patch;
    if v_safe_potions is not null then
      v_next_save:=jsonb_set(v_next_save,'{potions}',
        coalesce(v_current_save->'potions','{}'::jsonb)||v_safe_potions,true);
    end if;
    if v_safe_patch ? 'equipped' and coalesce((v_current_save->'gloves'->>(v_safe_patch->>'equipped'))::integer,0)<=0 then
      v_next_save:=jsonb_set(v_next_save,'{equipped}',coalesce(v_current_save->'equipped','"g0"'::jsonb),true);
    end if;
    if v_safe_patch ? 'equippedPetUids' and (
      jsonb_typeof(v_safe_patch->'equippedPetUids') is distinct from 'array'
      or jsonb_array_length(v_safe_patch->'equippedPetUids')>3
      or exists(
        select 1 from jsonb_array_elements_text(v_safe_patch->'equippedPetUids') requested(uid)
        where not exists(select 1 from jsonb_array_elements(coalesce(v_current_save->'pets','[]'::jsonb)) owned(pet)
          where pet->>'uid'=requested.uid)
      )
    ) then
      v_next_save:=jsonb_set(v_next_save,'{equippedPetUids}',coalesce(v_current_save->'equippedPetUids','[]'::jsonb),true);
    end if;
  end if;

  v_effective_rolls:=greatest(
    coalesce(nullif(v_next_save->>'rolls','')::bigint,0),
    coalesce((select total_rolls from public.player_profiles where user_id=v_user_id),0)
  );
  v_next_save:=jsonb_set(v_next_save,'{rolls}',to_jsonb(v_effective_rolls),true);
  update public.game_saves set save_data=v_next_save,updated_at=v_now
   where user_id=v_user_id and (v_current_updated_at is null or updated_at=v_current_updated_at)
  returning save_data,updated_at into v_saved_data,v_current_updated_at;
  if not found then return jsonb_build_object('ok',false,'conflict',true,'updated_at',null); end if;

  insert into public.player_profiles(user_id,username,total_rolls,unique_dice,rarest_den,coins,
    pet_income_per_second,achievement_count,achievement_reached_at,last_seen,updated_at)
  values(v_user_id,coalesce(nullif(v_saved_data->>'name',''),'旅人'),v_effective_rolls,
    (select count(*)::integer from jsonb_object_keys(coalesce(v_saved_data->'first','{}'::jsonb))),
    coalesce(nullif(v_saved_data->'best'->>'den','')::bigint,0),
    greatest(0,coalesce(nullif(v_saved_data->>'coins','')::bigint,0)),
    greatest(0,coalesce(nullif(p_profile->>'pet_income_per_second','')::bigint,0)),
    greatest(0,coalesce(nullif(p_profile->>'achievement_count','')::integer,0)),
    nullif(p_profile->>'achievement_reached_at','')::timestamptz,v_now,v_now)
  on conflict(user_id) do update set
    username=excluded.username,total_rolls=greatest(public.player_profiles.total_rolls,excluded.total_rolls),
    unique_dice=excluded.unique_dice,rarest_den=greatest(public.player_profiles.rarest_den,excluded.rarest_den),
    coins=excluded.coins,pet_income_per_second=excluded.pet_income_per_second,
    achievement_count=excluded.achievement_count,achievement_reached_at=excluded.achievement_reached_at,
    last_seen=excluded.last_seen,updated_at=excluded.updated_at;

  return jsonb_build_object('ok',true,'conflict',false,'updated_at',v_current_updated_at,'total_rolls',v_effective_rolls);
end;
$function$;

revoke all on function public.sync_player_game_save_delta(timestamptz,jsonb,jsonb) from public,anon;
grant execute on function public.sync_player_game_save_delta(timestamptz,jsonb,jsonb) to authenticated;

comment on function public.roll_dice(uuid,text) is
  'T-0006 atomic server-authoritative CSPRNG roll. Result, inventory, counters, potion/skill consumption and rarest guild scoring commit together.';
comment on table private.player_roll_requests is
  'T-0006 idempotency ledger: one authoritative result per user/request UUID.';

   and (gs.save_data #>> '{potions,angelCharges}')::integer between 1 and 10000
on conflict(user_id) do nothing;

create table if not exists private.player_roll_requests (
  user_id uuid not null references auth.users(id) on delete cascade,
  request_id uuid not null,
  result jsonb not null,
  created_at timestamptz not null default clock_timestamp(),
  primary key(user_id,request_id)
);
alter table private.player_roll_requests enable row level security;
revoke all on table private.player_roll_requests from public,anon,authenticated;

create or replace function private.roll_random_below(p_upper bigint)
returns bigint
language plpgsql
volatile
security definer
set search_path to ''
as $function$
declare
  v_bytes bytea;
  v_value bigint;
  v_limit numeric;
  v_i integer;
begin
  if p_upper is null or p_upper <= 0 then
    raise exception 'invalid_random_range' using errcode='22023';
  end if;
  v_limit := floor(72057594037927936::numeric / p_upper) * p_upper;
  loop
    v_bytes := extensions.gen_random_bytes(7);
    v_value := 0;
    for v_i in 0..6 loop
      v_value := v_value * 256 + get_byte(v_bytes,v_i);
    end loop;
    if v_value::numeric < v_limit then
      return mod(v_value,p_upper);
    end if;
  end loop;
end;
$function$;

create or replace function private.roll_weather_minute(p_minute bigint)
returns numeric
language plpgsql
immutable
set search_path to ''
as $function$
declare
  v_x bigint;
begin
  v_x := mod(p_minute,4294967296)::bigint # 2654435769;
  v_x := mod(((v_x # (v_x >> 16))::numeric * 569420461),4294967296)::bigint;
  v_x := mod(((v_x # (v_x >> 15))::numeric * 1935289751),4294967296)::bigint;
  v_x := (v_x # (v_x >> 15));
  return v_x::numeric / 4294967296::numeric;
end;
$function$;

create or replace function private.pet_weight_skill_multiplier(p_kg numeric)
returns numeric
language sql
immutable
set search_path to ''
as $function$
  select case
    when coalesce(p_kg,1)<100 then 1
    when p_kg<=200 then 1.2
    when p_kg<=500 then 1.5
    when p_kg<=1000 then 1.8
    when p_kg<=2000 then 2
    when p_kg<=5000 then 2.5
    when p_kg<=10000 then 2.8
    when p_kg<=40000 then 3
    when p_kg<=100000 then 3.5
    when p_kg<=500000 then 3.8
    when p_kg<=3000000 then 4
    else 4.5
  end;
$function$;

create or replace function private.refresh_player_potion_save(p_user_id uuid,p_save jsonb)
returns jsonb
language plpgsql
volatile
security definer
set search_path to ''
as $function$
declare
  v_potions jsonb := coalesce(p_save->'potions','{}'::jsonb);
  v_inventory jsonb := '{}'::jsonb;
  v_effect private.player_timed_potion_effects%rowtype;
  v_heaven private.player_heaven_potion_effects%rowtype;
  v_item record;
begin
  for v_item in
    select potion_id,quantity from private.player_potion_inventory where user_id=p_user_id
    union all
    select potion_id,quantity from private.player_heaven_potion_inventory where user_id=p_user_id
  loop
    v_inventory := jsonb_set(v_inventory,array[v_item.potion_id],to_jsonb(v_item.quantity),true);
  end loop;
  select * into v_effect from private.player_timed_potion_effects where user_id=p_user_id;
  select * into v_heaven from private.player_heaven_potion_effects where user_id=p_user_id;

  v_potions := jsonb_set(v_potions,'{inventory}',v_inventory,true);
  v_potions := jsonb_set(v_potions,'{active}',jsonb_build_object(
    'type',case when v_effect.luck_expires_at>clock_timestamp() then v_effect.luck_potion_id else '' end,
    'expiresAt',case when v_effect.luck_expires_at>clock_timestamp() then floor(extract(epoch from v_effect.luck_expires_at)*1000) else 0 end
  ),true);
  v_potions := jsonb_set(v_potions,'{activeSpeed}',jsonb_build_object(
    'type',case when v_effect.speed_expires_at>clock_timestamp() then v_effect.speed_potion_id else '' end,
    'expiresAt',case when v_effect.speed_expires_at>clock_timestamp() then floor(extract(epoch from v_effect.speed_expires_at)*1000) else 0 end
  ),true);
  v_potions := jsonb_set(v_potions,'{activeMoney}',jsonb_build_object(
    'type',case when v_effect.money_expires_at>clock_timestamp() then v_effect.money_potion_id else '' end,
    'expiresAt',case when v_effect.money_expires_at>clock_timestamp() then floor(extract(epoch from v_effect.money_expires_at)*1000) else 0 end
  ),true);
  v_potions := jsonb_set(v_potions,'{angelCharges}',to_jsonb(coalesce(v_heaven.remaining_rolls,0)),true);
  v_potions := jsonb_set(v_potions,'{angelMode}',to_jsonb(coalesce(v_heaven.potion_id,'')),true);
  return jsonb_set(coalesce(p_save,'{}'::jsonb),'{potions}',v_potions,true);
end;
$function$;

-- Materialize the one-time inventory/effect backfill into the save snapshot so
-- older clients and first render see the same server-owned potion state.
update public.game_saves gs
   set save_data=private.refresh_player_potion_save(gs.user_id,gs.save_data),
       updated_at=clock_timestamp()
 where gs.save_data->'potions' is distinct from
       (private.refresh_player_potion_save(gs.user_id,gs.save_data)->'potions');

create or replace function public.get_player_potion_state()
returns jsonb
language plpgsql
volatile
security definer
set search_path to ''
as $function$
declare v_uid uuid := auth.uid(); v_save jsonb; v_state jsonb; v_updated timestamptz;
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  select save_data,updated_at into v_save,v_updated from public.game_saves where user_id=v_uid;
  v_state := private.refresh_player_potion_save(v_uid,coalesce(v_save,'{}'::jsonb));
  return jsonb_build_object('potions',v_state->'potions','save_data',v_state,'updated_at',v_updated);
end;
$function$;

create or replace function public.craft_player_potion(p_potion_id text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_save jsonb;
  v_bag jsonb;
  v_potions jsonb;
  v_materials jsonb;
  v_recipe jsonb;
  v_item record;
  v_have integer;
  v_stash integer;
  v_need integer;
  v_take integer;
  v_updated timestamptz := clock_timestamp();
  v_cost bigint := 0;
  v_coins bigint := 0;
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  v_recipe := case p_potion_id
    when 'luck1' then '[{"id":"d5","qty":2}]'::jsonb
    when 'luck2' then '[{"id":"d7","qty":2},{"id":"d9","qty":1}]'::jsonb
    when 'luck3' then '[{"id":"d11","qty":2},{"id":"d14","qty":1}]'::jsonb
    when 'speed1' then '[{"id":"d7","qty":2}]'::jsonb
    when 'speed2' then '[{"id":"d9","qty":2},{"id":"d8","qty":1}]'::jsonb
    when 'money1' then '[{"id":"d8","qty":2},{"id":"d10","qty":1}]'::jsonb
    when 'money2' then '[{"id":"d11","qty":2},{"id":"d14","qty":1},{"id":"potion:money1","qty":1}]'::jsonb
    when 'angel1' then '[{"id":"d16","qty":2},{"id":"d17","qty":1}]'::jsonb
    when 'angel2' then '[{"id":"potion:angel1","qty":1},{"id":"potion:luck2","qty":10},{"id":"d18","qty":1}]'::jsonb
    when 'angel3' then '[{"id":"potion:angel2","qty":1},{"id":"d29","qty":1},{"id":"d19","qty":1}]'::jsonb
    else null
  end;
  if v_recipe is null then raise exception 'invalid_potion_recipe' using errcode='22023'; end if;
  v_cost := case p_potion_id when 'luck1' then 300 when 'luck2' then 2500 when 'luck3' then 15000
    when 'speed1' then 350 when 'speed2' then 2000 when 'angel1' then 75000 else 0 end;

  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;
  if v_heaven_mode is not null then
    if v_charge<=1 then
      delete from private.player_heaven_potion_effects where user_id=v_uid;
    else
      update private.player_heaven_potion_effects set remaining_rolls=v_charge-1,updated_at=v_now where user_id=v_uid;
    end if;
  end if;

  v_coins := greatest(0,coalesce(nullif(v_save->>'coins','')::bigint,0));
  if v_coins<v_cost then raise exception 'potion_coins_insufficient' using errcode='22023'; end if;
  v_bag := coalesce(v_save->'bag','{}'::jsonb);
  v_potions := coalesce(v_save->'potions','{}'::jsonb);
  v_materials := case when jsonb_typeof(v_potions->'materials')='object' then v_potions->'materials' else '{}'::jsonb end;

  for v_item in select * from jsonb_to_recordset(v_recipe) as x(id text,qty integer) loop
    if left(v_item.id,7)='potion:' then
      if right(v_item.id,length(v_item.id)-7) in ('angel1','angel2','angel3') then
        select quantity into v_have from private.player_heaven_potion_inventory
         where user_id=v_uid and potion_id=right(v_item.id,length(v_item.id)-7) for update;
      else
        select quantity into v_have from private.player_potion_inventory
         where user_id=v_uid and potion_id=right(v_item.id,length(v_item.id)-7) for update;
      end if;
      if coalesce(v_have,0)<v_item.qty then raise exception 'potion_material_insufficient' using errcode='22023'; end if;
    else
      v_have := coalesce(nullif(v_materials->>v_item.id,'')::integer,0)
              + coalesce(nullif(v_bag->>v_item.id,'')::integer,0);
      if v_have<v_item.qty then raise exception 'potion_material_insufficient' using errcode='22023'; end if;
    end if;
  end loop;

  for v_item in select * from jsonb_to_recordset(v_recipe) as x(id text,qty integer) loop
    if left(v_item.id,7)='potion:' then
      if right(v_item.id,length(v_item.id)-7) in ('angel1','angel2','angel3') then
        update private.player_heaven_potion_inventory
           set quantity=quantity-v_item.qty,updated_at=v_updated
         where user_id=v_uid and potion_id=right(v_item.id,length(v_item.id)-7);
      else
        update private.player_potion_inventory
           set quantity=quantity-v_item.qty,updated_at=v_updated
         where user_id=v_uid and potion_id=right(v_item.id,length(v_item.id)-7);
      end if;
    else
      v_stash := coalesce(nullif(v_materials->>v_item.id,'')::integer,0);
      v_take := least(v_stash,v_item.qty);
      v_need := v_item.qty-v_take;
      if v_take>0 then
        v_materials := case when v_stash=v_take then v_materials-v_item.id
          else jsonb_set(v_materials,array[v_item.id],to_jsonb(v_stash-v_take),true) end;
      end if;
      if v_need>0 then
        v_have := coalesce(nullif(v_bag->>v_item.id,'')::integer,0)-v_need;
        v_bag := case when v_have<=0 then v_bag-v_item.id
          else jsonb_set(v_bag,array[v_item.id],to_jsonb(v_have),true) end;
      end if;
    end if;
  end loop;

  if p_potion_id in ('angel1','angel2','angel3') then
    perform private.grant_player_heaven_potions(v_uid,p_potion_id,1);
  else
    insert into private.player_potion_inventory(user_id,potion_id,quantity,updated_at)
    values(v_uid,p_potion_id,1,v_updated)
    on conflict(user_id,potion_id) do update
      set quantity=private.player_potion_inventory.quantity+1,updated_at=excluded.updated_at
      where private.player_potion_inventory.quantity<100000;
    if not found then raise exception 'potion_inventory_limit' using errcode='22003'; end if;
  end if;

  v_save := jsonb_set(v_save,'{bag}',v_bag,true);
  v_save := jsonb_set(v_save,'{coins}',to_jsonb(v_coins-v_cost),true);
  v_potions := jsonb_set(v_potions,'{materials}',v_materials,true);
  v_save := jsonb_set(v_save,'{potions}',v_potions,true);
  v_save := private.refresh_player_potion_save(v_uid,v_save);
  v_save := jsonb_set(v_save,'{quest,craft}',to_jsonb(coalesce(nullif(v_save#>>'{quest,craft}','')::integer,0)+1),true);
  update public.game_saves set save_data=v_save,updated_at=v_updated where user_id=v_uid;
  update public.player_profiles set coins=v_coins-v_cost,updated_at=v_updated where user_id=v_uid;
  return jsonb_build_object('ok',true,'cost',v_cost,'save_data',v_save,'updated_at',v_updated);
end;
$function$;

create or replace function public.use_player_potion(p_potion_id text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_category text;
  v_expiry timestamptz;
  v_effect private.player_timed_potion_effects%rowtype;
  v_quantity integer;
  v_save jsonb;
  v_updated timestamptz := clock_timestamp();
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;
  v_category := case when p_potion_id in ('luck1','luck2','luck3') then 'luck'
                     when p_potion_id in ('speed1','speed2') then 'speed'
                     when p_potion_id in ('money1','money2') then 'money' end;
  if v_category is null then raise exception 'invalid_timed_potion' using errcode='22023'; end if;

  select quantity into v_quantity from private.player_potion_inventory
   where user_id=v_uid and potion_id=p_potion_id for update;
  if not found or v_quantity<1 then raise exception 'potion_not_owned' using errcode='22023'; end if;
  select * into v_effect from private.player_timed_potion_effects where user_id=v_uid for update;
  if not found then
    insert into private.player_timed_potion_effects(user_id) values(v_uid)
    on conflict(user_id) do nothing;
    select * into v_effect from private.player_timed_potion_effects where user_id=v_uid for update;
  end if;

  if v_category='luck' then
    v_expiry := case when v_effect.luck_potion_id=p_potion_id and v_effect.luck_expires_at>v_updated
      then v_effect.luck_expires_at else v_updated end + interval '5 minutes';
    update private.player_timed_potion_effects set luck_potion_id=p_potion_id,luck_expires_at=v_expiry,updated_at=v_updated where user_id=v_uid;
  elsif v_category='speed' then
    v_expiry := case when v_effect.speed_potion_id=p_potion_id and v_effect.speed_expires_at>v_updated
      then v_effect.speed_expires_at else v_updated end + interval '5 minutes';
    update private.player_timed_potion_effects set speed_potion_id=p_potion_id,speed_expires_at=v_expiry,updated_at=v_updated where user_id=v_uid;
  else
    v_expiry := case when v_effect.money_potion_id=p_potion_id and v_effect.money_expires_at>v_updated
      then v_effect.money_expires_at else v_updated end + interval '5 minutes';
    update private.player_timed_potion_effects set money_potion_id=p_potion_id,money_expires_at=v_expiry,updated_at=v_updated where user_id=v_uid;
  end if;
  update private.player_potion_inventory set quantity=quantity-1,updated_at=v_updated where user_id=v_uid and potion_id=p_potion_id;

  v_save := private.refresh_player_potion_save(v_uid,v_save);
  update public.game_saves set save_data=v_save,updated_at=v_updated where user_id=v_uid;
  return jsonb_build_object('ok',true,'potion_id',p_potion_id,'category',v_category,
    'expires_at',v_expiry,'save_data',v_save,'updated_at',v_updated);
end;
$function$;

create or replace function public.use_heaven_potion(p_potion_id text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_quantity integer;
  v_active_id text;
  v_activation jsonb;
  v_save jsonb;
  v_updated timestamptz := clock_timestamp();
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  if p_potion_id not in ('angel1','angel2','angel3') then raise exception 'invalid_heaven_potion' using errcode='22023'; end if;
  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;
  select quantity into v_quantity from private.player_heaven_potion_inventory
   where user_id=v_uid and potion_id=p_potion_id for update;
  if not found or v_quantity<1 then raise exception 'heaven_potion_not_owned' using errcode='22023'; end if;
  select potion_id into v_active_id from private.player_heaven_potion_effects where user_id=v_uid for update;
  if found and v_active_id<>p_potion_id then raise exception 'heaven_potion_already_active' using errcode='55000'; end if;
  update private.player_heaven_potion_inventory set quantity=quantity-1,updated_at=v_updated
   where user_id=v_uid and potion_id=p_potion_id;
  v_activation := private.activate_player_heaven_potion_effect(v_uid,p_potion_id,1);
  v_save := private.refresh_player_potion_save(v_uid,v_save);
  update public.game_saves set save_data=v_save,updated_at=v_updated where user_id=v_uid;
  return jsonb_build_object('ok',true,'potion_id',p_potion_id,
    'inventory_count',v_quantity-1,'remaining_rolls',(v_activation->>'remaining_rolls')::integer,
    'save_data',v_save,'updated_at',v_updated);
end;
$function$;

create or replace function public.roll_dice(p_request_id uuid,p_device_id text)
returns jsonb
language plpgsql
volatile
security definer
set search_path to ''
as $function$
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
  v_weather_bonus numeric;
  v_potion_multiplier numeric;
  v_item record;
  v_profile_name text;
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  if p_request_id is null then raise exception 'roll_request_id_required' using errcode='22023'; end if;
  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;

  select result into v_existing from private.player_roll_requests
   where user_id=v_uid and request_id=p_request_id;
  if found then return v_existing || jsonb_build_object('duplicate',true); end if;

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
      ) order by e.ordinality),'[]'::jsonb)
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
      )) *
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

  v_auto_sold := not v_auto_collected
    and not (v_weather_key is not null and coalesce((v_save->>'autoDepositWeatherEnabled')::boolean,false)
      and exists(select 1 from jsonb_array_elements_text(coalesce(v_save->'autoDepositDice','[]'::jsonb)) x(id) where x.id=v_dice_id))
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
  insert into private.player_roll_requests(user_id,request_id,result,created_at)
  values(v_uid,p_request_id,v_result,v_now);
  return v_result;
end;
$function$;

revoke all on function private.roll_random_below(bigint) from public,anon,authenticated;
revoke all on function private.roll_weather_minute(bigint) from public,anon,authenticated;
revoke all on function private.pet_weight_skill_multiplier(numeric) from public,anon,authenticated;
revoke all on function private.refresh_player_potion_save(uuid,jsonb) from public,anon,authenticated;
grant usage on schema private to service_role;
grant execute on function private.roll_random_below(bigint) to service_role;
grant execute on function private.roll_weather_minute(bigint) to service_role;
grant execute on function private.pet_weight_skill_multiplier(numeric) to service_role;
grant execute on function private.refresh_player_potion_save(uuid,jsonb) to service_role;

revoke all on function public.get_player_potion_state() from public,anon,authenticated;
revoke all on function public.craft_player_potion(text) from public,anon,authenticated;
revoke all on function public.use_player_potion(text) from public,anon,authenticated;
revoke all on function public.use_heaven_potion(text) from public,anon,authenticated;
revoke all on function public.roll_dice(uuid,text) from public,anon,authenticated;
grant execute on function public.get_player_potion_state() to authenticated;
grant execute on function public.craft_player_potion(text) to authenticated;
grant execute on function public.use_player_potion(text) to authenticated;
grant execute on function public.use_heaven_potion(text) to authenticated;
grant execute on function public.roll_dice(uuid,text) to authenticated;

-- The full-save legacy RPC is no longer an allowed write path. All cloud clients use delta sync.
revoke all on function public.sync_player_game_save(timestamptz,jsonb,jsonb) from public,anon,authenticated;

-- Rebuild the delta save boundary so only preferences may be client-patched. Roll results,
-- inventory, currency, pet ownership, potion inventory/effects and skill charges are server-owned.
create or replace function public.sync_player_game_save_delta(
  p_expected_updated_at timestamptz,
  p_save_patch jsonb,
  p_profile jsonb
)
returns jsonb
language plpgsql
security definer
set search_path to 'public','pg_temp'
as $function$
declare
  v_user_id uuid := auth.uid();
  v_now timestamptz := clock_timestamp();
  v_current_updated_at timestamptz;
  v_current_save jsonb;
  v_next_save jsonb;
  v_saved_data jsonb;
  v_safe_patch jsonb;
  v_safe_potions jsonb;
  v_effective_rolls bigint;
begin
  if v_user_id is null then raise exception 'Authentication required' using errcode='42501'; end if;
  if jsonb_typeof(p_save_patch) is distinct from 'object'
     or jsonb_typeof(p_profile) is distinct from 'object' then
    raise exception 'Invalid save patch' using errcode='22023';
  end if;
  if exists(select 1 from jsonb_object_keys(p_save_patch) k(key) where key not in (
    'dumplingWeatherRewardClaimed','pets','equippedPetUids','petDiscovered','rollHistory',
    'petSkillLuckCharges','petSkillLuckBonus','petSkillDaily','petSkillLogin','petSkillSpeed',
    'name','joined','rolls','bag','bagCapacity','first','rollCounts','lockedDice','gloves',
    'equipped','items','equippedItem','best','coins','currencyVersion','adminGrantApplied',
    'autoSellThreshold','autoDeleteDice','autoSold','autoDepositWeatherEnabled','autoDepositThreshold',
    'autoDepositDice','questDate','quest','dailyQuestCompletions','weatherConvertAt','achievements',
    'achievementRulesVersion','potions','petAutoSellRarities','halloweenUnlocked','dailyShop',
    'giftCoins','purchasedEventEggs','moneyPotionRemainder','moneyPotionRemainder'
  )) then raise exception 'Save patch contains unsupported fields' using errcode='22023'; end if;
  if exists(select 1 from jsonb_object_keys(p_profile) k(key) where key not in (
    'username','unique_dice','rarest_den','pet_income_per_second','achievement_count','achievement_reached_at'
  )) then raise exception 'Profile patch contains unsupported fields' using errcode='22023'; end if;
  if pg_column_size(p_save_patch)>2097152 then raise exception 'Save patch is too large' using errcode='22023'; end if;

  v_safe_patch:=p_save_patch-array[
    'dumplingWeatherRewardClaimed','pets','petDiscovered','potions','petSkillLuckCharges',
    'petSkillLuckBonus','petSkillDaily','petSkillLogin','petSkillSpeed','rolls','bag','first',
    'rollCounts','gloves','items','equippedItem','best','coins','currencyVersion','adminGrantApplied',
    'autoSold','giftCoins','purchasedEventEggs','halloweenUnlocked','moneyPotionRemainder'
  ]::text[];
  if p_save_patch ? 'potions' then
    v_safe_potions:=coalesce(p_save_patch->'potions','{}'::jsonb)
      - array['inventory','materials','active','activeSpeed','activeMoney','angelCharges','angelMode']::text[];
  else
    v_safe_potions:=null;
  end if;

  select save_data,updated_at into v_current_save,v_current_updated_at
    from public.game_saves where user_id=v_user_id for update;

  if not found then
    if p_expected_updated_at is not null then
      return jsonb_build_object('ok',false,'conflict',true,'updated_at',null);
    end if;
    -- New cloud accounts begin with a clean server-issued baseline. Local snapshots
    -- cannot bootstrap dice, coins, pets, equipment, potion inventory or roll counts.
    v_next_save:=jsonb_build_object(
      'bag','{}'::jsonb,'rolls',0,'coins',0,'first','{}'::jsonb,'rollCounts','{}'::jsonb,
      'best','{}'::jsonb,'gloves',jsonb_build_object('g0',1),'equipped','g0',
      'pets','[]'::jsonb,'equippedPetUids','[]'::jsonb,'petSkillLuckCharges',0,
      'petSkillLuckBonus',0,'petSkillDaily',jsonb_build_object('date',(v_now at time zone 'Asia/Taipei')::date,'s4',0,'s5',0),
      'potions',jsonb_build_object('inventory','{}'::jsonb,'materials','{}'::jsonb,
        'active',jsonb_build_object('type','','expiresAt',0),
        'activeSpeed',jsonb_build_object('type','','expiresAt',0),
        'activeMoney',jsonb_build_object('type','','expiresAt',0),'angelCharges',0,'angelMode',''),
      'bagCapacity',35
    ) || (v_safe_patch-array['equipped','equippedPetUids']::text[]);
    if v_safe_potions is not null then
      v_next_save:=jsonb_set(v_next_save,'{potions}',coalesce(v_next_save->'potions','{}'::jsonb)||v_safe_potions,true);
    end if;
    insert into private.player_roll_authority(user_id,legacy_bootstrap)
    values(v_user_id,true) on conflict(user_id) do nothing;
    insert into public.game_saves(user_id,save_data,updated_at) values(v_user_id,v_next_save,v_now)
    on conflict(user_id) do nothing returning save_data,updated_at into v_saved_data,v_current_updated_at;
    if not found then
      select updated_at into v_current_updated_at from public.game_saves where user_id=v_user_id;
      return jsonb_build_object('ok',false,'conflict',true,'updated_at',v_current_updated_at);
    end if;
  else
    if p_expected_updated_at is null or v_current_updated_at is distinct from p_expected_updated_at then
      return jsonb_build_object('ok',false,'conflict',true,'updated_at',v_current_updated_at);
    end if;
    v_next_save:=coalesce(v_current_save,'{}'::jsonb)||v_safe_patch;
    if v_safe_potions is not null then
      v_next_save:=jsonb_set(v_next_save,'{potions}',
        coalesce(v_current_save->'potions','{}'::jsonb)||v_safe_potions,true);
    end if;
    if v_safe_patch ? 'equipped' and coalesce((v_current_save->'gloves'->>(v_safe_patch->>'equipped'))::integer,0)<=0 then
      v_next_save:=jsonb_set(v_next_save,'{equipped}',coalesce(v_current_save->'equipped','"g0"'::jsonb),true);
    end if;
    if v_safe_patch ? 'equippedPetUids' and (
      jsonb_typeof(v_safe_patch->'equippedPetUids') is distinct from 'array'
      or jsonb_array_length(v_safe_patch->'equippedPetUids')>3
      or exists(
        select 1 from jsonb_array_elements_text(v_safe_patch->'equippedPetUids') requested(uid)
        where not exists(select 1 from jsonb_array_elements(coalesce(v_current_save->'pets','[]'::jsonb)) owned(pet)
          where pet->>'uid'=requested.uid)
      )
    ) then
      v_next_save:=jsonb_set(v_next_save,'{equippedPetUids}',coalesce(v_current_save->'equippedPetUids','[]'::jsonb),true);
    end if;
  end if;

  v_effective_rolls:=greatest(
    coalesce(nullif(v_next_save->>'rolls','')::bigint,0),
    coalesce((select total_rolls from public.player_profiles where user_id=v_user_id),0)
  );
  v_next_save:=jsonb_set(v_next_save,'{rolls}',to_jsonb(v_effective_rolls),true);
  update public.game_saves set save_data=v_next_save,updated_at=v_now
   where user_id=v_user_id and (v_current_updated_at is null or updated_at=v_current_updated_at)
  returning save_data,updated_at into v_saved_data,v_current_updated_at;
  if not found then return jsonb_build_object('ok',false,'conflict',true,'updated_at',null); end if;

  insert into public.player_profiles(user_id,username,total_rolls,unique_dice,rarest_den,coins,
    pet_income_per_second,achievement_count,achievement_reached_at,last_seen,updated_at)
  values(v_user_id,coalesce(nullif(v_saved_data->>'name',''),'旅人'),v_effective_rolls,
    (select count(*)::integer from jsonb_object_keys(coalesce(v_saved_data->'first','{}'::jsonb))),
    coalesce(nullif(v_saved_data->'best'->>'den','')::bigint,0),
    greatest(0,coalesce(nullif(v_saved_data->>'coins','')::bigint,0)),
    greatest(0,coalesce(nullif(p_profile->>'pet_income_per_second','')::bigint,0)),
    greatest(0,coalesce(nullif(p_profile->>'achievement_count','')::integer,0)),
    nullif(p_profile->>'achievement_reached_at','')::timestamptz,v_now,v_now)
  on conflict(user_id) do update set
    username=excluded.username,total_rolls=greatest(public.player_profiles.total_rolls,excluded.total_rolls),
    unique_dice=excluded.unique_dice,rarest_den=greatest(public.player_profiles.rarest_den,excluded.rarest_den),
    coins=excluded.coins,pet_income_per_second=excluded.pet_income_per_second,
    achievement_count=excluded.achievement_count,achievement_reached_at=excluded.achievement_reached_at,
    last_seen=excluded.last_seen,updated_at=excluded.updated_at;

  return jsonb_build_object('ok',true,'conflict',false,'updated_at',v_current_updated_at,'total_rolls',v_effective_rolls);
end;
$function$;

revoke all on function public.sync_player_game_save_delta(timestamptz,jsonb,jsonb) from public,anon;
grant execute on function public.sync_player_game_save_delta(timestamptz,jsonb,jsonb) to authenticated;

comment on function public.roll_dice(uuid,text) is
  'T-0006 atomic server-authoritative CSPRNG roll. Result, inventory, counters, potion/skill consumption and rarest guild scoring commit together.';
comment on table private.player_roll_requests is
  'T-0006 idempotency ledger: one authoritative result per user/request UUID.';
 then (gs.save_data #>> '{potions,active,expiresAt}')::numeric else 0 end > extract(epoch from clock_timestamp())*1000
            then gs.save_data #>> '{potions,active,type}' end,
       case when gs.save_data #>> '{potions,active,type}' in ('luck1','luck2','luck3')
                  and coalesce(nullif(gs.save_data #>> '{potions,active,expiresAt}','')::numeric,0) > extract(epoch from clock_timestamp())*1000
            then to_timestamp((gs.save_data #>> '{potions,active,expiresAt}')::numeric/1000) end,
       case when gs.save_data #>> '{potions,activeSpeed,type}' in ('speed1','speed2')
                  and coalesce(nullif(gs.save_data #>> '{potions,activeSpeed,expiresAt}','')::numeric,0) > extract(epoch from clock_timestamp())*1000
            then gs.save_data #>> '{potions,activeSpeed,type}' end,
       case when gs.save_data #>> '{potions,activeSpeed,type}' in ('speed1','speed2')
                  and coalesce(nullif(gs.save_data #>> '{potions,activeSpeed,expiresAt}','')::numeric,0) > extract(epoch from clock_timestamp())*1000
            then to_timestamp((gs.save_data #>> '{potions,activeSpeed,expiresAt}')::numeric/1000) end,
       case when gs.save_data #>> '{potions,activeMoney,type}' in ('money1','money2')
                  and coalesce(nullif(gs.save_data #>> '{potions,activeMoney,expiresAt}','')::numeric,0) > extract(epoch from clock_timestamp())*1000
            then gs.save_data #>> '{potions,activeMoney,type}' end,
       case when gs.save_data #>> '{potions,activeMoney,type}' in ('money1','money2')
                  and coalesce(nullif(gs.save_data #>> '{potions,activeMoney,expiresAt}','')::numeric,0) > extract(epoch from clock_timestamp())*1000
            then to_timestamp((gs.save_data #>> '{potions,activeMoney,expiresAt}')::numeric/1000) end
  from public.game_saves gs
on conflict(user_id) do nothing;

create table if not exists private.player_roll_requests (
  user_id uuid not null references auth.users(id) on delete cascade,
  request_id uuid not null,
  result jsonb not null,
  created_at timestamptz not null default clock_timestamp(),
  primary key(user_id,request_id)
);
alter table private.player_roll_requests enable row level security;
revoke all on table private.player_roll_requests from public,anon,authenticated;

create or replace function private.roll_random_below(p_upper bigint)
returns bigint
language plpgsql
volatile
security definer
set search_path to ''
as $function$
declare
  v_bytes bytea;
  v_value bigint;
  v_limit numeric;
  v_i integer;
begin
  if p_upper is null or p_upper <= 0 then
    raise exception 'invalid_random_range' using errcode='22023';
  end if;
  v_limit := floor(72057594037927936::numeric / p_upper) * p_upper;
  loop
    v_bytes := extensions.gen_random_bytes(7);
    v_value := 0;
    for v_i in 0..6 loop
      v_value := v_value * 256 + get_byte(v_bytes,v_i);
    end loop;
    if v_value::numeric < v_limit then
      return mod(v_value,p_upper);
    end if;
  end loop;
end;
$function$;

create or replace function private.roll_weather_minute(p_minute bigint)
returns numeric
language plpgsql
immutable
set search_path to ''
as $function$
declare
  v_x bigint;
begin
  v_x := mod(p_minute,4294967296)::bigint # 2654435769;
  v_x := mod(((v_x # (v_x >> 16))::numeric * 569420461),4294967296)::bigint;
  v_x := mod(((v_x # (v_x >> 15))::numeric * 1935289751),4294967296)::bigint;
  v_x := (v_x # (v_x >> 15));
  return v_x::numeric / 4294967296::numeric;
end;
$function$;

create or replace function private.pet_weight_skill_multiplier(p_kg numeric)
returns numeric
language sql
immutable
set search_path to ''
as $function$
  select case
    when coalesce(p_kg,1)<100 then 1
    when p_kg<=200 then 1.2
    when p_kg<=500 then 1.5
    when p_kg<=1000 then 1.8
    when p_kg<=2000 then 2
    when p_kg<=5000 then 2.5
    when p_kg<=10000 then 2.8
    when p_kg<=40000 then 3
    when p_kg<=100000 then 3.5
    when p_kg<=500000 then 3.8
    when p_kg<=3000000 then 4
    else 4.5
  end;
$function$;

create or replace function private.refresh_player_potion_save(p_user_id uuid,p_save jsonb)
returns jsonb
language plpgsql
volatile
security definer
set search_path to ''
as $function$
declare
  v_potions jsonb := coalesce(p_save->'potions','{}'::jsonb);
  v_inventory jsonb := '{}'::jsonb;
  v_effect private.player_timed_potion_effects%rowtype;
  v_heaven private.player_heaven_potion_effects%rowtype;
  v_item record;
begin
  for v_item in
    select potion_id,quantity from private.player_potion_inventory where user_id=p_user_id
    union all
    select potion_id,quantity from private.player_heaven_potion_inventory where user_id=p_user_id
  loop
    v_inventory := jsonb_set(v_inventory,array[v_item.potion_id],to_jsonb(v_item.quantity),true);
  end loop;
  select * into v_effect from private.player_timed_potion_effects where user_id=p_user_id;
  select * into v_heaven from private.player_heaven_potion_effects where user_id=p_user_id;

  v_potions := jsonb_set(v_potions,'{inventory}',v_inventory,true);
  v_potions := jsonb_set(v_potions,'{active}',jsonb_build_object(
    'type',case when v_effect.luck_expires_at>clock_timestamp() then v_effect.luck_potion_id else '' end,
    'expiresAt',case when v_effect.luck_expires_at>clock_timestamp() then floor(extract(epoch from v_effect.luck_expires_at)*1000) else 0 end
  ),true);
  v_potions := jsonb_set(v_potions,'{activeSpeed}',jsonb_build_object(
    'type',case when v_effect.speed_expires_at>clock_timestamp() then v_effect.speed_potion_id else '' end,
    'expiresAt',case when v_effect.speed_expires_at>clock_timestamp() then floor(extract(epoch from v_effect.speed_expires_at)*1000) else 0 end
  ),true);
  v_potions := jsonb_set(v_potions,'{activeMoney}',jsonb_build_object(
    'type',case when v_effect.money_expires_at>clock_timestamp() then v_effect.money_potion_id else '' end,
    'expiresAt',case when v_effect.money_expires_at>clock_timestamp() then floor(extract(epoch from v_effect.money_expires_at)*1000) else 0 end
  ),true);
  v_potions := jsonb_set(v_potions,'{angelCharges}',to_jsonb(coalesce(v_heaven.remaining_rolls,0)),true);
  v_potions := jsonb_set(v_potions,'{angelMode}',to_jsonb(coalesce(v_heaven.potion_id,'')),true);
  return jsonb_set(coalesce(p_save,'{}'::jsonb),'{potions}',v_potions,true);
end;
$function$;

create or replace function public.get_player_potion_state()
returns jsonb
language plpgsql
stable
security definer
set search_path to ''
as $function$
declare v_uid uuid := auth.uid(); v_save jsonb; v_state jsonb; v_updated timestamptz;
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  select save_data,updated_at into v_save,v_updated from public.game_saves where user_id=v_uid;
  v_state := private.refresh_player_potion_save(v_uid,coalesce(v_save,'{}'::jsonb));
  return jsonb_build_object('potions',v_state->'potions','save_data',v_state,'updated_at',v_updated);
end;
$function$;

create or replace function public.craft_player_potion(p_potion_id text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_save jsonb;
  v_bag jsonb;
  v_potions jsonb;
  v_materials jsonb;
  v_recipe jsonb;
  v_item record;
  v_have integer;
  v_stash integer;
  v_need integer;
  v_take integer;
  v_updated timestamptz := clock_timestamp();
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  v_recipe := case p_potion_id
    when 'luck1' then '[{"id":"d5","qty":2}]'::jsonb
    when 'luck2' then '[{"id":"d7","qty":2},{"id":"d9","qty":1}]'::jsonb
    when 'luck3' then '[{"id":"d11","qty":2},{"id":"d14","qty":1}]'::jsonb
    when 'speed1' then '[{"id":"d7","qty":2}]'::jsonb
    when 'speed2' then '[{"id":"d9","qty":2},{"id":"d8","qty":1}]'::jsonb
    when 'money1' then '[{"id":"d8","qty":2},{"id":"d10","qty":1}]'::jsonb
    when 'money2' then '[{"id":"d11","qty":2},{"id":"d14","qty":1},{"id":"potion:money1","qty":1}]'::jsonb
    when 'angel1' then '[{"id":"d16","qty":2},{"id":"d17","qty":1}]'::jsonb
    when 'angel2' then '[{"id":"potion:angel1","qty":1},{"id":"potion:luck2","qty":10},{"id":"d18","qty":1}]'::jsonb
    when 'angel3' then '[{"id":"potion:angel2","qty":1},{"id":"d29","qty":1},{"id":"d19","qty":1}]'::jsonb
    else null
  end;
  if v_recipe is null then raise exception 'invalid_potion_recipe' using errcode='22023'; end if;

  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;
  if v_heaven_mode is not null then
    if v_charge<=1 then
      delete from private.player_heaven_potion_effects where user_id=v_uid;
    else
      update private.player_heaven_potion_effects set remaining_rolls=v_charge-1,updated_at=v_now where user_id=v_uid;
    end if;
  end if;

  v_bag := coalesce(v_save->'bag','{}'::jsonb);
  v_potions := coalesce(v_save->'potions','{}'::jsonb);
  v_materials := case when jsonb_typeof(v_potions->'materials')='object' then v_potions->'materials' else '{}'::jsonb end;

  for v_item in select * from jsonb_to_recordset(v_recipe) as x(id text,qty integer) loop
    if left(v_item.id,7)='potion:' then
      if right(v_item.id,length(v_item.id)-7) in ('angel1','angel2','angel3') then
        select quantity into v_have from private.player_heaven_potion_inventory
         where user_id=v_uid and potion_id=right(v_item.id,length(v_item.id)-7) for update;
      else
        select quantity into v_have from private.player_potion_inventory
         where user_id=v_uid and potion_id=right(v_item.id,length(v_item.id)-7) for update;
      end if;
      if coalesce(v_have,0)<v_item.qty then raise exception 'potion_material_insufficient' using errcode='22023'; end if;
    else
      v_have := coalesce(nullif(v_materials->>v_item.id,'')::integer,0)
              + coalesce(nullif(v_bag->>v_item.id,'')::integer,0);
      if v_have<v_item.qty then raise exception 'potion_material_insufficient' using errcode='22023'; end if;
    end if;
  end loop;

  for v_item in select * from jsonb_to_recordset(v_recipe) as x(id text,qty integer) loop
    if left(v_item.id,7)='potion:' then
      if right(v_item.id,length(v_item.id)-7) in ('angel1','angel2','angel3') then
        update private.player_heaven_potion_inventory
           set quantity=quantity-v_item.qty,updated_at=v_updated
         where user_id=v_uid and potion_id=right(v_item.id,length(v_item.id)-7);
      else
        update private.player_potion_inventory
           set quantity=quantity-v_item.qty,updated_at=v_updated
         where user_id=v_uid and potion_id=right(v_item.id,length(v_item.id)-7);
      end if;
    else
      v_stash := coalesce(nullif(v_materials->>v_item.id,'')::integer,0);
      v_take := least(v_stash,v_item.qty);
      v_need := v_item.qty-v_take;
      if v_take>0 then
        v_materials := case when v_stash=v_take then v_materials-v_item.id
          else jsonb_set(v_materials,array[v_item.id],to_jsonb(v_stash-v_take),true) end;
      end if;
      if v_need>0 then
        v_have := coalesce(nullif(v_bag->>v_item.id,'')::integer,0)-v_need;
        v_bag := case when v_have<=0 then v_bag-v_item.id
          else jsonb_set(v_bag,array[v_item.id],to_jsonb(v_have),true) end;
      end if;
    end if;
  end loop;

  if p_potion_id in ('angel1','angel2','angel3') then
    perform private.grant_player_heaven_potions(v_uid,p_potion_id,1);
  else
    insert into private.player_potion_inventory(user_id,potion_id,quantity,updated_at)
    values(v_uid,p_potion_id,1,v_updated)
    on conflict(user_id,potion_id) do update
      set quantity=private.player_potion_inventory.quantity+1,updated_at=excluded.updated_at
      where private.player_potion_inventory.quantity<100000;
    if not found then raise exception 'potion_inventory_limit' using errcode='22003'; end if;
  end if;

  v_save := jsonb_set(v_save,'{bag}',v_bag,true);
  v_potions := jsonb_set(v_potions,'{materials}',v_materials,true);
  v_save := jsonb_set(v_save,'{potions}',v_potions,true);
  v_save := private.refresh_player_potion_save(v_uid,v_save);
  v_save := jsonb_set(v_save,'{quest,craft}',to_jsonb(coalesce(nullif(v_save#>>'{quest,craft}','')::integer,0)+1),true);
  update public.game_saves set save_data=v_save,updated_at=v_updated where user_id=v_uid;
  return jsonb_build_object('ok',true,'save_data',v_save,'updated_at',v_updated);
end;
$function$;

create or replace function public.use_player_potion(p_potion_id text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_category text;
  v_expiry timestamptz;
  v_effect private.player_timed_potion_effects%rowtype;
  v_quantity integer;
  v_save jsonb;
  v_updated timestamptz := clock_timestamp();
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;
  v_category := case when p_potion_id in ('luck1','luck2','luck3') then 'luck'
                     when p_potion_id in ('speed1','speed2') then 'speed'
                     when p_potion_id in ('money1','money2') then 'money' end;
  if v_category is null then raise exception 'invalid_timed_potion' using errcode='22023'; end if;

  select quantity into v_quantity from private.player_potion_inventory
   where user_id=v_uid and potion_id=p_potion_id for update;
  if not found or v_quantity<1 then raise exception 'potion_not_owned' using errcode='22023'; end if;
  select * into v_effect from private.player_timed_potion_effects where user_id=v_uid for update;
  if not found then
    insert into private.player_timed_potion_effects(user_id) values(v_uid)
    on conflict(user_id) do nothing;
    select * into v_effect from private.player_timed_potion_effects where user_id=v_uid for update;
  end if;

  if v_category='luck' then
    v_expiry := case when v_effect.luck_potion_id=p_potion_id and v_effect.luck_expires_at>v_updated
      then v_effect.luck_expires_at else v_updated end + interval '5 minutes';
    update private.player_timed_potion_effects set luck_potion_id=p_potion_id,luck_expires_at=v_expiry,updated_at=v_updated where user_id=v_uid;
  elsif v_category='speed' then
    v_expiry := case when v_effect.speed_potion_id=p_potion_id and v_effect.speed_expires_at>v_updated
      then v_effect.speed_expires_at else v_updated end + interval '5 minutes';
    update private.player_timed_potion_effects set speed_potion_id=p_potion_id,speed_expires_at=v_expiry,updated_at=v_updated where user_id=v_uid;
  else
    v_expiry := case when v_effect.money_potion_id=p_potion_id and v_effect.money_expires_at>v_updated
      then v_effect.money_expires_at else v_updated end + interval '5 minutes';
    update private.player_timed_potion_effects set money_potion_id=p_potion_id,money_expires_at=v_expiry,updated_at=v_updated where user_id=v_uid;
  end if;
  update private.player_potion_inventory set quantity=quantity-1,updated_at=v_updated where user_id=v_uid and potion_id=p_potion_id;

  v_save := private.refresh_player_potion_save(v_uid,v_save);
  update public.game_saves set save_data=v_save,updated_at=v_updated where user_id=v_uid;
  return jsonb_build_object('ok',true,'potion_id',p_potion_id,'category',v_category,
    'expires_at',v_expiry,'save_data',v_save,'updated_at',v_updated);
end;
$function$;

create or replace function public.use_heaven_potion(p_potion_id text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_quantity integer;
  v_active_id text;
  v_activation jsonb;
  v_save jsonb;
  v_updated timestamptz := clock_timestamp();
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  if p_potion_id not in ('angel1','angel2','angel3') then raise exception 'invalid_heaven_potion' using errcode='22023'; end if;
  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;
  select quantity into v_quantity from private.player_heaven_potion_inventory
   where user_id=v_uid and potion_id=p_potion_id for update;
  if not found or v_quantity<1 then raise exception 'heaven_potion_not_owned' using errcode='22023'; end if;
  select potion_id into v_active_id from private.player_heaven_potion_effects where user_id=v_uid for update;
  if found and v_active_id<>p_potion_id then raise exception 'heaven_potion_already_active' using errcode='55000'; end if;
  update private.player_heaven_potion_inventory set quantity=quantity-1,updated_at=v_updated
   where user_id=v_uid and potion_id=p_potion_id;
  v_activation := private.activate_player_heaven_potion_effect(v_uid,p_potion_id,1);
  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;
  v_save := private.refresh_player_potion_save(v_uid,v_save);
  update public.game_saves set save_data=v_save,updated_at=v_updated where user_id=v_uid;
  return jsonb_build_object('ok',true,'potion_id',p_potion_id,
    'inventory_count',v_quantity-1,'remaining_rolls',(v_activation->>'remaining_rolls')::integer,
    'save_data',v_save,'updated_at',v_updated);
end;
$function$;

create or replace function public.roll_dice(p_request_id uuid,p_device_id text)
returns jsonb
language plpgsql
volatile
security definer
set search_path to ''
as $function$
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
  v_weather_bonus numeric;
  v_potion_multiplier numeric;
  v_item record;
  v_profile_name text;
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  if p_request_id is null then raise exception 'roll_request_id_required' using errcode='22023'; end if;
  if p_device_id is null or length(p_device_id)<8 or length(p_device_id)>128 then
    raise exception 'device_lock_required' using errcode='42501';
  end if;
  perform 1 from public.account_device_locks
   where user_id=v_uid and device_id=p_device_id
     and heartbeat_at>v_now-interval '45 seconds'
   for update;
  if not found then raise exception 'device_lock_expired' using errcode='42501'; end if;

  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;

  select result into v_existing from private.player_roll_requests
   where user_id=v_uid and request_id=p_request_id;
  if found then return v_existing || jsonb_build_object('duplicate',true); end if;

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

  select coalesce(max(nullif(a.details->>'multiplier','')::numeric),1)
    into v_coin_boost
    from public.admin_actions a
   where a.action_type='coin_boost'
     and a.created_at>v_now-interval '24 hours'
     and nullif(a.details->>'starts_at','')::timestamptz<=v_now
     and nullif(a.details->>'expires_at','')::timestamptz>v_now
     and (a.details->>'scope'='all'
       or (a.details->>'scope'='single' and a.details->>'target_user_id'=v_uid::text));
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
  v_heaven2 := v_heaven_mode in ('angel2','angel3');
  select greatest(coalesce(nullif(v_save->>'rolls','')::bigint,0),coalesce(total_rolls,0))+1
    into v_rolls from public.player_profiles where user_id=v_uid;
  if v_rolls is null then v_rolls:=greatest(0,coalesce(nullif(v_save->>'rolls','')::bigint,0))+1; end if;
  v_tenth := mod(v_rolls,10)=0;
  v_charge_bonus := case when coalesce(nullif(v_save->>'petSkillLuckCharges','')::integer,0)>0
    then greatest(0,coalesce(nullif(v_save->>'petSkillLuckBonus','')::integer,100)) else 0 end;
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
      ) order by e.ordinality),'[]'::jsonb)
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
      )) *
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

  v_auto_sold := not v_auto_collected
    and not (v_weather_key is not null and coalesce((v_save->>'autoDepositWeatherEnabled')::boolean,false)
      and exists(select 1 from jsonb_array_elements_text(coalesce(v_save->'autoDepositDice','[]'::jsonb)) x(id) where x.id=v_dice_id))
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
  insert into private.player_roll_requests(user_id,request_id,result,created_at)
  values(v_uid,p_request_id,v_result,v_now);
  return v_result;
end;
$function$;

revoke all on function private.roll_random_below(bigint) from public,anon,authenticated;
revoke all on function private.roll_weather_minute(bigint) from public,anon,authenticated;
revoke all on function private.pet_weight_skill_multiplier(numeric) from public,anon,authenticated;
revoke all on function private.refresh_player_potion_save(uuid,jsonb) from public,anon,authenticated;
grant usage on schema private to service_role;
grant execute on function private.roll_random_below(bigint) to service_role;
grant execute on function private.roll_weather_minute(bigint) to service_role;
grant execute on function private.pet_weight_skill_multiplier(numeric) to service_role;
grant execute on function private.refresh_player_potion_save(uuid,jsonb) to service_role;

revoke all on function public.get_player_potion_state() from public,anon,authenticated;
revoke all on function public.craft_player_potion(text) from public,anon,authenticated;
revoke all on function public.use_player_potion(text) from public,anon,authenticated;
revoke all on function public.use_heaven_potion(text) from public,anon,authenticated;
revoke all on function public.roll_dice(uuid,text) from public,anon,authenticated;
grant execute on function public.get_player_potion_state() to authenticated;
grant execute on function public.craft_player_potion(text) to authenticated;
grant execute on function public.use_player_potion(text) to authenticated;
grant execute on function public.use_heaven_potion(text) to authenticated;
grant execute on function public.roll_dice(uuid,text) to authenticated;

-- The full-save legacy RPC is no longer an allowed write path. All cloud clients use delta sync.
revoke all on function public.sync_player_game_save(timestamptz,jsonb,jsonb) from public,anon,authenticated;

-- Rebuild the delta save boundary so only preferences may be client-patched. Roll results,
-- inventory, currency, pet ownership, potion inventory/effects and skill charges are server-owned.
create or replace function public.sync_player_game_save_delta(
  p_expected_updated_at timestamptz,
  p_save_patch jsonb,
  p_profile jsonb
)
returns jsonb
language plpgsql
security definer
set search_path to 'public','pg_temp'
as $function$
declare
  v_user_id uuid := auth.uid();
  v_now timestamptz := clock_timestamp();
  v_current_updated_at timestamptz;
  v_current_save jsonb;
  v_next_save jsonb;
  v_saved_data jsonb;
  v_safe_patch jsonb;
  v_safe_potions jsonb;
  v_effective_rolls bigint;
begin
  if v_user_id is null then raise exception 'Authentication required' using errcode='42501'; end if;
  if jsonb_typeof(p_save_patch) is distinct from 'object'
     or jsonb_typeof(p_profile) is distinct from 'object' then
    raise exception 'Invalid save patch' using errcode='22023';
  end if;
  if exists(select 1 from jsonb_object_keys(p_save_patch) k(key) where key not in (
    'dumplingWeatherRewardClaimed','pets','equippedPetUids','petDiscovered','rollHistory',
    'petSkillLuckCharges','petSkillLuckBonus','petSkillDaily','petSkillLogin','petSkillSpeed',
    'name','joined','rolls','bag','bagCapacity','first','rollCounts','lockedDice','gloves',
    'equipped','items','equippedItem','best','coins','currencyVersion','adminGrantApplied',
    'autoSellThreshold','autoDeleteDice','autoSold','autoDepositWeatherEnabled','autoDepositThreshold',
    'autoDepositDice','questDate','quest','dailyQuestCompletions','weatherConvertAt','achievements',
    'achievementRulesVersion','potions','petAutoSellRarities','halloweenUnlocked','dailyShop',
    'giftCoins','purchasedEventEggs','moneyPotionRemainder','moneyPotionRemainder'
  )) then raise exception 'Save patch contains unsupported fields' using errcode='22023'; end if;
  if exists(select 1 from jsonb_object_keys(p_profile) k(key) where key not in (
    'username','unique_dice','rarest_den','pet_income_per_second','achievement_count','achievement_reached_at'
  )) then raise exception 'Profile patch contains unsupported fields' using errcode='22023'; end if;
  if pg_column_size(p_save_patch)>2097152 then raise exception 'Save patch is too large' using errcode='22023'; end if;

  v_safe_patch:=p_save_patch-array[
    'dumplingWeatherRewardClaimed','pets','petDiscovered','potions','petSkillLuckCharges',
    'petSkillLuckBonus','petSkillDaily','petSkillLogin','petSkillSpeed','rolls','bag','first',
    'rollCounts','gloves','items','equippedItem','best','coins','currencyVersion','adminGrantApplied',
    'autoSold','giftCoins','purchasedEventEggs','halloweenUnlocked','moneyPotionRemainder'
  ]::text[];
  if p_save_patch ? 'potions' then
    v_safe_potions:=coalesce(p_save_patch->'potions','{}'::jsonb)
      - array['inventory','materials','active','activeSpeed','activeMoney','angelCharges','angelMode']::text[];
  else
    v_safe_potions:=null;
  end if;

  select save_data,updated_at into v_current_save,v_current_updated_at
    from public.game_saves where user_id=v_user_id for update;

  if not found then
    if p_expected_updated_at is not null then
      return jsonb_build_object('ok',false,'conflict',true,'updated_at',null);
    end if;
    -- New cloud accounts begin with a clean server-issued baseline. Local snapshots
    -- cannot bootstrap dice, coins, pets, equipment, potion inventory or roll counts.
    v_next_save:=jsonb_build_object(
      'bag','{}'::jsonb,'rolls',0,'coins',0,'first','{}'::jsonb,'rollCounts','{}'::jsonb,
      'best','{}'::jsonb,'gloves',jsonb_build_object('g0',1),'equipped','g0',
      'pets','[]'::jsonb,'equippedPetUids','[]'::jsonb,'petSkillLuckCharges',0,
      'petSkillLuckBonus',0,'petSkillDaily',jsonb_build_object('date',(v_now at time zone 'Asia/Taipei')::date,'s4',0,'s5',0),
      'potions',jsonb_build_object('inventory','{}'::jsonb,'materials','{}'::jsonb,
        'active',jsonb_build_object('type','','expiresAt',0),
        'activeSpeed',jsonb_build_object('type','','expiresAt',0),
        'activeMoney',jsonb_build_object('type','','expiresAt',0),'angelCharges',0,'angelMode',''),
      'bagCapacity',35
    ) || (v_safe_patch-array['equipped','equippedPetUids']::text[]);
    if v_safe_potions is not null then
      v_next_save:=jsonb_set(v_next_save,'{potions}',coalesce(v_next_save->'potions','{}'::jsonb)||v_safe_potions,true);
    end if;
    insert into private.player_roll_authority(user_id,legacy_bootstrap)
    values(v_user_id,true) on conflict(user_id) do nothing;
    insert into public.game_saves(user_id,save_data,updated_at) values(v_user_id,v_next_save,v_now)
    on conflict(user_id) do nothing returning save_data,updated_at into v_saved_data,v_current_updated_at;
    if not found then
      select updated_at into v_current_updated_at from public.game_saves where user_id=v_user_id;
      return jsonb_build_object('ok',false,'conflict',true,'updated_at',v_current_updated_at);
    end if;
  else
    if p_expected_updated_at is null or v_current_updated_at is distinct from p_expected_updated_at then
      return jsonb_build_object('ok',false,'conflict',true,'updated_at',v_current_updated_at);
    end if;
    v_next_save:=coalesce(v_current_save,'{}'::jsonb)||v_safe_patch;
    if v_safe_potions is not null then
      v_next_save:=jsonb_set(v_next_save,'{potions}',
        coalesce(v_current_save->'potions','{}'::jsonb)||v_safe_potions,true);
    end if;
    if v_safe_patch ? 'equipped' and coalesce((v_current_save->'gloves'->>(v_safe_patch->>'equipped'))::integer,0)<=0 then
      v_next_save:=jsonb_set(v_next_save,'{equipped}',coalesce(v_current_save->'equipped','"g0"'::jsonb),true);
    end if;
    if v_safe_patch ? 'equippedPetUids' and (
      jsonb_typeof(v_safe_patch->'equippedPetUids') is distinct from 'array'
      or jsonb_array_length(v_safe_patch->'equippedPetUids')>3
      or exists(
        select 1 from jsonb_array_elements_text(v_safe_patch->'equippedPetUids') requested(uid)
        where not exists(select 1 from jsonb_array_elements(coalesce(v_current_save->'pets','[]'::jsonb)) owned(pet)
          where pet->>'uid'=requested.uid)
      )
    ) then
      v_next_save:=jsonb_set(v_next_save,'{equippedPetUids}',coalesce(v_current_save->'equippedPetUids','[]'::jsonb),true);
    end if;
  end if;

  v_effective_rolls:=greatest(
    coalesce(nullif(v_next_save->>'rolls','')::bigint,0),
    coalesce((select total_rolls from public.player_profiles where user_id=v_user_id),0)
  );
  v_next_save:=jsonb_set(v_next_save,'{rolls}',to_jsonb(v_effective_rolls),true);
  update public.game_saves set save_data=v_next_save,updated_at=v_now
   where user_id=v_user_id and (v_current_updated_at is null or updated_at=v_current_updated_at)
  returning save_data,updated_at into v_saved_data,v_current_updated_at;
  if not found then return jsonb_build_object('ok',false,'conflict',true,'updated_at',null); end if;

  insert into public.player_profiles(user_id,username,total_rolls,unique_dice,rarest_den,coins,
    pet_income_per_second,achievement_count,achievement_reached_at,last_seen,updated_at)
  values(v_user_id,coalesce(nullif(v_saved_data->>'name',''),'旅人'),v_effective_rolls,
    (select count(*)::integer from jsonb_object_keys(coalesce(v_saved_data->'first','{}'::jsonb))),
    coalesce(nullif(v_saved_data->'best'->>'den','')::bigint,0),
    greatest(0,coalesce(nullif(v_saved_data->>'coins','')::bigint,0)),
    greatest(0,coalesce(nullif(p_profile->>'pet_income_per_second','')::bigint,0)),
    greatest(0,coalesce(nullif(p_profile->>'achievement_count','')::integer,0)),
    nullif(p_profile->>'achievement_reached_at','')::timestamptz,v_now,v_now)
  on conflict(user_id) do update set
    username=excluded.username,total_rolls=greatest(public.player_profiles.total_rolls,excluded.total_rolls),
    unique_dice=excluded.unique_dice,rarest_den=greatest(public.player_profiles.rarest_den,excluded.rarest_den),
    coins=excluded.coins,pet_income_per_second=excluded.pet_income_per_second,
    achievement_count=excluded.achievement_count,achievement_reached_at=excluded.achievement_reached_at,
    last_seen=excluded.last_seen,updated_at=excluded.updated_at;

  return jsonb_build_object('ok',true,'conflict',false,'updated_at',v_current_updated_at,'total_rolls',v_effective_rolls);
end;
$function$;

revoke all on function public.sync_player_game_save_delta(timestamptz,jsonb,jsonb) from public,anon;
grant execute on function public.sync_player_game_save_delta(timestamptz,jsonb,jsonb) to authenticated;

comment on function public.roll_dice(uuid,text) is
  'T-0006 atomic server-authoritative CSPRNG roll. Result, inventory, counters, potion/skill consumption and rarest guild scoring commit together.';
comment on table private.player_roll_requests is
  'T-0006 idempotency ledger: one authoritative result per user/request UUID.';
 then (gs.save_data #>> '{potions,activeSpeed,expiresAt}')::numeric else 0 end > extract(epoch from clock_timestamp())*1000
            then gs.save_data #>> '{potions,activeSpeed,type}' end,
       case when gs.save_data #>> '{potions,activeSpeed,type}' in ('speed1','speed2')
                  and coalesce(nullif(gs.save_data #>> '{potions,activeSpeed,expiresAt}','')::numeric,0) > extract(epoch from clock_timestamp())*1000
            then to_timestamp((gs.save_data #>> '{potions,activeSpeed,expiresAt}')::numeric/1000) end,
       case when gs.save_data #>> '{potions,activeMoney,type}' in ('money1','money2')
                  and coalesce(nullif(gs.save_data #>> '{potions,activeMoney,expiresAt}','')::numeric,0) > extract(epoch from clock_timestamp())*1000
            then gs.save_data #>> '{potions,activeMoney,type}' end,
       case when gs.save_data #>> '{potions,activeMoney,type}' in ('money1','money2')
                  and coalesce(nullif(gs.save_data #>> '{potions,activeMoney,expiresAt}','')::numeric,0) > extract(epoch from clock_timestamp())*1000
            then to_timestamp((gs.save_data #>> '{potions,activeMoney,expiresAt}')::numeric/1000) end
  from public.game_saves gs
on conflict(user_id) do nothing;

create table if not exists private.player_roll_requests (
  user_id uuid not null references auth.users(id) on delete cascade,
  request_id uuid not null,
  result jsonb not null,
  created_at timestamptz not null default clock_timestamp(),
  primary key(user_id,request_id)
);
alter table private.player_roll_requests enable row level security;
revoke all on table private.player_roll_requests from public,anon,authenticated;

create or replace function private.roll_random_below(p_upper bigint)
returns bigint
language plpgsql
volatile
security definer
set search_path to ''
as $function$
declare
  v_bytes bytea;
  v_value bigint;
  v_limit numeric;
  v_i integer;
begin
  if p_upper is null or p_upper <= 0 then
    raise exception 'invalid_random_range' using errcode='22023';
  end if;
  v_limit := floor(72057594037927936::numeric / p_upper) * p_upper;
  loop
    v_bytes := extensions.gen_random_bytes(7);
    v_value := 0;
    for v_i in 0..6 loop
      v_value := v_value * 256 + get_byte(v_bytes,v_i);
    end loop;
    if v_value::numeric < v_limit then
      return mod(v_value,p_upper);
    end if;
  end loop;
end;
$function$;

create or replace function private.roll_weather_minute(p_minute bigint)
returns numeric
language plpgsql
immutable
set search_path to ''
as $function$
declare
  v_x bigint;
begin
  v_x := mod(p_minute,4294967296)::bigint # 2654435769;
  v_x := mod(((v_x # (v_x >> 16))::numeric * 569420461),4294967296)::bigint;
  v_x := mod(((v_x # (v_x >> 15))::numeric * 1935289751),4294967296)::bigint;
  v_x := (v_x # (v_x >> 15));
  return v_x::numeric / 4294967296::numeric;
end;
$function$;

create or replace function private.pet_weight_skill_multiplier(p_kg numeric)
returns numeric
language sql
immutable
set search_path to ''
as $function$
  select case
    when coalesce(p_kg,1)<100 then 1
    when p_kg<=200 then 1.2
    when p_kg<=500 then 1.5
    when p_kg<=1000 then 1.8
    when p_kg<=2000 then 2
    when p_kg<=5000 then 2.5
    when p_kg<=10000 then 2.8
    when p_kg<=40000 then 3
    when p_kg<=100000 then 3.5
    when p_kg<=500000 then 3.8
    when p_kg<=3000000 then 4
    else 4.5
  end;
$function$;

create or replace function private.refresh_player_potion_save(p_user_id uuid,p_save jsonb)
returns jsonb
language plpgsql
volatile
security definer
set search_path to ''
as $function$
declare
  v_potions jsonb := coalesce(p_save->'potions','{}'::jsonb);
  v_inventory jsonb := '{}'::jsonb;
  v_effect private.player_timed_potion_effects%rowtype;
  v_heaven private.player_heaven_potion_effects%rowtype;
  v_item record;
begin
  for v_item in
    select potion_id,quantity from private.player_potion_inventory where user_id=p_user_id
    union all
    select potion_id,quantity from private.player_heaven_potion_inventory where user_id=p_user_id
  loop
    v_inventory := jsonb_set(v_inventory,array[v_item.potion_id],to_jsonb(v_item.quantity),true);
  end loop;
  select * into v_effect from private.player_timed_potion_effects where user_id=p_user_id;
  select * into v_heaven from private.player_heaven_potion_effects where user_id=p_user_id;

  v_potions := jsonb_set(v_potions,'{inventory}',v_inventory,true);
  v_potions := jsonb_set(v_potions,'{active}',jsonb_build_object(
    'type',case when v_effect.luck_expires_at>clock_timestamp() then v_effect.luck_potion_id else '' end,
    'expiresAt',case when v_effect.luck_expires_at>clock_timestamp() then floor(extract(epoch from v_effect.luck_expires_at)*1000) else 0 end
  ),true);
  v_potions := jsonb_set(v_potions,'{activeSpeed}',jsonb_build_object(
    'type',case when v_effect.speed_expires_at>clock_timestamp() then v_effect.speed_potion_id else '' end,
    'expiresAt',case when v_effect.speed_expires_at>clock_timestamp() then floor(extract(epoch from v_effect.speed_expires_at)*1000) else 0 end
  ),true);
  v_potions := jsonb_set(v_potions,'{activeMoney}',jsonb_build_object(
    'type',case when v_effect.money_expires_at>clock_timestamp() then v_effect.money_potion_id else '' end,
    'expiresAt',case when v_effect.money_expires_at>clock_timestamp() then floor(extract(epoch from v_effect.money_expires_at)*1000) else 0 end
  ),true);
  v_potions := jsonb_set(v_potions,'{angelCharges}',to_jsonb(coalesce(v_heaven.remaining_rolls,0)),true);
  v_potions := jsonb_set(v_potions,'{angelMode}',to_jsonb(coalesce(v_heaven.potion_id,'')),true);
  return jsonb_set(coalesce(p_save,'{}'::jsonb),'{potions}',v_potions,true);
end;
$function$;

create or replace function public.get_player_potion_state()
returns jsonb
language plpgsql
stable
security definer
set search_path to ''
as $function$
declare v_uid uuid := auth.uid(); v_save jsonb; v_state jsonb; v_updated timestamptz;
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  select save_data,updated_at into v_save,v_updated from public.game_saves where user_id=v_uid;
  v_state := private.refresh_player_potion_save(v_uid,coalesce(v_save,'{}'::jsonb));
  return jsonb_build_object('potions',v_state->'potions','save_data',v_state,'updated_at',v_updated);
end;
$function$;

create or replace function public.craft_player_potion(p_potion_id text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_save jsonb;
  v_bag jsonb;
  v_potions jsonb;
  v_materials jsonb;
  v_recipe jsonb;
  v_item record;
  v_have integer;
  v_stash integer;
  v_need integer;
  v_take integer;
  v_updated timestamptz := clock_timestamp();
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  v_recipe := case p_potion_id
    when 'luck1' then '[{"id":"d5","qty":2}]'::jsonb
    when 'luck2' then '[{"id":"d7","qty":2},{"id":"d9","qty":1}]'::jsonb
    when 'luck3' then '[{"id":"d11","qty":2},{"id":"d14","qty":1}]'::jsonb
    when 'speed1' then '[{"id":"d7","qty":2}]'::jsonb
    when 'speed2' then '[{"id":"d9","qty":2},{"id":"d8","qty":1}]'::jsonb
    when 'money1' then '[{"id":"d8","qty":2},{"id":"d10","qty":1}]'::jsonb
    when 'money2' then '[{"id":"d11","qty":2},{"id":"d14","qty":1},{"id":"potion:money1","qty":1}]'::jsonb
    when 'angel1' then '[{"id":"d16","qty":2},{"id":"d17","qty":1}]'::jsonb
    when 'angel2' then '[{"id":"potion:angel1","qty":1},{"id":"potion:luck2","qty":10},{"id":"d18","qty":1}]'::jsonb
    when 'angel3' then '[{"id":"potion:angel2","qty":1},{"id":"d29","qty":1},{"id":"d19","qty":1}]'::jsonb
    else null
  end;
  if v_recipe is null then raise exception 'invalid_potion_recipe' using errcode='22023'; end if;

  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;
  if v_heaven_mode is not null then
    if v_charge<=1 then
      delete from private.player_heaven_potion_effects where user_id=v_uid;
    else
      update private.player_heaven_potion_effects set remaining_rolls=v_charge-1,updated_at=v_now where user_id=v_uid;
    end if;
  end if;

  v_bag := coalesce(v_save->'bag','{}'::jsonb);
  v_potions := coalesce(v_save->'potions','{}'::jsonb);
  v_materials := case when jsonb_typeof(v_potions->'materials')='object' then v_potions->'materials' else '{}'::jsonb end;

  for v_item in select * from jsonb_to_recordset(v_recipe) as x(id text,qty integer) loop
    if left(v_item.id,7)='potion:' then
      if right(v_item.id,length(v_item.id)-7) in ('angel1','angel2','angel3') then
        select quantity into v_have from private.player_heaven_potion_inventory
         where user_id=v_uid and potion_id=right(v_item.id,length(v_item.id)-7) for update;
      else
        select quantity into v_have from private.player_potion_inventory
         where user_id=v_uid and potion_id=right(v_item.id,length(v_item.id)-7) for update;
      end if;
      if coalesce(v_have,0)<v_item.qty then raise exception 'potion_material_insufficient' using errcode='22023'; end if;
    else
      v_have := coalesce(nullif(v_materials->>v_item.id,'')::integer,0)
              + coalesce(nullif(v_bag->>v_item.id,'')::integer,0);
      if v_have<v_item.qty then raise exception 'potion_material_insufficient' using errcode='22023'; end if;
    end if;
  end loop;

  for v_item in select * from jsonb_to_recordset(v_recipe) as x(id text,qty integer) loop
    if left(v_item.id,7)='potion:' then
      if right(v_item.id,length(v_item.id)-7) in ('angel1','angel2','angel3') then
        update private.player_heaven_potion_inventory
           set quantity=quantity-v_item.qty,updated_at=v_updated
         where user_id=v_uid and potion_id=right(v_item.id,length(v_item.id)-7);
      else
        update private.player_potion_inventory
           set quantity=quantity-v_item.qty,updated_at=v_updated
         where user_id=v_uid and potion_id=right(v_item.id,length(v_item.id)-7);
      end if;
    else
      v_stash := coalesce(nullif(v_materials->>v_item.id,'')::integer,0);
      v_take := least(v_stash,v_item.qty);
      v_need := v_item.qty-v_take;
      if v_take>0 then
        v_materials := case when v_stash=v_take then v_materials-v_item.id
          else jsonb_set(v_materials,array[v_item.id],to_jsonb(v_stash-v_take),true) end;
      end if;
      if v_need>0 then
        v_have := coalesce(nullif(v_bag->>v_item.id,'')::integer,0)-v_need;
        v_bag := case when v_have<=0 then v_bag-v_item.id
          else jsonb_set(v_bag,array[v_item.id],to_jsonb(v_have),true) end;
      end if;
    end if;
  end loop;

  if p_potion_id in ('angel1','angel2','angel3') then
    perform private.grant_player_heaven_potions(v_uid,p_potion_id,1);
  else
    insert into private.player_potion_inventory(user_id,potion_id,quantity,updated_at)
    values(v_uid,p_potion_id,1,v_updated)
    on conflict(user_id,potion_id) do update
      set quantity=private.player_potion_inventory.quantity+1,updated_at=excluded.updated_at
      where private.player_potion_inventory.quantity<100000;
    if not found then raise exception 'potion_inventory_limit' using errcode='22003'; end if;
  end if;

  v_save := jsonb_set(v_save,'{bag}',v_bag,true);
  v_potions := jsonb_set(v_potions,'{materials}',v_materials,true);
  v_save := jsonb_set(v_save,'{potions}',v_potions,true);
  v_save := private.refresh_player_potion_save(v_uid,v_save);
  v_save := jsonb_set(v_save,'{quest,craft}',to_jsonb(coalesce(nullif(v_save#>>'{quest,craft}','')::integer,0)+1),true);
  update public.game_saves set save_data=v_save,updated_at=v_updated where user_id=v_uid;
  return jsonb_build_object('ok',true,'save_data',v_save,'updated_at',v_updated);
end;
$function$;

create or replace function public.use_player_potion(p_potion_id text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_category text;
  v_expiry timestamptz;
  v_effect private.player_timed_potion_effects%rowtype;
  v_quantity integer;
  v_save jsonb;
  v_updated timestamptz := clock_timestamp();
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;
  v_category := case when p_potion_id in ('luck1','luck2','luck3') then 'luck'
                     when p_potion_id in ('speed1','speed2') then 'speed'
                     when p_potion_id in ('money1','money2') then 'money' end;
  if v_category is null then raise exception 'invalid_timed_potion' using errcode='22023'; end if;

  select quantity into v_quantity from private.player_potion_inventory
   where user_id=v_uid and potion_id=p_potion_id for update;
  if not found or v_quantity<1 then raise exception 'potion_not_owned' using errcode='22023'; end if;
  select * into v_effect from private.player_timed_potion_effects where user_id=v_uid for update;
  if not found then
    insert into private.player_timed_potion_effects(user_id) values(v_uid)
    on conflict(user_id) do nothing;
    select * into v_effect from private.player_timed_potion_effects where user_id=v_uid for update;
  end if;

  if v_category='luck' then
    v_expiry := case when v_effect.luck_potion_id=p_potion_id and v_effect.luck_expires_at>v_updated
      then v_effect.luck_expires_at else v_updated end + interval '5 minutes';
    update private.player_timed_potion_effects set luck_potion_id=p_potion_id,luck_expires_at=v_expiry,updated_at=v_updated where user_id=v_uid;
  elsif v_category='speed' then
    v_expiry := case when v_effect.speed_potion_id=p_potion_id and v_effect.speed_expires_at>v_updated
      then v_effect.speed_expires_at else v_updated end + interval '5 minutes';
    update private.player_timed_potion_effects set speed_potion_id=p_potion_id,speed_expires_at=v_expiry,updated_at=v_updated where user_id=v_uid;
  else
    v_expiry := case when v_effect.money_potion_id=p_potion_id and v_effect.money_expires_at>v_updated
      then v_effect.money_expires_at else v_updated end + interval '5 minutes';
    update private.player_timed_potion_effects set money_potion_id=p_potion_id,money_expires_at=v_expiry,updated_at=v_updated where user_id=v_uid;
  end if;
  update private.player_potion_inventory set quantity=quantity-1,updated_at=v_updated where user_id=v_uid and potion_id=p_potion_id;

  v_save := private.refresh_player_potion_save(v_uid,v_save);
  update public.game_saves set save_data=v_save,updated_at=v_updated where user_id=v_uid;
  return jsonb_build_object('ok',true,'potion_id',p_potion_id,'category',v_category,
    'expires_at',v_expiry,'save_data',v_save,'updated_at',v_updated);
end;
$function$;

create or replace function public.use_heaven_potion(p_potion_id text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_quantity integer;
  v_active_id text;
  v_activation jsonb;
  v_save jsonb;
  v_updated timestamptz := clock_timestamp();
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  if p_potion_id not in ('angel1','angel2','angel3') then raise exception 'invalid_heaven_potion' using errcode='22023'; end if;
  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;
  select quantity into v_quantity from private.player_heaven_potion_inventory
   where user_id=v_uid and potion_id=p_potion_id for update;
  if not found or v_quantity<1 then raise exception 'heaven_potion_not_owned' using errcode='22023'; end if;
  select potion_id into v_active_id from private.player_heaven_potion_effects where user_id=v_uid for update;
  if found and v_active_id<>p_potion_id then raise exception 'heaven_potion_already_active' using errcode='55000'; end if;
  update private.player_heaven_potion_inventory set quantity=quantity-1,updated_at=v_updated
   where user_id=v_uid and potion_id=p_potion_id;
  v_activation := private.activate_player_heaven_potion_effect(v_uid,p_potion_id,1);
  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;
  v_save := private.refresh_player_potion_save(v_uid,v_save);
  update public.game_saves set save_data=v_save,updated_at=v_updated where user_id=v_uid;
  return jsonb_build_object('ok',true,'potion_id',p_potion_id,
    'inventory_count',v_quantity-1,'remaining_rolls',(v_activation->>'remaining_rolls')::integer,
    'save_data',v_save,'updated_at',v_updated);
end;
$function$;

create or replace function public.roll_dice(p_request_id uuid,p_device_id text)
returns jsonb
language plpgsql
volatile
security definer
set search_path to ''
as $function$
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
  v_weather_bonus numeric;
  v_potion_multiplier numeric;
  v_item record;
  v_profile_name text;
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  if p_request_id is null then raise exception 'roll_request_id_required' using errcode='22023'; end if;
  if p_device_id is null or length(p_device_id)<8 or length(p_device_id)>128 then
    raise exception 'device_lock_required' using errcode='42501';
  end if;
  perform 1 from public.account_device_locks
   where user_id=v_uid and device_id=p_device_id
     and heartbeat_at>v_now-interval '45 seconds'
   for update;
  if not found then raise exception 'device_lock_expired' using errcode='42501'; end if;

  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;

  select result into v_existing from private.player_roll_requests
   where user_id=v_uid and request_id=p_request_id;
  if found then return v_existing || jsonb_build_object('duplicate',true); end if;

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

  select coalesce(max(nullif(a.details->>'multiplier','')::numeric),1)
    into v_coin_boost
    from public.admin_actions a
   where a.action_type='coin_boost'
     and a.created_at>v_now-interval '24 hours'
     and nullif(a.details->>'starts_at','')::timestamptz<=v_now
     and nullif(a.details->>'expires_at','')::timestamptz>v_now
     and (a.details->>'scope'='all'
       or (a.details->>'scope'='single' and a.details->>'target_user_id'=v_uid::text));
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
  v_heaven2 := v_heaven_mode in ('angel2','angel3');
  select greatest(coalesce(nullif(v_save->>'rolls','')::bigint,0),coalesce(total_rolls,0))+1
    into v_rolls from public.player_profiles where user_id=v_uid;
  if v_rolls is null then v_rolls:=greatest(0,coalesce(nullif(v_save->>'rolls','')::bigint,0))+1; end if;
  v_tenth := mod(v_rolls,10)=0;
  v_charge_bonus := case when coalesce(nullif(v_save->>'petSkillLuckCharges','')::integer,0)>0
    then greatest(0,coalesce(nullif(v_save->>'petSkillLuckBonus','')::integer,100)) else 0 end;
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
      ) order by e.ordinality),'[]'::jsonb)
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
      )) *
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

  v_auto_sold := not v_auto_collected
    and not (v_weather_key is not null and coalesce((v_save->>'autoDepositWeatherEnabled')::boolean,false)
      and exists(select 1 from jsonb_array_elements_text(coalesce(v_save->'autoDepositDice','[]'::jsonb)) x(id) where x.id=v_dice_id))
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
  insert into private.player_roll_requests(user_id,request_id,result,created_at)
  values(v_uid,p_request_id,v_result,v_now);
  return v_result;
end;
$function$;

revoke all on function private.roll_random_below(bigint) from public,anon,authenticated;
revoke all on function private.roll_weather_minute(bigint) from public,anon,authenticated;
revoke all on function private.pet_weight_skill_multiplier(numeric) from public,anon,authenticated;
revoke all on function private.refresh_player_potion_save(uuid,jsonb) from public,anon,authenticated;
grant usage on schema private to service_role;
grant execute on function private.roll_random_below(bigint) to service_role;
grant execute on function private.roll_weather_minute(bigint) to service_role;
grant execute on function private.pet_weight_skill_multiplier(numeric) to service_role;
grant execute on function private.refresh_player_potion_save(uuid,jsonb) to service_role;

revoke all on function public.get_player_potion_state() from public,anon,authenticated;
revoke all on function public.craft_player_potion(text) from public,anon,authenticated;
revoke all on function public.use_player_potion(text) from public,anon,authenticated;
revoke all on function public.use_heaven_potion(text) from public,anon,authenticated;
revoke all on function public.roll_dice(uuid,text) from public,anon,authenticated;
grant execute on function public.get_player_potion_state() to authenticated;
grant execute on function public.craft_player_potion(text) to authenticated;
grant execute on function public.use_player_potion(text) to authenticated;
grant execute on function public.use_heaven_potion(text) to authenticated;
grant execute on function public.roll_dice(uuid,text) to authenticated;

-- The full-save legacy RPC is no longer an allowed write path. All cloud clients use delta sync.
revoke all on function public.sync_player_game_save(timestamptz,jsonb,jsonb) from public,anon,authenticated;

-- Rebuild the delta save boundary so only preferences may be client-patched. Roll results,
-- inventory, currency, pet ownership, potion inventory/effects and skill charges are server-owned.
create or replace function public.sync_player_game_save_delta(
  p_expected_updated_at timestamptz,
  p_save_patch jsonb,
  p_profile jsonb
)
returns jsonb
language plpgsql
security definer
set search_path to 'public','pg_temp'
as $function$
declare
  v_user_id uuid := auth.uid();
  v_now timestamptz := clock_timestamp();
  v_current_updated_at timestamptz;
  v_current_save jsonb;
  v_next_save jsonb;
  v_saved_data jsonb;
  v_safe_patch jsonb;
  v_safe_potions jsonb;
  v_effective_rolls bigint;
begin
  if v_user_id is null then raise exception 'Authentication required' using errcode='42501'; end if;
  if jsonb_typeof(p_save_patch) is distinct from 'object'
     or jsonb_typeof(p_profile) is distinct from 'object' then
    raise exception 'Invalid save patch' using errcode='22023';
  end if;
  if exists(select 1 from jsonb_object_keys(p_save_patch) k(key) where key not in (
    'dumplingWeatherRewardClaimed','pets','equippedPetUids','petDiscovered','rollHistory',
    'petSkillLuckCharges','petSkillLuckBonus','petSkillDaily','petSkillLogin','petSkillSpeed',
    'name','joined','rolls','bag','bagCapacity','first','rollCounts','lockedDice','gloves',
    'equipped','items','equippedItem','best','coins','currencyVersion','adminGrantApplied',
    'autoSellThreshold','autoDeleteDice','autoSold','autoDepositWeatherEnabled','autoDepositThreshold',
    'autoDepositDice','questDate','quest','dailyQuestCompletions','weatherConvertAt','achievements',
    'achievementRulesVersion','potions','petAutoSellRarities','halloweenUnlocked','dailyShop',
    'giftCoins','purchasedEventEggs','moneyPotionRemainder','moneyPotionRemainder'
  )) then raise exception 'Save patch contains unsupported fields' using errcode='22023'; end if;
  if exists(select 1 from jsonb_object_keys(p_profile) k(key) where key not in (
    'username','unique_dice','rarest_den','pet_income_per_second','achievement_count','achievement_reached_at'
  )) then raise exception 'Profile patch contains unsupported fields' using errcode='22023'; end if;
  if pg_column_size(p_save_patch)>2097152 then raise exception 'Save patch is too large' using errcode='22023'; end if;

  v_safe_patch:=p_save_patch-array[
    'dumplingWeatherRewardClaimed','pets','petDiscovered','potions','petSkillLuckCharges',
    'petSkillLuckBonus','petSkillDaily','petSkillLogin','petSkillSpeed','rolls','bag','first',
    'rollCounts','gloves','items','equippedItem','best','coins','currencyVersion','adminGrantApplied',
    'autoSold','giftCoins','purchasedEventEggs','halloweenUnlocked','moneyPotionRemainder'
  ]::text[];
  if p_save_patch ? 'potions' then
    v_safe_potions:=coalesce(p_save_patch->'potions','{}'::jsonb)
      - array['inventory','materials','active','activeSpeed','activeMoney','angelCharges','angelMode']::text[];
  else
    v_safe_potions:=null;
  end if;

  select save_data,updated_at into v_current_save,v_current_updated_at
    from public.game_saves where user_id=v_user_id for update;

  if not found then
    if p_expected_updated_at is not null then
      return jsonb_build_object('ok',false,'conflict',true,'updated_at',null);
    end if;
    -- New cloud accounts begin with a clean server-issued baseline. Local snapshots
    -- cannot bootstrap dice, coins, pets, equipment, potion inventory or roll counts.
    v_next_save:=jsonb_build_object(
      'bag','{}'::jsonb,'rolls',0,'coins',0,'first','{}'::jsonb,'rollCounts','{}'::jsonb,
      'best','{}'::jsonb,'gloves',jsonb_build_object('g0',1),'equipped','g0',
      'pets','[]'::jsonb,'equippedPetUids','[]'::jsonb,'petSkillLuckCharges',0,
      'petSkillLuckBonus',0,'petSkillDaily',jsonb_build_object('date',(v_now at time zone 'Asia/Taipei')::date,'s4',0,'s5',0),
      'potions',jsonb_build_object('inventory','{}'::jsonb,'materials','{}'::jsonb,
        'active',jsonb_build_object('type','','expiresAt',0),
        'activeSpeed',jsonb_build_object('type','','expiresAt',0),
        'activeMoney',jsonb_build_object('type','','expiresAt',0),'angelCharges',0,'angelMode',''),
      'bagCapacity',35
    ) || (v_safe_patch-array['equipped','equippedPetUids']::text[]);
    if v_safe_potions is not null then
      v_next_save:=jsonb_set(v_next_save,'{potions}',coalesce(v_next_save->'potions','{}'::jsonb)||v_safe_potions,true);
    end if;
    insert into private.player_roll_authority(user_id,legacy_bootstrap)
    values(v_user_id,true) on conflict(user_id) do nothing;
    insert into public.game_saves(user_id,save_data,updated_at) values(v_user_id,v_next_save,v_now)
    on conflict(user_id) do nothing returning save_data,updated_at into v_saved_data,v_current_updated_at;
    if not found then
      select updated_at into v_current_updated_at from public.game_saves where user_id=v_user_id;
      return jsonb_build_object('ok',false,'conflict',true,'updated_at',v_current_updated_at);
    end if;
  else
    if p_expected_updated_at is null or v_current_updated_at is distinct from p_expected_updated_at then
      return jsonb_build_object('ok',false,'conflict',true,'updated_at',v_current_updated_at);
    end if;
    v_next_save:=coalesce(v_current_save,'{}'::jsonb)||v_safe_patch;
    if v_safe_potions is not null then
      v_next_save:=jsonb_set(v_next_save,'{potions}',
        coalesce(v_current_save->'potions','{}'::jsonb)||v_safe_potions,true);
    end if;
    if v_safe_patch ? 'equipped' and coalesce((v_current_save->'gloves'->>(v_safe_patch->>'equipped'))::integer,0)<=0 then
      v_next_save:=jsonb_set(v_next_save,'{equipped}',coalesce(v_current_save->'equipped','"g0"'::jsonb),true);
    end if;
    if v_safe_patch ? 'equippedPetUids' and (
      jsonb_typeof(v_safe_patch->'equippedPetUids') is distinct from 'array'
      or jsonb_array_length(v_safe_patch->'equippedPetUids')>3
      or exists(
        select 1 from jsonb_array_elements_text(v_safe_patch->'equippedPetUids') requested(uid)
        where not exists(select 1 from jsonb_array_elements(coalesce(v_current_save->'pets','[]'::jsonb)) owned(pet)
          where pet->>'uid'=requested.uid)
      )
    ) then
      v_next_save:=jsonb_set(v_next_save,'{equippedPetUids}',coalesce(v_current_save->'equippedPetUids','[]'::jsonb),true);
    end if;
  end if;

  v_effective_rolls:=greatest(
    coalesce(nullif(v_next_save->>'rolls','')::bigint,0),
    coalesce((select total_rolls from public.player_profiles where user_id=v_user_id),0)
  );
  v_next_save:=jsonb_set(v_next_save,'{rolls}',to_jsonb(v_effective_rolls),true);
  update public.game_saves set save_data=v_next_save,updated_at=v_now
   where user_id=v_user_id and (v_current_updated_at is null or updated_at=v_current_updated_at)
  returning save_data,updated_at into v_saved_data,v_current_updated_at;
  if not found then return jsonb_build_object('ok',false,'conflict',true,'updated_at',null); end if;

  insert into public.player_profiles(user_id,username,total_rolls,unique_dice,rarest_den,coins,
    pet_income_per_second,achievement_count,achievement_reached_at,last_seen,updated_at)
  values(v_user_id,coalesce(nullif(v_saved_data->>'name',''),'旅人'),v_effective_rolls,
    (select count(*)::integer from jsonb_object_keys(coalesce(v_saved_data->'first','{}'::jsonb))),
    coalesce(nullif(v_saved_data->'best'->>'den','')::bigint,0),
    greatest(0,coalesce(nullif(v_saved_data->>'coins','')::bigint,0)),
    greatest(0,coalesce(nullif(p_profile->>'pet_income_per_second','')::bigint,0)),
    greatest(0,coalesce(nullif(p_profile->>'achievement_count','')::integer,0)),
    nullif(p_profile->>'achievement_reached_at','')::timestamptz,v_now,v_now)
  on conflict(user_id) do update set
    username=excluded.username,total_rolls=greatest(public.player_profiles.total_rolls,excluded.total_rolls),
    unique_dice=excluded.unique_dice,rarest_den=greatest(public.player_profiles.rarest_den,excluded.rarest_den),
    coins=excluded.coins,pet_income_per_second=excluded.pet_income_per_second,
    achievement_count=excluded.achievement_count,achievement_reached_at=excluded.achievement_reached_at,
    last_seen=excluded.last_seen,updated_at=excluded.updated_at;

  return jsonb_build_object('ok',true,'conflict',false,'updated_at',v_current_updated_at,'total_rolls',v_effective_rolls);
end;
$function$;

revoke all on function public.sync_player_game_save_delta(timestamptz,jsonb,jsonb) from public,anon;
grant execute on function public.sync_player_game_save_delta(timestamptz,jsonb,jsonb) to authenticated;

comment on function public.roll_dice(uuid,text) is
  'T-0006 atomic server-authoritative CSPRNG roll. Result, inventory, counters, potion/skill consumption and rarest guild scoring commit together.';
comment on table private.player_roll_requests is
  'T-0006 idempotency ledger: one authoritative result per user/request UUID.';
 then (gs.save_data #>> '{potions,active,expiresAt}')::numeric else 0 end > extract(epoch from clock_timestamp())*1000
            then gs.save_data #>> '{potions,active,type}' end,
       case when gs.save_data #>> '{potions,active,type}' in ('luck1','luck2','luck3')
                  and coalesce(nullif(gs.save_data #>> '{potions,active,expiresAt}','')::numeric,0) > extract(epoch from clock_timestamp())*1000
            then to_timestamp((gs.save_data #>> '{potions,active,expiresAt}')::numeric/1000) end,
       case when gs.save_data #>> '{potions,activeSpeed,type}' in ('speed1','speed2')
                  and coalesce(nullif(gs.save_data #>> '{potions,activeSpeed,expiresAt}','')::numeric,0) > extract(epoch from clock_timestamp())*1000
            then gs.save_data #>> '{potions,activeSpeed,type}' end,
       case when gs.save_data #>> '{potions,activeSpeed,type}' in ('speed1','speed2')
                  and coalesce(nullif(gs.save_data #>> '{potions,activeSpeed,expiresAt}','')::numeric,0) > extract(epoch from clock_timestamp())*1000
            then to_timestamp((gs.save_data #>> '{potions,activeSpeed,expiresAt}')::numeric/1000) end,
       case when gs.save_data #>> '{potions,activeMoney,type}' in ('money1','money2')
                  and coalesce(nullif(gs.save_data #>> '{potions,activeMoney,expiresAt}','')::numeric,0) > extract(epoch from clock_timestamp())*1000
            then gs.save_data #>> '{potions,activeMoney,type}' end,
       case when gs.save_data #>> '{potions,activeMoney,type}' in ('money1','money2')
                  and coalesce(nullif(gs.save_data #>> '{potions,activeMoney,expiresAt}','')::numeric,0) > extract(epoch from clock_timestamp())*1000
            then to_timestamp((gs.save_data #>> '{potions,activeMoney,expiresAt}')::numeric/1000) end
  from public.game_saves gs
on conflict(user_id) do nothing;

create table if not exists private.player_roll_requests (
  user_id uuid not null references auth.users(id) on delete cascade,
  request_id uuid not null,
  result jsonb not null,
  created_at timestamptz not null default clock_timestamp(),
  primary key(user_id,request_id)
);
alter table private.player_roll_requests enable row level security;
revoke all on table private.player_roll_requests from public,anon,authenticated;

create or replace function private.roll_random_below(p_upper bigint)
returns bigint
language plpgsql
volatile
security definer
set search_path to ''
as $function$
declare
  v_bytes bytea;
  v_value bigint;
  v_limit numeric;
  v_i integer;
begin
  if p_upper is null or p_upper <= 0 then
    raise exception 'invalid_random_range' using errcode='22023';
  end if;
  v_limit := floor(72057594037927936::numeric / p_upper) * p_upper;
  loop
    v_bytes := extensions.gen_random_bytes(7);
    v_value := 0;
    for v_i in 0..6 loop
      v_value := v_value * 256 + get_byte(v_bytes,v_i);
    end loop;
    if v_value::numeric < v_limit then
      return mod(v_value,p_upper);
    end if;
  end loop;
end;
$function$;

create or replace function private.roll_weather_minute(p_minute bigint)
returns numeric
language plpgsql
immutable
set search_path to ''
as $function$
declare
  v_x bigint;
begin
  v_x := mod(p_minute,4294967296)::bigint # 2654435769;
  v_x := mod(((v_x # (v_x >> 16))::numeric * 569420461),4294967296)::bigint;
  v_x := mod(((v_x # (v_x >> 15))::numeric * 1935289751),4294967296)::bigint;
  v_x := (v_x # (v_x >> 15));
  return v_x::numeric / 4294967296::numeric;
end;
$function$;

create or replace function private.pet_weight_skill_multiplier(p_kg numeric)
returns numeric
language sql
immutable
set search_path to ''
as $function$
  select case
    when coalesce(p_kg,1)<100 then 1
    when p_kg<=200 then 1.2
    when p_kg<=500 then 1.5
    when p_kg<=1000 then 1.8
    when p_kg<=2000 then 2
    when p_kg<=5000 then 2.5
    when p_kg<=10000 then 2.8
    when p_kg<=40000 then 3
    when p_kg<=100000 then 3.5
    when p_kg<=500000 then 3.8
    when p_kg<=3000000 then 4
    else 4.5
  end;
$function$;

create or replace function private.refresh_player_potion_save(p_user_id uuid,p_save jsonb)
returns jsonb
language plpgsql
volatile
security definer
set search_path to ''
as $function$
declare
  v_potions jsonb := coalesce(p_save->'potions','{}'::jsonb);
  v_inventory jsonb := '{}'::jsonb;
  v_effect private.player_timed_potion_effects%rowtype;
  v_heaven private.player_heaven_potion_effects%rowtype;
  v_item record;
begin
  for v_item in
    select potion_id,quantity from private.player_potion_inventory where user_id=p_user_id
    union all
    select potion_id,quantity from private.player_heaven_potion_inventory where user_id=p_user_id
  loop
    v_inventory := jsonb_set(v_inventory,array[v_item.potion_id],to_jsonb(v_item.quantity),true);
  end loop;
  select * into v_effect from private.player_timed_potion_effects where user_id=p_user_id;
  select * into v_heaven from private.player_heaven_potion_effects where user_id=p_user_id;

  v_potions := jsonb_set(v_potions,'{inventory}',v_inventory,true);
  v_potions := jsonb_set(v_potions,'{active}',jsonb_build_object(
    'type',case when v_effect.luck_expires_at>clock_timestamp() then v_effect.luck_potion_id else '' end,
    'expiresAt',case when v_effect.luck_expires_at>clock_timestamp() then floor(extract(epoch from v_effect.luck_expires_at)*1000) else 0 end
  ),true);
  v_potions := jsonb_set(v_potions,'{activeSpeed}',jsonb_build_object(
    'type',case when v_effect.speed_expires_at>clock_timestamp() then v_effect.speed_potion_id else '' end,
    'expiresAt',case when v_effect.speed_expires_at>clock_timestamp() then floor(extract(epoch from v_effect.speed_expires_at)*1000) else 0 end
  ),true);
  v_potions := jsonb_set(v_potions,'{activeMoney}',jsonb_build_object(
    'type',case when v_effect.money_expires_at>clock_timestamp() then v_effect.money_potion_id else '' end,
    'expiresAt',case when v_effect.money_expires_at>clock_timestamp() then floor(extract(epoch from v_effect.money_expires_at)*1000) else 0 end
  ),true);
  v_potions := jsonb_set(v_potions,'{angelCharges}',to_jsonb(coalesce(v_heaven.remaining_rolls,0)),true);
  v_potions := jsonb_set(v_potions,'{angelMode}',to_jsonb(coalesce(v_heaven.potion_id,'')),true);
  return jsonb_set(coalesce(p_save,'{}'::jsonb),'{potions}',v_potions,true);
end;
$function$;

create or replace function public.get_player_potion_state()
returns jsonb
language plpgsql
stable
security definer
set search_path to ''
as $function$
declare v_uid uuid := auth.uid(); v_save jsonb; v_state jsonb; v_updated timestamptz;
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  select save_data,updated_at into v_save,v_updated from public.game_saves where user_id=v_uid;
  v_state := private.refresh_player_potion_save(v_uid,coalesce(v_save,'{}'::jsonb));
  return jsonb_build_object('potions',v_state->'potions','save_data',v_state,'updated_at',v_updated);
end;
$function$;

create or replace function public.craft_player_potion(p_potion_id text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_save jsonb;
  v_bag jsonb;
  v_potions jsonb;
  v_materials jsonb;
  v_recipe jsonb;
  v_item record;
  v_have integer;
  v_stash integer;
  v_need integer;
  v_take integer;
  v_updated timestamptz := clock_timestamp();
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  v_recipe := case p_potion_id
    when 'luck1' then '[{"id":"d5","qty":2}]'::jsonb
    when 'luck2' then '[{"id":"d7","qty":2},{"id":"d9","qty":1}]'::jsonb
    when 'luck3' then '[{"id":"d11","qty":2},{"id":"d14","qty":1}]'::jsonb
    when 'speed1' then '[{"id":"d7","qty":2}]'::jsonb
    when 'speed2' then '[{"id":"d9","qty":2},{"id":"d8","qty":1}]'::jsonb
    when 'money1' then '[{"id":"d8","qty":2},{"id":"d10","qty":1}]'::jsonb
    when 'money2' then '[{"id":"d11","qty":2},{"id":"d14","qty":1},{"id":"potion:money1","qty":1}]'::jsonb
    when 'angel1' then '[{"id":"d16","qty":2},{"id":"d17","qty":1}]'::jsonb
    when 'angel2' then '[{"id":"potion:angel1","qty":1},{"id":"potion:luck2","qty":10},{"id":"d18","qty":1}]'::jsonb
    when 'angel3' then '[{"id":"potion:angel2","qty":1},{"id":"d29","qty":1},{"id":"d19","qty":1}]'::jsonb
    else null
  end;
  if v_recipe is null then raise exception 'invalid_potion_recipe' using errcode='22023'; end if;

  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;
  if v_heaven_mode is not null then
    if v_charge<=1 then
      delete from private.player_heaven_potion_effects where user_id=v_uid;
    else
      update private.player_heaven_potion_effects set remaining_rolls=v_charge-1,updated_at=v_now where user_id=v_uid;
    end if;
  end if;

  v_bag := coalesce(v_save->'bag','{}'::jsonb);
  v_potions := coalesce(v_save->'potions','{}'::jsonb);
  v_materials := case when jsonb_typeof(v_potions->'materials')='object' then v_potions->'materials' else '{}'::jsonb end;

  for v_item in select * from jsonb_to_recordset(v_recipe) as x(id text,qty integer) loop
    if left(v_item.id,7)='potion:' then
      if right(v_item.id,length(v_item.id)-7) in ('angel1','angel2','angel3') then
        select quantity into v_have from private.player_heaven_potion_inventory
         where user_id=v_uid and potion_id=right(v_item.id,length(v_item.id)-7) for update;
      else
        select quantity into v_have from private.player_potion_inventory
         where user_id=v_uid and potion_id=right(v_item.id,length(v_item.id)-7) for update;
      end if;
      if coalesce(v_have,0)<v_item.qty then raise exception 'potion_material_insufficient' using errcode='22023'; end if;
    else
      v_have := coalesce(nullif(v_materials->>v_item.id,'')::integer,0)
              + coalesce(nullif(v_bag->>v_item.id,'')::integer,0);
      if v_have<v_item.qty then raise exception 'potion_material_insufficient' using errcode='22023'; end if;
    end if;
  end loop;

  for v_item in select * from jsonb_to_recordset(v_recipe) as x(id text,qty integer) loop
    if left(v_item.id,7)='potion:' then
      if right(v_item.id,length(v_item.id)-7) in ('angel1','angel2','angel3') then
        update private.player_heaven_potion_inventory
           set quantity=quantity-v_item.qty,updated_at=v_updated
         where user_id=v_uid and potion_id=right(v_item.id,length(v_item.id)-7);
      else
        update private.player_potion_inventory
           set quantity=quantity-v_item.qty,updated_at=v_updated
         where user_id=v_uid and potion_id=right(v_item.id,length(v_item.id)-7);
      end if;
    else
      v_stash := coalesce(nullif(v_materials->>v_item.id,'')::integer,0);
      v_take := least(v_stash,v_item.qty);
      v_need := v_item.qty-v_take;
      if v_take>0 then
        v_materials := case when v_stash=v_take then v_materials-v_item.id
          else jsonb_set(v_materials,array[v_item.id],to_jsonb(v_stash-v_take),true) end;
      end if;
      if v_need>0 then
        v_have := coalesce(nullif(v_bag->>v_item.id,'')::integer,0)-v_need;
        v_bag := case when v_have<=0 then v_bag-v_item.id
          else jsonb_set(v_bag,array[v_item.id],to_jsonb(v_have),true) end;
      end if;
    end if;
  end loop;

  if p_potion_id in ('angel1','angel2','angel3') then
    perform private.grant_player_heaven_potions(v_uid,p_potion_id,1);
  else
    insert into private.player_potion_inventory(user_id,potion_id,quantity,updated_at)
    values(v_uid,p_potion_id,1,v_updated)
    on conflict(user_id,potion_id) do update
      set quantity=private.player_potion_inventory.quantity+1,updated_at=excluded.updated_at
      where private.player_potion_inventory.quantity<100000;
    if not found then raise exception 'potion_inventory_limit' using errcode='22003'; end if;
  end if;

  v_save := jsonb_set(v_save,'{bag}',v_bag,true);
  v_potions := jsonb_set(v_potions,'{materials}',v_materials,true);
  v_save := jsonb_set(v_save,'{potions}',v_potions,true);
  v_save := private.refresh_player_potion_save(v_uid,v_save);
  v_save := jsonb_set(v_save,'{quest,craft}',to_jsonb(coalesce(nullif(v_save#>>'{quest,craft}','')::integer,0)+1),true);
  update public.game_saves set save_data=v_save,updated_at=v_updated where user_id=v_uid;
  return jsonb_build_object('ok',true,'save_data',v_save,'updated_at',v_updated);
end;
$function$;

create or replace function public.use_player_potion(p_potion_id text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_category text;
  v_expiry timestamptz;
  v_effect private.player_timed_potion_effects%rowtype;
  v_quantity integer;
  v_save jsonb;
  v_updated timestamptz := clock_timestamp();
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;
  v_category := case when p_potion_id in ('luck1','luck2','luck3') then 'luck'
                     when p_potion_id in ('speed1','speed2') then 'speed'
                     when p_potion_id in ('money1','money2') then 'money' end;
  if v_category is null then raise exception 'invalid_timed_potion' using errcode='22023'; end if;

  select quantity into v_quantity from private.player_potion_inventory
   where user_id=v_uid and potion_id=p_potion_id for update;
  if not found or v_quantity<1 then raise exception 'potion_not_owned' using errcode='22023'; end if;
  select * into v_effect from private.player_timed_potion_effects where user_id=v_uid for update;
  if not found then
    insert into private.player_timed_potion_effects(user_id) values(v_uid)
    on conflict(user_id) do nothing;
    select * into v_effect from private.player_timed_potion_effects where user_id=v_uid for update;
  end if;

  if v_category='luck' then
    v_expiry := case when v_effect.luck_potion_id=p_potion_id and v_effect.luck_expires_at>v_updated
      then v_effect.luck_expires_at else v_updated end + interval '5 minutes';
    update private.player_timed_potion_effects set luck_potion_id=p_potion_id,luck_expires_at=v_expiry,updated_at=v_updated where user_id=v_uid;
  elsif v_category='speed' then
    v_expiry := case when v_effect.speed_potion_id=p_potion_id and v_effect.speed_expires_at>v_updated
      then v_effect.speed_expires_at else v_updated end + interval '5 minutes';
    update private.player_timed_potion_effects set speed_potion_id=p_potion_id,speed_expires_at=v_expiry,updated_at=v_updated where user_id=v_uid;
  else
    v_expiry := case when v_effect.money_potion_id=p_potion_id and v_effect.money_expires_at>v_updated
      then v_effect.money_expires_at else v_updated end + interval '5 minutes';
    update private.player_timed_potion_effects set money_potion_id=p_potion_id,money_expires_at=v_expiry,updated_at=v_updated where user_id=v_uid;
  end if;
  update private.player_potion_inventory set quantity=quantity-1,updated_at=v_updated where user_id=v_uid and potion_id=p_potion_id;

  v_save := private.refresh_player_potion_save(v_uid,v_save);
  update public.game_saves set save_data=v_save,updated_at=v_updated where user_id=v_uid;
  return jsonb_build_object('ok',true,'potion_id',p_potion_id,'category',v_category,
    'expires_at',v_expiry,'save_data',v_save,'updated_at',v_updated);
end;
$function$;

create or replace function public.use_heaven_potion(p_potion_id text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_quantity integer;
  v_active_id text;
  v_activation jsonb;
  v_save jsonb;
  v_updated timestamptz := clock_timestamp();
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  if p_potion_id not in ('angel1','angel2','angel3') then raise exception 'invalid_heaven_potion' using errcode='22023'; end if;
  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;
  select quantity into v_quantity from private.player_heaven_potion_inventory
   where user_id=v_uid and potion_id=p_potion_id for update;
  if not found or v_quantity<1 then raise exception 'heaven_potion_not_owned' using errcode='22023'; end if;
  select potion_id into v_active_id from private.player_heaven_potion_effects where user_id=v_uid for update;
  if found and v_active_id<>p_potion_id then raise exception 'heaven_potion_already_active' using errcode='55000'; end if;
  update private.player_heaven_potion_inventory set quantity=quantity-1,updated_at=v_updated
   where user_id=v_uid and potion_id=p_potion_id;
  v_activation := private.activate_player_heaven_potion_effect(v_uid,p_potion_id,1);
  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;
  v_save := private.refresh_player_potion_save(v_uid,v_save);
  update public.game_saves set save_data=v_save,updated_at=v_updated where user_id=v_uid;
  return jsonb_build_object('ok',true,'potion_id',p_potion_id,
    'inventory_count',v_quantity-1,'remaining_rolls',(v_activation->>'remaining_rolls')::integer,
    'save_data',v_save,'updated_at',v_updated);
end;
$function$;

create or replace function public.roll_dice(p_request_id uuid,p_device_id text)
returns jsonb
language plpgsql
volatile
security definer
set search_path to ''
as $function$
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
  v_weather_bonus numeric;
  v_potion_multiplier numeric;
  v_item record;
  v_profile_name text;
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  if p_request_id is null then raise exception 'roll_request_id_required' using errcode='22023'; end if;
  if p_device_id is null or length(p_device_id)<8 or length(p_device_id)>128 then
    raise exception 'device_lock_required' using errcode='42501';
  end if;
  perform 1 from public.account_device_locks
   where user_id=v_uid and device_id=p_device_id
     and heartbeat_at>v_now-interval '45 seconds'
   for update;
  if not found then raise exception 'device_lock_expired' using errcode='42501'; end if;

  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;

  select result into v_existing from private.player_roll_requests
   where user_id=v_uid and request_id=p_request_id;
  if found then return v_existing || jsonb_build_object('duplicate',true); end if;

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

  select coalesce(max(nullif(a.details->>'multiplier','')::numeric),1)
    into v_coin_boost
    from public.admin_actions a
   where a.action_type='coin_boost'
     and a.created_at>v_now-interval '24 hours'
     and nullif(a.details->>'starts_at','')::timestamptz<=v_now
     and nullif(a.details->>'expires_at','')::timestamptz>v_now
     and (a.details->>'scope'='all'
       or (a.details->>'scope'='single' and a.details->>'target_user_id'=v_uid::text));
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
  v_heaven2 := v_heaven_mode in ('angel2','angel3');
  select greatest(coalesce(nullif(v_save->>'rolls','')::bigint,0),coalesce(total_rolls,0))+1
    into v_rolls from public.player_profiles where user_id=v_uid;
  if v_rolls is null then v_rolls:=greatest(0,coalesce(nullif(v_save->>'rolls','')::bigint,0))+1; end if;
  v_tenth := mod(v_rolls,10)=0;
  v_charge_bonus := case when coalesce(nullif(v_save->>'petSkillLuckCharges','')::integer,0)>0
    then greatest(0,coalesce(nullif(v_save->>'petSkillLuckBonus','')::integer,100)) else 0 end;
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
      ) order by e.ordinality),'[]'::jsonb)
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
      )) *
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

  v_auto_sold := not v_auto_collected
    and not (v_weather_key is not null and coalesce((v_save->>'autoDepositWeatherEnabled')::boolean,false)
      and exists(select 1 from jsonb_array_elements_text(coalesce(v_save->'autoDepositDice','[]'::jsonb)) x(id) where x.id=v_dice_id))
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
  insert into private.player_roll_requests(user_id,request_id,result,created_at)
  values(v_uid,p_request_id,v_result,v_now);
  return v_result;
end;
$function$;

revoke all on function private.roll_random_below(bigint) from public,anon,authenticated;
revoke all on function private.roll_weather_minute(bigint) from public,anon,authenticated;
revoke all on function private.pet_weight_skill_multiplier(numeric) from public,anon,authenticated;
revoke all on function private.refresh_player_potion_save(uuid,jsonb) from public,anon,authenticated;
grant usage on schema private to service_role;
grant execute on function private.roll_random_below(bigint) to service_role;
grant execute on function private.roll_weather_minute(bigint) to service_role;
grant execute on function private.pet_weight_skill_multiplier(numeric) to service_role;
grant execute on function private.refresh_player_potion_save(uuid,jsonb) to service_role;

revoke all on function public.get_player_potion_state() from public,anon,authenticated;
revoke all on function public.craft_player_potion(text) from public,anon,authenticated;
revoke all on function public.use_player_potion(text) from public,anon,authenticated;
revoke all on function public.use_heaven_potion(text) from public,anon,authenticated;
revoke all on function public.roll_dice(uuid,text) from public,anon,authenticated;
grant execute on function public.get_player_potion_state() to authenticated;
grant execute on function public.craft_player_potion(text) to authenticated;
grant execute on function public.use_player_potion(text) to authenticated;
grant execute on function public.use_heaven_potion(text) to authenticated;
grant execute on function public.roll_dice(uuid,text) to authenticated;

-- The full-save legacy RPC is no longer an allowed write path. All cloud clients use delta sync.
revoke all on function public.sync_player_game_save(timestamptz,jsonb,jsonb) from public,anon,authenticated;

-- Rebuild the delta save boundary so only preferences may be client-patched. Roll results,
-- inventory, currency, pet ownership, potion inventory/effects and skill charges are server-owned.
create or replace function public.sync_player_game_save_delta(
  p_expected_updated_at timestamptz,
  p_save_patch jsonb,
  p_profile jsonb
)
returns jsonb
language plpgsql
security definer
set search_path to 'public','pg_temp'
as $function$
declare
  v_user_id uuid := auth.uid();
  v_now timestamptz := clock_timestamp();
  v_current_updated_at timestamptz;
  v_current_save jsonb;
  v_next_save jsonb;
  v_saved_data jsonb;
  v_safe_patch jsonb;
  v_safe_potions jsonb;
  v_effective_rolls bigint;
begin
  if v_user_id is null then raise exception 'Authentication required' using errcode='42501'; end if;
  if jsonb_typeof(p_save_patch) is distinct from 'object'
     or jsonb_typeof(p_profile) is distinct from 'object' then
    raise exception 'Invalid save patch' using errcode='22023';
  end if;
  if exists(select 1 from jsonb_object_keys(p_save_patch) k(key) where key not in (
    'dumplingWeatherRewardClaimed','pets','equippedPetUids','petDiscovered','rollHistory',
    'petSkillLuckCharges','petSkillLuckBonus','petSkillDaily','petSkillLogin','petSkillSpeed',
    'name','joined','rolls','bag','bagCapacity','first','rollCounts','lockedDice','gloves',
    'equipped','items','equippedItem','best','coins','currencyVersion','adminGrantApplied',
    'autoSellThreshold','autoDeleteDice','autoSold','autoDepositWeatherEnabled','autoDepositThreshold',
    'autoDepositDice','questDate','quest','dailyQuestCompletions','weatherConvertAt','achievements',
    'achievementRulesVersion','potions','petAutoSellRarities','halloweenUnlocked','dailyShop',
    'giftCoins','purchasedEventEggs','moneyPotionRemainder','moneyPotionRemainder'
  )) then raise exception 'Save patch contains unsupported fields' using errcode='22023'; end if;
  if exists(select 1 from jsonb_object_keys(p_profile) k(key) where key not in (
    'username','unique_dice','rarest_den','pet_income_per_second','achievement_count','achievement_reached_at'
  )) then raise exception 'Profile patch contains unsupported fields' using errcode='22023'; end if;
  if pg_column_size(p_save_patch)>2097152 then raise exception 'Save patch is too large' using errcode='22023'; end if;

  v_safe_patch:=p_save_patch-array[
    'dumplingWeatherRewardClaimed','pets','petDiscovered','potions','petSkillLuckCharges',
    'petSkillLuckBonus','petSkillDaily','petSkillLogin','petSkillSpeed','rolls','bag','first',
    'rollCounts','gloves','items','equippedItem','best','coins','currencyVersion','adminGrantApplied',
    'autoSold','giftCoins','purchasedEventEggs','halloweenUnlocked','moneyPotionRemainder'
  ]::text[];
  if p_save_patch ? 'potions' then
    v_safe_potions:=coalesce(p_save_patch->'potions','{}'::jsonb)
      - array['inventory','materials','active','activeSpeed','activeMoney','angelCharges','angelMode']::text[];
  else
    v_safe_potions:=null;
  end if;

  select save_data,updated_at into v_current_save,v_current_updated_at
    from public.game_saves where user_id=v_user_id for update;

  if not found then
    if p_expected_updated_at is not null then
      return jsonb_build_object('ok',false,'conflict',true,'updated_at',null);
    end if;
    -- New cloud accounts begin with a clean server-issued baseline. Local snapshots
    -- cannot bootstrap dice, coins, pets, equipment, potion inventory or roll counts.
    v_next_save:=jsonb_build_object(
      'bag','{}'::jsonb,'rolls',0,'coins',0,'first','{}'::jsonb,'rollCounts','{}'::jsonb,
      'best','{}'::jsonb,'gloves',jsonb_build_object('g0',1),'equipped','g0',
      'pets','[]'::jsonb,'equippedPetUids','[]'::jsonb,'petSkillLuckCharges',0,
      'petSkillLuckBonus',0,'petSkillDaily',jsonb_build_object('date',(v_now at time zone 'Asia/Taipei')::date,'s4',0,'s5',0),
      'potions',jsonb_build_object('inventory','{}'::jsonb,'materials','{}'::jsonb,
        'active',jsonb_build_object('type','','expiresAt',0),
        'activeSpeed',jsonb_build_object('type','','expiresAt',0),
        'activeMoney',jsonb_build_object('type','','expiresAt',0),'angelCharges',0,'angelMode',''),
      'bagCapacity',35
    ) || (v_safe_patch-array['equipped','equippedPetUids']::text[]);
    if v_safe_potions is not null then
      v_next_save:=jsonb_set(v_next_save,'{potions}',coalesce(v_next_save->'potions','{}'::jsonb)||v_safe_potions,true);
    end if;
    insert into private.player_roll_authority(user_id,legacy_bootstrap)
    values(v_user_id,true) on conflict(user_id) do nothing;
    insert into public.game_saves(user_id,save_data,updated_at) values(v_user_id,v_next_save,v_now)
    on conflict(user_id) do nothing returning save_data,updated_at into v_saved_data,v_current_updated_at;
    if not found then
      select updated_at into v_current_updated_at from public.game_saves where user_id=v_user_id;
      return jsonb_build_object('ok',false,'conflict',true,'updated_at',v_current_updated_at);
    end if;
  else
    if p_expected_updated_at is null or v_current_updated_at is distinct from p_expected_updated_at then
      return jsonb_build_object('ok',false,'conflict',true,'updated_at',v_current_updated_at);
    end if;
    v_next_save:=coalesce(v_current_save,'{}'::jsonb)||v_safe_patch;
    if v_safe_potions is not null then
      v_next_save:=jsonb_set(v_next_save,'{potions}',
        coalesce(v_current_save->'potions','{}'::jsonb)||v_safe_potions,true);
    end if;
    if v_safe_patch ? 'equipped' and coalesce((v_current_save->'gloves'->>(v_safe_patch->>'equipped'))::integer,0)<=0 then
      v_next_save:=jsonb_set(v_next_save,'{equipped}',coalesce(v_current_save->'equipped','"g0"'::jsonb),true);
    end if;
    if v_safe_patch ? 'equippedPetUids' and (
      jsonb_typeof(v_safe_patch->'equippedPetUids') is distinct from 'array'
      or jsonb_array_length(v_safe_patch->'equippedPetUids')>3
      or exists(
        select 1 from jsonb_array_elements_text(v_safe_patch->'equippedPetUids') requested(uid)
        where not exists(select 1 from jsonb_array_elements(coalesce(v_current_save->'pets','[]'::jsonb)) owned(pet)
          where pet->>'uid'=requested.uid)
      )
    ) then
      v_next_save:=jsonb_set(v_next_save,'{equippedPetUids}',coalesce(v_current_save->'equippedPetUids','[]'::jsonb),true);
    end if;
  end if;

  v_effective_rolls:=greatest(
    coalesce(nullif(v_next_save->>'rolls','')::bigint,0),
    coalesce((select total_rolls from public.player_profiles where user_id=v_user_id),0)
  );
  v_next_save:=jsonb_set(v_next_save,'{rolls}',to_jsonb(v_effective_rolls),true);
  update public.game_saves set save_data=v_next_save,updated_at=v_now
   where user_id=v_user_id and (v_current_updated_at is null or updated_at=v_current_updated_at)
  returning save_data,updated_at into v_saved_data,v_current_updated_at;
  if not found then return jsonb_build_object('ok',false,'conflict',true,'updated_at',null); end if;

  insert into public.player_profiles(user_id,username,total_rolls,unique_dice,rarest_den,coins,
    pet_income_per_second,achievement_count,achievement_reached_at,last_seen,updated_at)
  values(v_user_id,coalesce(nullif(v_saved_data->>'name',''),'旅人'),v_effective_rolls,
    (select count(*)::integer from jsonb_object_keys(coalesce(v_saved_data->'first','{}'::jsonb))),
    coalesce(nullif(v_saved_data->'best'->>'den','')::bigint,0),
    greatest(0,coalesce(nullif(v_saved_data->>'coins','')::bigint,0)),
    greatest(0,coalesce(nullif(p_profile->>'pet_income_per_second','')::bigint,0)),
    greatest(0,coalesce(nullif(p_profile->>'achievement_count','')::integer,0)),
    nullif(p_profile->>'achievement_reached_at','')::timestamptz,v_now,v_now)
  on conflict(user_id) do update set
    username=excluded.username,total_rolls=greatest(public.player_profiles.total_rolls,excluded.total_rolls),
    unique_dice=excluded.unique_dice,rarest_den=greatest(public.player_profiles.rarest_den,excluded.rarest_den),
    coins=excluded.coins,pet_income_per_second=excluded.pet_income_per_second,
    achievement_count=excluded.achievement_count,achievement_reached_at=excluded.achievement_reached_at,
    last_seen=excluded.last_seen,updated_at=excluded.updated_at;

  return jsonb_build_object('ok',true,'conflict',false,'updated_at',v_current_updated_at,'total_rolls',v_effective_rolls);
end;
$function$;

revoke all on function public.sync_player_game_save_delta(timestamptz,jsonb,jsonb) from public,anon;
grant execute on function public.sync_player_game_save_delta(timestamptz,jsonb,jsonb) to authenticated;

comment on function public.roll_dice(uuid,text) is
  'T-0006 atomic server-authoritative CSPRNG roll. Result, inventory, counters, potion/skill consumption and rarest guild scoring commit together.';
comment on table private.player_roll_requests is
  'T-0006 idempotency ledger: one authoritative result per user/request UUID.';
 then (gs.save_data #>> '{potions,activeMoney,expiresAt}')::numeric else 0 end > extract(epoch from clock_timestamp())*1000
            then gs.save_data #>> '{potions,activeMoney,type}' end,
       case when gs.save_data #>> '{potions,activeMoney,type}' in ('money1','money2')
                  and coalesce(nullif(gs.save_data #>> '{potions,activeMoney,expiresAt}','')::numeric,0) > extract(epoch from clock_timestamp())*1000
            then to_timestamp((gs.save_data #>> '{potions,activeMoney,expiresAt}')::numeric/1000) end
  from public.game_saves gs
on conflict(user_id) do nothing;

create table if not exists private.player_roll_requests (
  user_id uuid not null references auth.users(id) on delete cascade,
  request_id uuid not null,
  result jsonb not null,
  created_at timestamptz not null default clock_timestamp(),
  primary key(user_id,request_id)
);
alter table private.player_roll_requests enable row level security;
revoke all on table private.player_roll_requests from public,anon,authenticated;

create or replace function private.roll_random_below(p_upper bigint)
returns bigint
language plpgsql
volatile
security definer
set search_path to ''
as $function$
declare
  v_bytes bytea;
  v_value bigint;
  v_limit numeric;
  v_i integer;
begin
  if p_upper is null or p_upper <= 0 then
    raise exception 'invalid_random_range' using errcode='22023';
  end if;
  v_limit := floor(72057594037927936::numeric / p_upper) * p_upper;
  loop
    v_bytes := extensions.gen_random_bytes(7);
    v_value := 0;
    for v_i in 0..6 loop
      v_value := v_value * 256 + get_byte(v_bytes,v_i);
    end loop;
    if v_value::numeric < v_limit then
      return mod(v_value,p_upper);
    end if;
  end loop;
end;
$function$;

create or replace function private.roll_weather_minute(p_minute bigint)
returns numeric
language plpgsql
immutable
set search_path to ''
as $function$
declare
  v_x bigint;
begin
  v_x := mod(p_minute,4294967296)::bigint # 2654435769;
  v_x := mod(((v_x # (v_x >> 16))::numeric * 569420461),4294967296)::bigint;
  v_x := mod(((v_x # (v_x >> 15))::numeric * 1935289751),4294967296)::bigint;
  v_x := (v_x # (v_x >> 15));
  return v_x::numeric / 4294967296::numeric;
end;
$function$;

create or replace function private.pet_weight_skill_multiplier(p_kg numeric)
returns numeric
language sql
immutable
set search_path to ''
as $function$
  select case
    when coalesce(p_kg,1)<100 then 1
    when p_kg<=200 then 1.2
    when p_kg<=500 then 1.5
    when p_kg<=1000 then 1.8
    when p_kg<=2000 then 2
    when p_kg<=5000 then 2.5
    when p_kg<=10000 then 2.8
    when p_kg<=40000 then 3
    when p_kg<=100000 then 3.5
    when p_kg<=500000 then 3.8
    when p_kg<=3000000 then 4
    else 4.5
  end;
$function$;

create or replace function private.refresh_player_potion_save(p_user_id uuid,p_save jsonb)
returns jsonb
language plpgsql
volatile
security definer
set search_path to ''
as $function$
declare
  v_potions jsonb := coalesce(p_save->'potions','{}'::jsonb);
  v_inventory jsonb := '{}'::jsonb;
  v_effect private.player_timed_potion_effects%rowtype;
  v_heaven private.player_heaven_potion_effects%rowtype;
  v_item record;
begin
  for v_item in
    select potion_id,quantity from private.player_potion_inventory where user_id=p_user_id
    union all
    select potion_id,quantity from private.player_heaven_potion_inventory where user_id=p_user_id
  loop
    v_inventory := jsonb_set(v_inventory,array[v_item.potion_id],to_jsonb(v_item.quantity),true);
  end loop;
  select * into v_effect from private.player_timed_potion_effects where user_id=p_user_id;
  select * into v_heaven from private.player_heaven_potion_effects where user_id=p_user_id;

  v_potions := jsonb_set(v_potions,'{inventory}',v_inventory,true);
  v_potions := jsonb_set(v_potions,'{active}',jsonb_build_object(
    'type',case when v_effect.luck_expires_at>clock_timestamp() then v_effect.luck_potion_id else '' end,
    'expiresAt',case when v_effect.luck_expires_at>clock_timestamp() then floor(extract(epoch from v_effect.luck_expires_at)*1000) else 0 end
  ),true);
  v_potions := jsonb_set(v_potions,'{activeSpeed}',jsonb_build_object(
    'type',case when v_effect.speed_expires_at>clock_timestamp() then v_effect.speed_potion_id else '' end,
    'expiresAt',case when v_effect.speed_expires_at>clock_timestamp() then floor(extract(epoch from v_effect.speed_expires_at)*1000) else 0 end
  ),true);
  v_potions := jsonb_set(v_potions,'{activeMoney}',jsonb_build_object(
    'type',case when v_effect.money_expires_at>clock_timestamp() then v_effect.money_potion_id else '' end,
    'expiresAt',case when v_effect.money_expires_at>clock_timestamp() then floor(extract(epoch from v_effect.money_expires_at)*1000) else 0 end
  ),true);
  v_potions := jsonb_set(v_potions,'{angelCharges}',to_jsonb(coalesce(v_heaven.remaining_rolls,0)),true);
  v_potions := jsonb_set(v_potions,'{angelMode}',to_jsonb(coalesce(v_heaven.potion_id,'')),true);
  return jsonb_set(coalesce(p_save,'{}'::jsonb),'{potions}',v_potions,true);
end;
$function$;

create or replace function public.get_player_potion_state()
returns jsonb
language plpgsql
stable
security definer
set search_path to ''
as $function$
declare v_uid uuid := auth.uid(); v_save jsonb; v_state jsonb; v_updated timestamptz;
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  select save_data,updated_at into v_save,v_updated from public.game_saves where user_id=v_uid;
  v_state := private.refresh_player_potion_save(v_uid,coalesce(v_save,'{}'::jsonb));
  return jsonb_build_object('potions',v_state->'potions','save_data',v_state,'updated_at',v_updated);
end;
$function$;

create or replace function public.craft_player_potion(p_potion_id text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_save jsonb;
  v_bag jsonb;
  v_potions jsonb;
  v_materials jsonb;
  v_recipe jsonb;
  v_item record;
  v_have integer;
  v_stash integer;
  v_need integer;
  v_take integer;
  v_updated timestamptz := clock_timestamp();
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  v_recipe := case p_potion_id
    when 'luck1' then '[{"id":"d5","qty":2}]'::jsonb
    when 'luck2' then '[{"id":"d7","qty":2},{"id":"d9","qty":1}]'::jsonb
    when 'luck3' then '[{"id":"d11","qty":2},{"id":"d14","qty":1}]'::jsonb
    when 'speed1' then '[{"id":"d7","qty":2}]'::jsonb
    when 'speed2' then '[{"id":"d9","qty":2},{"id":"d8","qty":1}]'::jsonb
    when 'money1' then '[{"id":"d8","qty":2},{"id":"d10","qty":1}]'::jsonb
    when 'money2' then '[{"id":"d11","qty":2},{"id":"d14","qty":1},{"id":"potion:money1","qty":1}]'::jsonb
    when 'angel1' then '[{"id":"d16","qty":2},{"id":"d17","qty":1}]'::jsonb
    when 'angel2' then '[{"id":"potion:angel1","qty":1},{"id":"potion:luck2","qty":10},{"id":"d18","qty":1}]'::jsonb
    when 'angel3' then '[{"id":"potion:angel2","qty":1},{"id":"d29","qty":1},{"id":"d19","qty":1}]'::jsonb
    else null
  end;
  if v_recipe is null then raise exception 'invalid_potion_recipe' using errcode='22023'; end if;

  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;
  if v_heaven_mode is not null then
    if v_charge<=1 then
      delete from private.player_heaven_potion_effects where user_id=v_uid;
    else
      update private.player_heaven_potion_effects set remaining_rolls=v_charge-1,updated_at=v_now where user_id=v_uid;
    end if;
  end if;

  v_bag := coalesce(v_save->'bag','{}'::jsonb);
  v_potions := coalesce(v_save->'potions','{}'::jsonb);
  v_materials := case when jsonb_typeof(v_potions->'materials')='object' then v_potions->'materials' else '{}'::jsonb end;

  for v_item in select * from jsonb_to_recordset(v_recipe) as x(id text,qty integer) loop
    if left(v_item.id,7)='potion:' then
      if right(v_item.id,length(v_item.id)-7) in ('angel1','angel2','angel3') then
        select quantity into v_have from private.player_heaven_potion_inventory
         where user_id=v_uid and potion_id=right(v_item.id,length(v_item.id)-7) for update;
      else
        select quantity into v_have from private.player_potion_inventory
         where user_id=v_uid and potion_id=right(v_item.id,length(v_item.id)-7) for update;
      end if;
      if coalesce(v_have,0)<v_item.qty then raise exception 'potion_material_insufficient' using errcode='22023'; end if;
    else
      v_have := coalesce(nullif(v_materials->>v_item.id,'')::integer,0)
              + coalesce(nullif(v_bag->>v_item.id,'')::integer,0);
      if v_have<v_item.qty then raise exception 'potion_material_insufficient' using errcode='22023'; end if;
    end if;
  end loop;

  for v_item in select * from jsonb_to_recordset(v_recipe) as x(id text,qty integer) loop
    if left(v_item.id,7)='potion:' then
      if right(v_item.id,length(v_item.id)-7) in ('angel1','angel2','angel3') then
        update private.player_heaven_potion_inventory
           set quantity=quantity-v_item.qty,updated_at=v_updated
         where user_id=v_uid and potion_id=right(v_item.id,length(v_item.id)-7);
      else
        update private.player_potion_inventory
           set quantity=quantity-v_item.qty,updated_at=v_updated
         where user_id=v_uid and potion_id=right(v_item.id,length(v_item.id)-7);
      end if;
    else
      v_stash := coalesce(nullif(v_materials->>v_item.id,'')::integer,0);
      v_take := least(v_stash,v_item.qty);
      v_need := v_item.qty-v_take;
      if v_take>0 then
        v_materials := case when v_stash=v_take then v_materials-v_item.id
          else jsonb_set(v_materials,array[v_item.id],to_jsonb(v_stash-v_take),true) end;
      end if;
      if v_need>0 then
        v_have := coalesce(nullif(v_bag->>v_item.id,'')::integer,0)-v_need;
        v_bag := case when v_have<=0 then v_bag-v_item.id
          else jsonb_set(v_bag,array[v_item.id],to_jsonb(v_have),true) end;
      end if;
    end if;
  end loop;

  if p_potion_id in ('angel1','angel2','angel3') then
    perform private.grant_player_heaven_potions(v_uid,p_potion_id,1);
  else
    insert into private.player_potion_inventory(user_id,potion_id,quantity,updated_at)
    values(v_uid,p_potion_id,1,v_updated)
    on conflict(user_id,potion_id) do update
      set quantity=private.player_potion_inventory.quantity+1,updated_at=excluded.updated_at
      where private.player_potion_inventory.quantity<100000;
    if not found then raise exception 'potion_inventory_limit' using errcode='22003'; end if;
  end if;

  v_save := jsonb_set(v_save,'{bag}',v_bag,true);
  v_potions := jsonb_set(v_potions,'{materials}',v_materials,true);
  v_save := jsonb_set(v_save,'{potions}',v_potions,true);
  v_save := private.refresh_player_potion_save(v_uid,v_save);
  v_save := jsonb_set(v_save,'{quest,craft}',to_jsonb(coalesce(nullif(v_save#>>'{quest,craft}','')::integer,0)+1),true);
  update public.game_saves set save_data=v_save,updated_at=v_updated where user_id=v_uid;
  return jsonb_build_object('ok',true,'save_data',v_save,'updated_at',v_updated);
end;
$function$;

create or replace function public.use_player_potion(p_potion_id text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_category text;
  v_expiry timestamptz;
  v_effect private.player_timed_potion_effects%rowtype;
  v_quantity integer;
  v_save jsonb;
  v_updated timestamptz := clock_timestamp();
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;
  v_category := case when p_potion_id in ('luck1','luck2','luck3') then 'luck'
                     when p_potion_id in ('speed1','speed2') then 'speed'
                     when p_potion_id in ('money1','money2') then 'money' end;
  if v_category is null then raise exception 'invalid_timed_potion' using errcode='22023'; end if;

  select quantity into v_quantity from private.player_potion_inventory
   where user_id=v_uid and potion_id=p_potion_id for update;
  if not found or v_quantity<1 then raise exception 'potion_not_owned' using errcode='22023'; end if;
  select * into v_effect from private.player_timed_potion_effects where user_id=v_uid for update;
  if not found then
    insert into private.player_timed_potion_effects(user_id) values(v_uid)
    on conflict(user_id) do nothing;
    select * into v_effect from private.player_timed_potion_effects where user_id=v_uid for update;
  end if;

  if v_category='luck' then
    v_expiry := case when v_effect.luck_potion_id=p_potion_id and v_effect.luck_expires_at>v_updated
      then v_effect.luck_expires_at else v_updated end + interval '5 minutes';
    update private.player_timed_potion_effects set luck_potion_id=p_potion_id,luck_expires_at=v_expiry,updated_at=v_updated where user_id=v_uid;
  elsif v_category='speed' then
    v_expiry := case when v_effect.speed_potion_id=p_potion_id and v_effect.speed_expires_at>v_updated
      then v_effect.speed_expires_at else v_updated end + interval '5 minutes';
    update private.player_timed_potion_effects set speed_potion_id=p_potion_id,speed_expires_at=v_expiry,updated_at=v_updated where user_id=v_uid;
  else
    v_expiry := case when v_effect.money_potion_id=p_potion_id and v_effect.money_expires_at>v_updated
      then v_effect.money_expires_at else v_updated end + interval '5 minutes';
    update private.player_timed_potion_effects set money_potion_id=p_potion_id,money_expires_at=v_expiry,updated_at=v_updated where user_id=v_uid;
  end if;
  update private.player_potion_inventory set quantity=quantity-1,updated_at=v_updated where user_id=v_uid and potion_id=p_potion_id;

  v_save := private.refresh_player_potion_save(v_uid,v_save);
  update public.game_saves set save_data=v_save,updated_at=v_updated where user_id=v_uid;
  return jsonb_build_object('ok',true,'potion_id',p_potion_id,'category',v_category,
    'expires_at',v_expiry,'save_data',v_save,'updated_at',v_updated);
end;
$function$;

create or replace function public.use_heaven_potion(p_potion_id text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_quantity integer;
  v_active_id text;
  v_activation jsonb;
  v_save jsonb;
  v_updated timestamptz := clock_timestamp();
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  if p_potion_id not in ('angel1','angel2','angel3') then raise exception 'invalid_heaven_potion' using errcode='22023'; end if;
  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;
  select quantity into v_quantity from private.player_heaven_potion_inventory
   where user_id=v_uid and potion_id=p_potion_id for update;
  if not found or v_quantity<1 then raise exception 'heaven_potion_not_owned' using errcode='22023'; end if;
  select potion_id into v_active_id from private.player_heaven_potion_effects where user_id=v_uid for update;
  if found and v_active_id<>p_potion_id then raise exception 'heaven_potion_already_active' using errcode='55000'; end if;
  update private.player_heaven_potion_inventory set quantity=quantity-1,updated_at=v_updated
   where user_id=v_uid and potion_id=p_potion_id;
  v_activation := private.activate_player_heaven_potion_effect(v_uid,p_potion_id,1);
  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;
  v_save := private.refresh_player_potion_save(v_uid,v_save);
  update public.game_saves set save_data=v_save,updated_at=v_updated where user_id=v_uid;
  return jsonb_build_object('ok',true,'potion_id',p_potion_id,
    'inventory_count',v_quantity-1,'remaining_rolls',(v_activation->>'remaining_rolls')::integer,
    'save_data',v_save,'updated_at',v_updated);
end;
$function$;

create or replace function public.roll_dice(p_request_id uuid,p_device_id text)
returns jsonb
language plpgsql
volatile
security definer
set search_path to ''
as $function$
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
  v_weather_bonus numeric;
  v_potion_multiplier numeric;
  v_item record;
  v_profile_name text;
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  if p_request_id is null then raise exception 'roll_request_id_required' using errcode='22023'; end if;
  if p_device_id is null or length(p_device_id)<8 or length(p_device_id)>128 then
    raise exception 'device_lock_required' using errcode='42501';
  end if;
  perform 1 from public.account_device_locks
   where user_id=v_uid and device_id=p_device_id
     and heartbeat_at>v_now-interval '45 seconds'
   for update;
  if not found then raise exception 'device_lock_expired' using errcode='42501'; end if;

  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;

  select result into v_existing from private.player_roll_requests
   where user_id=v_uid and request_id=p_request_id;
  if found then return v_existing || jsonb_build_object('duplicate',true); end if;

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

  select coalesce(max(nullif(a.details->>'multiplier','')::numeric),1)
    into v_coin_boost
    from public.admin_actions a
   where a.action_type='coin_boost'
     and a.created_at>v_now-interval '24 hours'
     and nullif(a.details->>'starts_at','')::timestamptz<=v_now
     and nullif(a.details->>'expires_at','')::timestamptz>v_now
     and (a.details->>'scope'='all'
       or (a.details->>'scope'='single' and a.details->>'target_user_id'=v_uid::text));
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
  v_heaven2 := v_heaven_mode in ('angel2','angel3');
  select greatest(coalesce(nullif(v_save->>'rolls','')::bigint,0),coalesce(total_rolls,0))+1
    into v_rolls from public.player_profiles where user_id=v_uid;
  if v_rolls is null then v_rolls:=greatest(0,coalesce(nullif(v_save->>'rolls','')::bigint,0))+1; end if;
  v_tenth := mod(v_rolls,10)=0;
  v_charge_bonus := case when coalesce(nullif(v_save->>'petSkillLuckCharges','')::integer,0)>0
    then greatest(0,coalesce(nullif(v_save->>'petSkillLuckBonus','')::integer,100)) else 0 end;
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
      ) order by e.ordinality),'[]'::jsonb)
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
      )) *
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

  v_auto_sold := not v_auto_collected
    and not (v_weather_key is not null and coalesce((v_save->>'autoDepositWeatherEnabled')::boolean,false)
      and exists(select 1 from jsonb_array_elements_text(coalesce(v_save->'autoDepositDice','[]'::jsonb)) x(id) where x.id=v_dice_id))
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
  insert into private.player_roll_requests(user_id,request_id,result,created_at)
  values(v_uid,p_request_id,v_result,v_now);
  return v_result;
end;
$function$;

revoke all on function private.roll_random_below(bigint) from public,anon,authenticated;
revoke all on function private.roll_weather_minute(bigint) from public,anon,authenticated;
revoke all on function private.pet_weight_skill_multiplier(numeric) from public,anon,authenticated;
revoke all on function private.refresh_player_potion_save(uuid,jsonb) from public,anon,authenticated;
grant usage on schema private to service_role;
grant execute on function private.roll_random_below(bigint) to service_role;
grant execute on function private.roll_weather_minute(bigint) to service_role;
grant execute on function private.pet_weight_skill_multiplier(numeric) to service_role;
grant execute on function private.refresh_player_potion_save(uuid,jsonb) to service_role;

revoke all on function public.get_player_potion_state() from public,anon,authenticated;
revoke all on function public.craft_player_potion(text) from public,anon,authenticated;
revoke all on function public.use_player_potion(text) from public,anon,authenticated;
revoke all on function public.use_heaven_potion(text) from public,anon,authenticated;
revoke all on function public.roll_dice(uuid,text) from public,anon,authenticated;
grant execute on function public.get_player_potion_state() to authenticated;
grant execute on function public.craft_player_potion(text) to authenticated;
grant execute on function public.use_player_potion(text) to authenticated;
grant execute on function public.use_heaven_potion(text) to authenticated;
grant execute on function public.roll_dice(uuid,text) to authenticated;

-- The full-save legacy RPC is no longer an allowed write path. All cloud clients use delta sync.
revoke all on function public.sync_player_game_save(timestamptz,jsonb,jsonb) from public,anon,authenticated;

-- Rebuild the delta save boundary so only preferences may be client-patched. Roll results,
-- inventory, currency, pet ownership, potion inventory/effects and skill charges are server-owned.
create or replace function public.sync_player_game_save_delta(
  p_expected_updated_at timestamptz,
  p_save_patch jsonb,
  p_profile jsonb
)
returns jsonb
language plpgsql
security definer
set search_path to 'public','pg_temp'
as $function$
declare
  v_user_id uuid := auth.uid();
  v_now timestamptz := clock_timestamp();
  v_current_updated_at timestamptz;
  v_current_save jsonb;
  v_next_save jsonb;
  v_saved_data jsonb;
  v_safe_patch jsonb;
  v_safe_potions jsonb;
  v_effective_rolls bigint;
begin
  if v_user_id is null then raise exception 'Authentication required' using errcode='42501'; end if;
  if jsonb_typeof(p_save_patch) is distinct from 'object'
     or jsonb_typeof(p_profile) is distinct from 'object' then
    raise exception 'Invalid save patch' using errcode='22023';
  end if;
  if exists(select 1 from jsonb_object_keys(p_save_patch) k(key) where key not in (
    'dumplingWeatherRewardClaimed','pets','equippedPetUids','petDiscovered','rollHistory',
    'petSkillLuckCharges','petSkillLuckBonus','petSkillDaily','petSkillLogin','petSkillSpeed',
    'name','joined','rolls','bag','bagCapacity','first','rollCounts','lockedDice','gloves',
    'equipped','items','equippedItem','best','coins','currencyVersion','adminGrantApplied',
    'autoSellThreshold','autoDeleteDice','autoSold','autoDepositWeatherEnabled','autoDepositThreshold',
    'autoDepositDice','questDate','quest','dailyQuestCompletions','weatherConvertAt','achievements',
    'achievementRulesVersion','potions','petAutoSellRarities','halloweenUnlocked','dailyShop',
    'giftCoins','purchasedEventEggs','moneyPotionRemainder','moneyPotionRemainder'
  )) then raise exception 'Save patch contains unsupported fields' using errcode='22023'; end if;
  if exists(select 1 from jsonb_object_keys(p_profile) k(key) where key not in (
    'username','unique_dice','rarest_den','pet_income_per_second','achievement_count','achievement_reached_at'
  )) then raise exception 'Profile patch contains unsupported fields' using errcode='22023'; end if;
  if pg_column_size(p_save_patch)>2097152 then raise exception 'Save patch is too large' using errcode='22023'; end if;

  v_safe_patch:=p_save_patch-array[
    'dumplingWeatherRewardClaimed','pets','petDiscovered','potions','petSkillLuckCharges',
    'petSkillLuckBonus','petSkillDaily','petSkillLogin','petSkillSpeed','rolls','bag','first',
    'rollCounts','gloves','items','equippedItem','best','coins','currencyVersion','adminGrantApplied',
    'autoSold','giftCoins','purchasedEventEggs','halloweenUnlocked','moneyPotionRemainder'
  ]::text[];
  if p_save_patch ? 'potions' then
    v_safe_potions:=coalesce(p_save_patch->'potions','{}'::jsonb)
      - array['inventory','materials','active','activeSpeed','activeMoney','angelCharges','angelMode']::text[];
  else
    v_safe_potions:=null;
  end if;

  select save_data,updated_at into v_current_save,v_current_updated_at
    from public.game_saves where user_id=v_user_id for update;

  if not found then
    if p_expected_updated_at is not null then
      return jsonb_build_object('ok',false,'conflict',true,'updated_at',null);
    end if;
    -- New cloud accounts begin with a clean server-issued baseline. Local snapshots
    -- cannot bootstrap dice, coins, pets, equipment, potion inventory or roll counts.
    v_next_save:=jsonb_build_object(
      'bag','{}'::jsonb,'rolls',0,'coins',0,'first','{}'::jsonb,'rollCounts','{}'::jsonb,
      'best','{}'::jsonb,'gloves',jsonb_build_object('g0',1),'equipped','g0',
      'pets','[]'::jsonb,'equippedPetUids','[]'::jsonb,'petSkillLuckCharges',0,
      'petSkillLuckBonus',0,'petSkillDaily',jsonb_build_object('date',(v_now at time zone 'Asia/Taipei')::date,'s4',0,'s5',0),
      'potions',jsonb_build_object('inventory','{}'::jsonb,'materials','{}'::jsonb,
        'active',jsonb_build_object('type','','expiresAt',0),
        'activeSpeed',jsonb_build_object('type','','expiresAt',0),
        'activeMoney',jsonb_build_object('type','','expiresAt',0),'angelCharges',0,'angelMode',''),
      'bagCapacity',35
    ) || (v_safe_patch-array['equipped','equippedPetUids']::text[]);
    if v_safe_potions is not null then
      v_next_save:=jsonb_set(v_next_save,'{potions}',coalesce(v_next_save->'potions','{}'::jsonb)||v_safe_potions,true);
    end if;
    insert into private.player_roll_authority(user_id,legacy_bootstrap)
    values(v_user_id,true) on conflict(user_id) do nothing;
    insert into public.game_saves(user_id,save_data,updated_at) values(v_user_id,v_next_save,v_now)
    on conflict(user_id) do nothing returning save_data,updated_at into v_saved_data,v_current_updated_at;
    if not found then
      select updated_at into v_current_updated_at from public.game_saves where user_id=v_user_id;
      return jsonb_build_object('ok',false,'conflict',true,'updated_at',v_current_updated_at);
    end if;
  else
    if p_expected_updated_at is null or v_current_updated_at is distinct from p_expected_updated_at then
      return jsonb_build_object('ok',false,'conflict',true,'updated_at',v_current_updated_at);
    end if;
    v_next_save:=coalesce(v_current_save,'{}'::jsonb)||v_safe_patch;
    if v_safe_potions is not null then
      v_next_save:=jsonb_set(v_next_save,'{potions}',
        coalesce(v_current_save->'potions','{}'::jsonb)||v_safe_potions,true);
    end if;
    if v_safe_patch ? 'equipped' and coalesce((v_current_save->'gloves'->>(v_safe_patch->>'equipped'))::integer,0)<=0 then
      v_next_save:=jsonb_set(v_next_save,'{equipped}',coalesce(v_current_save->'equipped','"g0"'::jsonb),true);
    end if;
    if v_safe_patch ? 'equippedPetUids' and (
      jsonb_typeof(v_safe_patch->'equippedPetUids') is distinct from 'array'
      or jsonb_array_length(v_safe_patch->'equippedPetUids')>3
      or exists(
        select 1 from jsonb_array_elements_text(v_safe_patch->'equippedPetUids') requested(uid)
        where not exists(select 1 from jsonb_array_elements(coalesce(v_current_save->'pets','[]'::jsonb)) owned(pet)
          where pet->>'uid'=requested.uid)
      )
    ) then
      v_next_save:=jsonb_set(v_next_save,'{equippedPetUids}',coalesce(v_current_save->'equippedPetUids','[]'::jsonb),true);
    end if;
  end if;

  v_effective_rolls:=greatest(
    coalesce(nullif(v_next_save->>'rolls','')::bigint,0),
    coalesce((select total_rolls from public.player_profiles where user_id=v_user_id),0)
  );
  v_next_save:=jsonb_set(v_next_save,'{rolls}',to_jsonb(v_effective_rolls),true);
  update public.game_saves set save_data=v_next_save,updated_at=v_now
   where user_id=v_user_id and (v_current_updated_at is null or updated_at=v_current_updated_at)
  returning save_data,updated_at into v_saved_data,v_current_updated_at;
  if not found then return jsonb_build_object('ok',false,'conflict',true,'updated_at',null); end if;

  insert into public.player_profiles(user_id,username,total_rolls,unique_dice,rarest_den,coins,
    pet_income_per_second,achievement_count,achievement_reached_at,last_seen,updated_at)
  values(v_user_id,coalesce(nullif(v_saved_data->>'name',''),'旅人'),v_effective_rolls,
    (select count(*)::integer from jsonb_object_keys(coalesce(v_saved_data->'first','{}'::jsonb))),
    coalesce(nullif(v_saved_data->'best'->>'den','')::bigint,0),
    greatest(0,coalesce(nullif(v_saved_data->>'coins','')::bigint,0)),
    greatest(0,coalesce(nullif(p_profile->>'pet_income_per_second','')::bigint,0)),
    greatest(0,coalesce(nullif(p_profile->>'achievement_count','')::integer,0)),
    nullif(p_profile->>'achievement_reached_at','')::timestamptz,v_now,v_now)
  on conflict(user_id) do update set
    username=excluded.username,total_rolls=greatest(public.player_profiles.total_rolls,excluded.total_rolls),
    unique_dice=excluded.unique_dice,rarest_den=greatest(public.player_profiles.rarest_den,excluded.rarest_den),
    coins=excluded.coins,pet_income_per_second=excluded.pet_income_per_second,
    achievement_count=excluded.achievement_count,achievement_reached_at=excluded.achievement_reached_at,
    last_seen=excluded.last_seen,updated_at=excluded.updated_at;

  return jsonb_build_object('ok',true,'conflict',false,'updated_at',v_current_updated_at,'total_rolls',v_effective_rolls);
end;
$function$;

revoke all on function public.sync_player_game_save_delta(timestamptz,jsonb,jsonb) from public,anon;
grant execute on function public.sync_player_game_save_delta(timestamptz,jsonb,jsonb) to authenticated;

comment on function public.roll_dice(uuid,text) is
  'T-0006 atomic server-authoritative CSPRNG roll. Result, inventory, counters, potion/skill consumption and rarest guild scoring commit together.';
comment on table private.player_roll_requests is
  'T-0006 idempotency ledger: one authoritative result per user/request UUID.';
 then (gs.save_data #>> '{potions,active,expiresAt}')::numeric else 0 end > extract(epoch from clock_timestamp())*1000
            then gs.save_data #>> '{potions,active,type}' end,
       case when gs.save_data #>> '{potions,active,type}' in ('luck1','luck2','luck3')
                  and coalesce(nullif(gs.save_data #>> '{potions,active,expiresAt}','')::numeric,0) > extract(epoch from clock_timestamp())*1000
            then to_timestamp((gs.save_data #>> '{potions,active,expiresAt}')::numeric/1000) end,
       case when gs.save_data #>> '{potions,activeSpeed,type}' in ('speed1','speed2')
                  and coalesce(nullif(gs.save_data #>> '{potions,activeSpeed,expiresAt}','')::numeric,0) > extract(epoch from clock_timestamp())*1000
            then gs.save_data #>> '{potions,activeSpeed,type}' end,
       case when gs.save_data #>> '{potions,activeSpeed,type}' in ('speed1','speed2')
                  and coalesce(nullif(gs.save_data #>> '{potions,activeSpeed,expiresAt}','')::numeric,0) > extract(epoch from clock_timestamp())*1000
            then to_timestamp((gs.save_data #>> '{potions,activeSpeed,expiresAt}')::numeric/1000) end,
       case when gs.save_data #>> '{potions,activeMoney,type}' in ('money1','money2')
                  and coalesce(nullif(gs.save_data #>> '{potions,activeMoney,expiresAt}','')::numeric,0) > extract(epoch from clock_timestamp())*1000
            then gs.save_data #>> '{potions,activeMoney,type}' end,
       case when gs.save_data #>> '{potions,activeMoney,type}' in ('money1','money2')
                  and coalesce(nullif(gs.save_data #>> '{potions,activeMoney,expiresAt}','')::numeric,0) > extract(epoch from clock_timestamp())*1000
            then to_timestamp((gs.save_data #>> '{potions,activeMoney,expiresAt}')::numeric/1000) end
  from public.game_saves gs
on conflict(user_id) do nothing;

create table if not exists private.player_roll_requests (
  user_id uuid not null references auth.users(id) on delete cascade,
  request_id uuid not null,
  result jsonb not null,
  created_at timestamptz not null default clock_timestamp(),
  primary key(user_id,request_id)
);
alter table private.player_roll_requests enable row level security;
revoke all on table private.player_roll_requests from public,anon,authenticated;

create or replace function private.roll_random_below(p_upper bigint)
returns bigint
language plpgsql
volatile
security definer
set search_path to ''
as $function$
declare
  v_bytes bytea;
  v_value bigint;
  v_limit numeric;
  v_i integer;
begin
  if p_upper is null or p_upper <= 0 then
    raise exception 'invalid_random_range' using errcode='22023';
  end if;
  v_limit := floor(72057594037927936::numeric / p_upper) * p_upper;
  loop
    v_bytes := extensions.gen_random_bytes(7);
    v_value := 0;
    for v_i in 0..6 loop
      v_value := v_value * 256 + get_byte(v_bytes,v_i);
    end loop;
    if v_value::numeric < v_limit then
      return mod(v_value,p_upper);
    end if;
  end loop;
end;
$function$;

create or replace function private.roll_weather_minute(p_minute bigint)
returns numeric
language plpgsql
immutable
set search_path to ''
as $function$
declare
  v_x bigint;
begin
  v_x := mod(p_minute,4294967296)::bigint # 2654435769;
  v_x := mod(((v_x # (v_x >> 16))::numeric * 569420461),4294967296)::bigint;
  v_x := mod(((v_x # (v_x >> 15))::numeric * 1935289751),4294967296)::bigint;
  v_x := (v_x # (v_x >> 15));
  return v_x::numeric / 4294967296::numeric;
end;
$function$;

create or replace function private.pet_weight_skill_multiplier(p_kg numeric)
returns numeric
language sql
immutable
set search_path to ''
as $function$
  select case
    when coalesce(p_kg,1)<100 then 1
    when p_kg<=200 then 1.2
    when p_kg<=500 then 1.5
    when p_kg<=1000 then 1.8
    when p_kg<=2000 then 2
    when p_kg<=5000 then 2.5
    when p_kg<=10000 then 2.8
    when p_kg<=40000 then 3
    when p_kg<=100000 then 3.5
    when p_kg<=500000 then 3.8
    when p_kg<=3000000 then 4
    else 4.5
  end;
$function$;

create or replace function private.refresh_player_potion_save(p_user_id uuid,p_save jsonb)
returns jsonb
language plpgsql
volatile
security definer
set search_path to ''
as $function$
declare
  v_potions jsonb := coalesce(p_save->'potions','{}'::jsonb);
  v_inventory jsonb := '{}'::jsonb;
  v_effect private.player_timed_potion_effects%rowtype;
  v_heaven private.player_heaven_potion_effects%rowtype;
  v_item record;
begin
  for v_item in
    select potion_id,quantity from private.player_potion_inventory where user_id=p_user_id
    union all
    select potion_id,quantity from private.player_heaven_potion_inventory where user_id=p_user_id
  loop
    v_inventory := jsonb_set(v_inventory,array[v_item.potion_id],to_jsonb(v_item.quantity),true);
  end loop;
  select * into v_effect from private.player_timed_potion_effects where user_id=p_user_id;
  select * into v_heaven from private.player_heaven_potion_effects where user_id=p_user_id;

  v_potions := jsonb_set(v_potions,'{inventory}',v_inventory,true);
  v_potions := jsonb_set(v_potions,'{active}',jsonb_build_object(
    'type',case when v_effect.luck_expires_at>clock_timestamp() then v_effect.luck_potion_id else '' end,
    'expiresAt',case when v_effect.luck_expires_at>clock_timestamp() then floor(extract(epoch from v_effect.luck_expires_at)*1000) else 0 end
  ),true);
  v_potions := jsonb_set(v_potions,'{activeSpeed}',jsonb_build_object(
    'type',case when v_effect.speed_expires_at>clock_timestamp() then v_effect.speed_potion_id else '' end,
    'expiresAt',case when v_effect.speed_expires_at>clock_timestamp() then floor(extract(epoch from v_effect.speed_expires_at)*1000) else 0 end
  ),true);
  v_potions := jsonb_set(v_potions,'{activeMoney}',jsonb_build_object(
    'type',case when v_effect.money_expires_at>clock_timestamp() then v_effect.money_potion_id else '' end,
    'expiresAt',case when v_effect.money_expires_at>clock_timestamp() then floor(extract(epoch from v_effect.money_expires_at)*1000) else 0 end
  ),true);
  v_potions := jsonb_set(v_potions,'{angelCharges}',to_jsonb(coalesce(v_heaven.remaining_rolls,0)),true);
  v_potions := jsonb_set(v_potions,'{angelMode}',to_jsonb(coalesce(v_heaven.potion_id,'')),true);
  return jsonb_set(coalesce(p_save,'{}'::jsonb),'{potions}',v_potions,true);
end;
$function$;

create or replace function public.get_player_potion_state()
returns jsonb
language plpgsql
stable
security definer
set search_path to ''
as $function$
declare v_uid uuid := auth.uid(); v_save jsonb; v_state jsonb; v_updated timestamptz;
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  select save_data,updated_at into v_save,v_updated from public.game_saves where user_id=v_uid;
  v_state := private.refresh_player_potion_save(v_uid,coalesce(v_save,'{}'::jsonb));
  return jsonb_build_object('potions',v_state->'potions','save_data',v_state,'updated_at',v_updated);
end;
$function$;

create or replace function public.craft_player_potion(p_potion_id text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_save jsonb;
  v_bag jsonb;
  v_potions jsonb;
  v_materials jsonb;
  v_recipe jsonb;
  v_item record;
  v_have integer;
  v_stash integer;
  v_need integer;
  v_take integer;
  v_updated timestamptz := clock_timestamp();
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  v_recipe := case p_potion_id
    when 'luck1' then '[{"id":"d5","qty":2}]'::jsonb
    when 'luck2' then '[{"id":"d7","qty":2},{"id":"d9","qty":1}]'::jsonb
    when 'luck3' then '[{"id":"d11","qty":2},{"id":"d14","qty":1}]'::jsonb
    when 'speed1' then '[{"id":"d7","qty":2}]'::jsonb
    when 'speed2' then '[{"id":"d9","qty":2},{"id":"d8","qty":1}]'::jsonb
    when 'money1' then '[{"id":"d8","qty":2},{"id":"d10","qty":1}]'::jsonb
    when 'money2' then '[{"id":"d11","qty":2},{"id":"d14","qty":1},{"id":"potion:money1","qty":1}]'::jsonb
    when 'angel1' then '[{"id":"d16","qty":2},{"id":"d17","qty":1}]'::jsonb
    when 'angel2' then '[{"id":"potion:angel1","qty":1},{"id":"potion:luck2","qty":10},{"id":"d18","qty":1}]'::jsonb
    when 'angel3' then '[{"id":"potion:angel2","qty":1},{"id":"d29","qty":1},{"id":"d19","qty":1}]'::jsonb
    else null
  end;
  if v_recipe is null then raise exception 'invalid_potion_recipe' using errcode='22023'; end if;

  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;
  if v_heaven_mode is not null then
    if v_charge<=1 then
      delete from private.player_heaven_potion_effects where user_id=v_uid;
    else
      update private.player_heaven_potion_effects set remaining_rolls=v_charge-1,updated_at=v_now where user_id=v_uid;
    end if;
  end if;

  v_bag := coalesce(v_save->'bag','{}'::jsonb);
  v_potions := coalesce(v_save->'potions','{}'::jsonb);
  v_materials := case when jsonb_typeof(v_potions->'materials')='object' then v_potions->'materials' else '{}'::jsonb end;

  for v_item in select * from jsonb_to_recordset(v_recipe) as x(id text,qty integer) loop
    if left(v_item.id,7)='potion:' then
      if right(v_item.id,length(v_item.id)-7) in ('angel1','angel2','angel3') then
        select quantity into v_have from private.player_heaven_potion_inventory
         where user_id=v_uid and potion_id=right(v_item.id,length(v_item.id)-7) for update;
      else
        select quantity into v_have from private.player_potion_inventory
         where user_id=v_uid and potion_id=right(v_item.id,length(v_item.id)-7) for update;
      end if;
      if coalesce(v_have,0)<v_item.qty then raise exception 'potion_material_insufficient' using errcode='22023'; end if;
    else
      v_have := coalesce(nullif(v_materials->>v_item.id,'')::integer,0)
              + coalesce(nullif(v_bag->>v_item.id,'')::integer,0);
      if v_have<v_item.qty then raise exception 'potion_material_insufficient' using errcode='22023'; end if;
    end if;
  end loop;

  for v_item in select * from jsonb_to_recordset(v_recipe) as x(id text,qty integer) loop
    if left(v_item.id,7)='potion:' then
      if right(v_item.id,length(v_item.id)-7) in ('angel1','angel2','angel3') then
        update private.player_heaven_potion_inventory
           set quantity=quantity-v_item.qty,updated_at=v_updated
         where user_id=v_uid and potion_id=right(v_item.id,length(v_item.id)-7);
      else
        update private.player_potion_inventory
           set quantity=quantity-v_item.qty,updated_at=v_updated
         where user_id=v_uid and potion_id=right(v_item.id,length(v_item.id)-7);
      end if;
    else
      v_stash := coalesce(nullif(v_materials->>v_item.id,'')::integer,0);
      v_take := least(v_stash,v_item.qty);
      v_need := v_item.qty-v_take;
      if v_take>0 then
        v_materials := case when v_stash=v_take then v_materials-v_item.id
          else jsonb_set(v_materials,array[v_item.id],to_jsonb(v_stash-v_take),true) end;
      end if;
      if v_need>0 then
        v_have := coalesce(nullif(v_bag->>v_item.id,'')::integer,0)-v_need;
        v_bag := case when v_have<=0 then v_bag-v_item.id
          else jsonb_set(v_bag,array[v_item.id],to_jsonb(v_have),true) end;
      end if;
    end if;
  end loop;

  if p_potion_id in ('angel1','angel2','angel3') then
    perform private.grant_player_heaven_potions(v_uid,p_potion_id,1);
  else
    insert into private.player_potion_inventory(user_id,potion_id,quantity,updated_at)
    values(v_uid,p_potion_id,1,v_updated)
    on conflict(user_id,potion_id) do update
      set quantity=private.player_potion_inventory.quantity+1,updated_at=excluded.updated_at
      where private.player_potion_inventory.quantity<100000;
    if not found then raise exception 'potion_inventory_limit' using errcode='22003'; end if;
  end if;

  v_save := jsonb_set(v_save,'{bag}',v_bag,true);
  v_potions := jsonb_set(v_potions,'{materials}',v_materials,true);
  v_save := jsonb_set(v_save,'{potions}',v_potions,true);
  v_save := private.refresh_player_potion_save(v_uid,v_save);
  v_save := jsonb_set(v_save,'{quest,craft}',to_jsonb(coalesce(nullif(v_save#>>'{quest,craft}','')::integer,0)+1),true);
  update public.game_saves set save_data=v_save,updated_at=v_updated where user_id=v_uid;
  return jsonb_build_object('ok',true,'save_data',v_save,'updated_at',v_updated);
end;
$function$;

create or replace function public.use_player_potion(p_potion_id text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_category text;
  v_expiry timestamptz;
  v_effect private.player_timed_potion_effects%rowtype;
  v_quantity integer;
  v_save jsonb;
  v_updated timestamptz := clock_timestamp();
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;
  v_category := case when p_potion_id in ('luck1','luck2','luck3') then 'luck'
                     when p_potion_id in ('speed1','speed2') then 'speed'
                     when p_potion_id in ('money1','money2') then 'money' end;
  if v_category is null then raise exception 'invalid_timed_potion' using errcode='22023'; end if;

  select quantity into v_quantity from private.player_potion_inventory
   where user_id=v_uid and potion_id=p_potion_id for update;
  if not found or v_quantity<1 then raise exception 'potion_not_owned' using errcode='22023'; end if;
  select * into v_effect from private.player_timed_potion_effects where user_id=v_uid for update;
  if not found then
    insert into private.player_timed_potion_effects(user_id) values(v_uid)
    on conflict(user_id) do nothing;
    select * into v_effect from private.player_timed_potion_effects where user_id=v_uid for update;
  end if;

  if v_category='luck' then
    v_expiry := case when v_effect.luck_potion_id=p_potion_id and v_effect.luck_expires_at>v_updated
      then v_effect.luck_expires_at else v_updated end + interval '5 minutes';
    update private.player_timed_potion_effects set luck_potion_id=p_potion_id,luck_expires_at=v_expiry,updated_at=v_updated where user_id=v_uid;
  elsif v_category='speed' then
    v_expiry := case when v_effect.speed_potion_id=p_potion_id and v_effect.speed_expires_at>v_updated
      then v_effect.speed_expires_at else v_updated end + interval '5 minutes';
    update private.player_timed_potion_effects set speed_potion_id=p_potion_id,speed_expires_at=v_expiry,updated_at=v_updated where user_id=v_uid;
  else
    v_expiry := case when v_effect.money_potion_id=p_potion_id and v_effect.money_expires_at>v_updated
      then v_effect.money_expires_at else v_updated end + interval '5 minutes';
    update private.player_timed_potion_effects set money_potion_id=p_potion_id,money_expires_at=v_expiry,updated_at=v_updated where user_id=v_uid;
  end if;
  update private.player_potion_inventory set quantity=quantity-1,updated_at=v_updated where user_id=v_uid and potion_id=p_potion_id;

  v_save := private.refresh_player_potion_save(v_uid,v_save);
  update public.game_saves set save_data=v_save,updated_at=v_updated where user_id=v_uid;
  return jsonb_build_object('ok',true,'potion_id',p_potion_id,'category',v_category,
    'expires_at',v_expiry,'save_data',v_save,'updated_at',v_updated);
end;
$function$;

create or replace function public.use_heaven_potion(p_potion_id text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_quantity integer;
  v_active_id text;
  v_activation jsonb;
  v_save jsonb;
  v_updated timestamptz := clock_timestamp();
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  if p_potion_id not in ('angel1','angel2','angel3') then raise exception 'invalid_heaven_potion' using errcode='22023'; end if;
  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;
  select quantity into v_quantity from private.player_heaven_potion_inventory
   where user_id=v_uid and potion_id=p_potion_id for update;
  if not found or v_quantity<1 then raise exception 'heaven_potion_not_owned' using errcode='22023'; end if;
  select potion_id into v_active_id from private.player_heaven_potion_effects where user_id=v_uid for update;
  if found and v_active_id<>p_potion_id then raise exception 'heaven_potion_already_active' using errcode='55000'; end if;
  update private.player_heaven_potion_inventory set quantity=quantity-1,updated_at=v_updated
   where user_id=v_uid and potion_id=p_potion_id;
  v_activation := private.activate_player_heaven_potion_effect(v_uid,p_potion_id,1);
  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;
  v_save := private.refresh_player_potion_save(v_uid,v_save);
  update public.game_saves set save_data=v_save,updated_at=v_updated where user_id=v_uid;
  return jsonb_build_object('ok',true,'potion_id',p_potion_id,
    'inventory_count',v_quantity-1,'remaining_rolls',(v_activation->>'remaining_rolls')::integer,
    'save_data',v_save,'updated_at',v_updated);
end;
$function$;

create or replace function public.roll_dice(p_request_id uuid,p_device_id text)
returns jsonb
language plpgsql
volatile
security definer
set search_path to ''
as $function$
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
  v_weather_bonus numeric;
  v_potion_multiplier numeric;
  v_item record;
  v_profile_name text;
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  if p_request_id is null then raise exception 'roll_request_id_required' using errcode='22023'; end if;
  if p_device_id is null or length(p_device_id)<8 or length(p_device_id)>128 then
    raise exception 'device_lock_required' using errcode='42501';
  end if;
  perform 1 from public.account_device_locks
   where user_id=v_uid and device_id=p_device_id
     and heartbeat_at>v_now-interval '45 seconds'
   for update;
  if not found then raise exception 'device_lock_expired' using errcode='42501'; end if;

  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;

  select result into v_existing from private.player_roll_requests
   where user_id=v_uid and request_id=p_request_id;
  if found then return v_existing || jsonb_build_object('duplicate',true); end if;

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

  select coalesce(max(nullif(a.details->>'multiplier','')::numeric),1)
    into v_coin_boost
    from public.admin_actions a
   where a.action_type='coin_boost'
     and a.created_at>v_now-interval '24 hours'
     and nullif(a.details->>'starts_at','')::timestamptz<=v_now
     and nullif(a.details->>'expires_at','')::timestamptz>v_now
     and (a.details->>'scope'='all'
       or (a.details->>'scope'='single' and a.details->>'target_user_id'=v_uid::text));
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
  v_heaven2 := v_heaven_mode in ('angel2','angel3');
  select greatest(coalesce(nullif(v_save->>'rolls','')::bigint,0),coalesce(total_rolls,0))+1
    into v_rolls from public.player_profiles where user_id=v_uid;
  if v_rolls is null then v_rolls:=greatest(0,coalesce(nullif(v_save->>'rolls','')::bigint,0))+1; end if;
  v_tenth := mod(v_rolls,10)=0;
  v_charge_bonus := case when coalesce(nullif(v_save->>'petSkillLuckCharges','')::integer,0)>0
    then greatest(0,coalesce(nullif(v_save->>'petSkillLuckBonus','')::integer,100)) else 0 end;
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
      ) order by e.ordinality),'[]'::jsonb)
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
      )) *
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

  v_auto_sold := not v_auto_collected
    and not (v_weather_key is not null and coalesce((v_save->>'autoDepositWeatherEnabled')::boolean,false)
      and exists(select 1 from jsonb_array_elements_text(coalesce(v_save->'autoDepositDice','[]'::jsonb)) x(id) where x.id=v_dice_id))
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
  insert into private.player_roll_requests(user_id,request_id,result,created_at)
  values(v_uid,p_request_id,v_result,v_now);
  return v_result;
end;
$function$;

revoke all on function private.roll_random_below(bigint) from public,anon,authenticated;
revoke all on function private.roll_weather_minute(bigint) from public,anon,authenticated;
revoke all on function private.pet_weight_skill_multiplier(numeric) from public,anon,authenticated;
revoke all on function private.refresh_player_potion_save(uuid,jsonb) from public,anon,authenticated;
grant usage on schema private to service_role;
grant execute on function private.roll_random_below(bigint) to service_role;
grant execute on function private.roll_weather_minute(bigint) to service_role;
grant execute on function private.pet_weight_skill_multiplier(numeric) to service_role;
grant execute on function private.refresh_player_potion_save(uuid,jsonb) to service_role;

revoke all on function public.get_player_potion_state() from public,anon,authenticated;
revoke all on function public.craft_player_potion(text) from public,anon,authenticated;
revoke all on function public.use_player_potion(text) from public,anon,authenticated;
revoke all on function public.use_heaven_potion(text) from public,anon,authenticated;
revoke all on function public.roll_dice(uuid,text) from public,anon,authenticated;
grant execute on function public.get_player_potion_state() to authenticated;
grant execute on function public.craft_player_potion(text) to authenticated;
grant execute on function public.use_player_potion(text) to authenticated;
grant execute on function public.use_heaven_potion(text) to authenticated;
grant execute on function public.roll_dice(uuid,text) to authenticated;

-- The full-save legacy RPC is no longer an allowed write path. All cloud clients use delta sync.
revoke all on function public.sync_player_game_save(timestamptz,jsonb,jsonb) from public,anon,authenticated;

-- Rebuild the delta save boundary so only preferences may be client-patched. Roll results,
-- inventory, currency, pet ownership, potion inventory/effects and skill charges are server-owned.
create or replace function public.sync_player_game_save_delta(
  p_expected_updated_at timestamptz,
  p_save_patch jsonb,
  p_profile jsonb
)
returns jsonb
language plpgsql
security definer
set search_path to 'public','pg_temp'
as $function$
declare
  v_user_id uuid := auth.uid();
  v_now timestamptz := clock_timestamp();
  v_current_updated_at timestamptz;
  v_current_save jsonb;
  v_next_save jsonb;
  v_saved_data jsonb;
  v_safe_patch jsonb;
  v_safe_potions jsonb;
  v_effective_rolls bigint;
begin
  if v_user_id is null then raise exception 'Authentication required' using errcode='42501'; end if;
  if jsonb_typeof(p_save_patch) is distinct from 'object'
     or jsonb_typeof(p_profile) is distinct from 'object' then
    raise exception 'Invalid save patch' using errcode='22023';
  end if;
  if exists(select 1 from jsonb_object_keys(p_save_patch) k(key) where key not in (
    'dumplingWeatherRewardClaimed','pets','equippedPetUids','petDiscovered','rollHistory',
    'petSkillLuckCharges','petSkillLuckBonus','petSkillDaily','petSkillLogin','petSkillSpeed',
    'name','joined','rolls','bag','bagCapacity','first','rollCounts','lockedDice','gloves',
    'equipped','items','equippedItem','best','coins','currencyVersion','adminGrantApplied',
    'autoSellThreshold','autoDeleteDice','autoSold','autoDepositWeatherEnabled','autoDepositThreshold',
    'autoDepositDice','questDate','quest','dailyQuestCompletions','weatherConvertAt','achievements',
    'achievementRulesVersion','potions','petAutoSellRarities','halloweenUnlocked','dailyShop',
    'giftCoins','purchasedEventEggs','moneyPotionRemainder','moneyPotionRemainder'
  )) then raise exception 'Save patch contains unsupported fields' using errcode='22023'; end if;
  if exists(select 1 from jsonb_object_keys(p_profile) k(key) where key not in (
    'username','unique_dice','rarest_den','pet_income_per_second','achievement_count','achievement_reached_at'
  )) then raise exception 'Profile patch contains unsupported fields' using errcode='22023'; end if;
  if pg_column_size(p_save_patch)>2097152 then raise exception 'Save patch is too large' using errcode='22023'; end if;

  v_safe_patch:=p_save_patch-array[
    'dumplingWeatherRewardClaimed','pets','petDiscovered','potions','petSkillLuckCharges',
    'petSkillLuckBonus','petSkillDaily','petSkillLogin','petSkillSpeed','rolls','bag','first',
    'rollCounts','gloves','items','equippedItem','best','coins','currencyVersion','adminGrantApplied',
    'autoSold','giftCoins','purchasedEventEggs','halloweenUnlocked','moneyPotionRemainder'
  ]::text[];
  if p_save_patch ? 'potions' then
    v_safe_potions:=coalesce(p_save_patch->'potions','{}'::jsonb)
      - array['inventory','materials','active','activeSpeed','activeMoney','angelCharges','angelMode']::text[];
  else
    v_safe_potions:=null;
  end if;

  select save_data,updated_at into v_current_save,v_current_updated_at
    from public.game_saves where user_id=v_user_id for update;

  if not found then
    if p_expected_updated_at is not null then
      return jsonb_build_object('ok',false,'conflict',true,'updated_at',null);
    end if;
    -- New cloud accounts begin with a clean server-issued baseline. Local snapshots
    -- cannot bootstrap dice, coins, pets, equipment, potion inventory or roll counts.
    v_next_save:=jsonb_build_object(
      'bag','{}'::jsonb,'rolls',0,'coins',0,'first','{}'::jsonb,'rollCounts','{}'::jsonb,
      'best','{}'::jsonb,'gloves',jsonb_build_object('g0',1),'equipped','g0',
      'pets','[]'::jsonb,'equippedPetUids','[]'::jsonb,'petSkillLuckCharges',0,
      'petSkillLuckBonus',0,'petSkillDaily',jsonb_build_object('date',(v_now at time zone 'Asia/Taipei')::date,'s4',0,'s5',0),
      'potions',jsonb_build_object('inventory','{}'::jsonb,'materials','{}'::jsonb,
        'active',jsonb_build_object('type','','expiresAt',0),
        'activeSpeed',jsonb_build_object('type','','expiresAt',0),
        'activeMoney',jsonb_build_object('type','','expiresAt',0),'angelCharges',0,'angelMode',''),
      'bagCapacity',35
    ) || (v_safe_patch-array['equipped','equippedPetUids']::text[]);
    if v_safe_potions is not null then
      v_next_save:=jsonb_set(v_next_save,'{potions}',coalesce(v_next_save->'potions','{}'::jsonb)||v_safe_potions,true);
    end if;
    insert into private.player_roll_authority(user_id,legacy_bootstrap)
    values(v_user_id,true) on conflict(user_id) do nothing;
    insert into public.game_saves(user_id,save_data,updated_at) values(v_user_id,v_next_save,v_now)
    on conflict(user_id) do nothing returning save_data,updated_at into v_saved_data,v_current_updated_at;
    if not found then
      select updated_at into v_current_updated_at from public.game_saves where user_id=v_user_id;
      return jsonb_build_object('ok',false,'conflict',true,'updated_at',v_current_updated_at);
    end if;
  else
    if p_expected_updated_at is null or v_current_updated_at is distinct from p_expected_updated_at then
      return jsonb_build_object('ok',false,'conflict',true,'updated_at',v_current_updated_at);
    end if;
    v_next_save:=coalesce(v_current_save,'{}'::jsonb)||v_safe_patch;
    if v_safe_potions is not null then
      v_next_save:=jsonb_set(v_next_save,'{potions}',
        coalesce(v_current_save->'potions','{}'::jsonb)||v_safe_potions,true);
    end if;
    if v_safe_patch ? 'equipped' and coalesce((v_current_save->'gloves'->>(v_safe_patch->>'equipped'))::integer,0)<=0 then
      v_next_save:=jsonb_set(v_next_save,'{equipped}',coalesce(v_current_save->'equipped','"g0"'::jsonb),true);
    end if;
    if v_safe_patch ? 'equippedPetUids' and (
      jsonb_typeof(v_safe_patch->'equippedPetUids') is distinct from 'array'
      or jsonb_array_length(v_safe_patch->'equippedPetUids')>3
      or exists(
        select 1 from jsonb_array_elements_text(v_safe_patch->'equippedPetUids') requested(uid)
        where not exists(select 1 from jsonb_array_elements(coalesce(v_current_save->'pets','[]'::jsonb)) owned(pet)
          where pet->>'uid'=requested.uid)
      )
    ) then
      v_next_save:=jsonb_set(v_next_save,'{equippedPetUids}',coalesce(v_current_save->'equippedPetUids','[]'::jsonb),true);
    end if;
  end if;

  v_effective_rolls:=greatest(
    coalesce(nullif(v_next_save->>'rolls','')::bigint,0),
    coalesce((select total_rolls from public.player_profiles where user_id=v_user_id),0)
  );
  v_next_save:=jsonb_set(v_next_save,'{rolls}',to_jsonb(v_effective_rolls),true);
  update public.game_saves set save_data=v_next_save,updated_at=v_now
   where user_id=v_user_id and (v_current_updated_at is null or updated_at=v_current_updated_at)
  returning save_data,updated_at into v_saved_data,v_current_updated_at;
  if not found then return jsonb_build_object('ok',false,'conflict',true,'updated_at',null); end if;

  insert into public.player_profiles(user_id,username,total_rolls,unique_dice,rarest_den,coins,
    pet_income_per_second,achievement_count,achievement_reached_at,last_seen,updated_at)
  values(v_user_id,coalesce(nullif(v_saved_data->>'name',''),'旅人'),v_effective_rolls,
    (select count(*)::integer from jsonb_object_keys(coalesce(v_saved_data->'first','{}'::jsonb))),
    coalesce(nullif(v_saved_data->'best'->>'den','')::bigint,0),
    greatest(0,coalesce(nullif(v_saved_data->>'coins','')::bigint,0)),
    greatest(0,coalesce(nullif(p_profile->>'pet_income_per_second','')::bigint,0)),
    greatest(0,coalesce(nullif(p_profile->>'achievement_count','')::integer,0)),
    nullif(p_profile->>'achievement_reached_at','')::timestamptz,v_now,v_now)
  on conflict(user_id) do update set
    username=excluded.username,total_rolls=greatest(public.player_profiles.total_rolls,excluded.total_rolls),
    unique_dice=excluded.unique_dice,rarest_den=greatest(public.player_profiles.rarest_den,excluded.rarest_den),
    coins=excluded.coins,pet_income_per_second=excluded.pet_income_per_second,
    achievement_count=excluded.achievement_count,achievement_reached_at=excluded.achievement_reached_at,
    last_seen=excluded.last_seen,updated_at=excluded.updated_at;

  return jsonb_build_object('ok',true,'conflict',false,'updated_at',v_current_updated_at,'total_rolls',v_effective_rolls);
end;
$function$;

revoke all on function public.sync_player_game_save_delta(timestamptz,jsonb,jsonb) from public,anon;
grant execute on function public.sync_player_game_save_delta(timestamptz,jsonb,jsonb) to authenticated;

comment on function public.roll_dice(uuid,text) is
  'T-0006 atomic server-authoritative CSPRNG roll. Result, inventory, counters, potion/skill consumption and rarest guild scoring commit together.';
comment on table private.player_roll_requests is
  'T-0006 idempotency ledger: one authoritative result per user/request UUID.';
 then (gs.save_data #>> '{potions,activeSpeed,expiresAt}')::numeric else 0 end > extract(epoch from clock_timestamp())*1000
            then gs.save_data #>> '{potions,activeSpeed,type}' end,
       case when gs.save_data #>> '{potions,activeSpeed,type}' in ('speed1','speed2')
                  and coalesce(nullif(gs.save_data #>> '{potions,activeSpeed,expiresAt}','')::numeric,0) > extract(epoch from clock_timestamp())*1000
            then to_timestamp((gs.save_data #>> '{potions,activeSpeed,expiresAt}')::numeric/1000) end,
       case when gs.save_data #>> '{potions,activeMoney,type}' in ('money1','money2')
                  and coalesce(nullif(gs.save_data #>> '{potions,activeMoney,expiresAt}','')::numeric,0) > extract(epoch from clock_timestamp())*1000
            then gs.save_data #>> '{potions,activeMoney,type}' end,
       case when gs.save_data #>> '{potions,activeMoney,type}' in ('money1','money2')
                  and coalesce(nullif(gs.save_data #>> '{potions,activeMoney,expiresAt}','')::numeric,0) > extract(epoch from clock_timestamp())*1000
            then to_timestamp((gs.save_data #>> '{potions,activeMoney,expiresAt}')::numeric/1000) end
  from public.game_saves gs
on conflict(user_id) do nothing;

create table if not exists private.player_roll_requests (
  user_id uuid not null references auth.users(id) on delete cascade,
  request_id uuid not null,
  result jsonb not null,
  created_at timestamptz not null default clock_timestamp(),
  primary key(user_id,request_id)
);
alter table private.player_roll_requests enable row level security;
revoke all on table private.player_roll_requests from public,anon,authenticated;

create or replace function private.roll_random_below(p_upper bigint)
returns bigint
language plpgsql
volatile
security definer
set search_path to ''
as $function$
declare
  v_bytes bytea;
  v_value bigint;
  v_limit numeric;
  v_i integer;
begin
  if p_upper is null or p_upper <= 0 then
    raise exception 'invalid_random_range' using errcode='22023';
  end if;
  v_limit := floor(72057594037927936::numeric / p_upper) * p_upper;
  loop
    v_bytes := extensions.gen_random_bytes(7);
    v_value := 0;
    for v_i in 0..6 loop
      v_value := v_value * 256 + get_byte(v_bytes,v_i);
    end loop;
    if v_value::numeric < v_limit then
      return mod(v_value,p_upper);
    end if;
  end loop;
end;
$function$;

create or replace function private.roll_weather_minute(p_minute bigint)
returns numeric
language plpgsql
immutable
set search_path to ''
as $function$
declare
  v_x bigint;
begin
  v_x := mod(p_minute,4294967296)::bigint # 2654435769;
  v_x := mod(((v_x # (v_x >> 16))::numeric * 569420461),4294967296)::bigint;
  v_x := mod(((v_x # (v_x >> 15))::numeric * 1935289751),4294967296)::bigint;
  v_x := (v_x # (v_x >> 15));
  return v_x::numeric / 4294967296::numeric;
end;
$function$;

create or replace function private.pet_weight_skill_multiplier(p_kg numeric)
returns numeric
language sql
immutable
set search_path to ''
as $function$
  select case
    when coalesce(p_kg,1)<100 then 1
    when p_kg<=200 then 1.2
    when p_kg<=500 then 1.5
    when p_kg<=1000 then 1.8
    when p_kg<=2000 then 2
    when p_kg<=5000 then 2.5
    when p_kg<=10000 then 2.8
    when p_kg<=40000 then 3
    when p_kg<=100000 then 3.5
    when p_kg<=500000 then 3.8
    when p_kg<=3000000 then 4
    else 4.5
  end;
$function$;

create or replace function private.refresh_player_potion_save(p_user_id uuid,p_save jsonb)
returns jsonb
language plpgsql
volatile
security definer
set search_path to ''
as $function$
declare
  v_potions jsonb := coalesce(p_save->'potions','{}'::jsonb);
  v_inventory jsonb := '{}'::jsonb;
  v_effect private.player_timed_potion_effects%rowtype;
  v_heaven private.player_heaven_potion_effects%rowtype;
  v_item record;
begin
  for v_item in
    select potion_id,quantity from private.player_potion_inventory where user_id=p_user_id
    union all
    select potion_id,quantity from private.player_heaven_potion_inventory where user_id=p_user_id
  loop
    v_inventory := jsonb_set(v_inventory,array[v_item.potion_id],to_jsonb(v_item.quantity),true);
  end loop;
  select * into v_effect from private.player_timed_potion_effects where user_id=p_user_id;
  select * into v_heaven from private.player_heaven_potion_effects where user_id=p_user_id;

  v_potions := jsonb_set(v_potions,'{inventory}',v_inventory,true);
  v_potions := jsonb_set(v_potions,'{active}',jsonb_build_object(
    'type',case when v_effect.luck_expires_at>clock_timestamp() then v_effect.luck_potion_id else '' end,
    'expiresAt',case when v_effect.luck_expires_at>clock_timestamp() then floor(extract(epoch from v_effect.luck_expires_at)*1000) else 0 end
  ),true);
  v_potions := jsonb_set(v_potions,'{activeSpeed}',jsonb_build_object(
    'type',case when v_effect.speed_expires_at>clock_timestamp() then v_effect.speed_potion_id else '' end,
    'expiresAt',case when v_effect.speed_expires_at>clock_timestamp() then floor(extract(epoch from v_effect.speed_expires_at)*1000) else 0 end
  ),true);
  v_potions := jsonb_set(v_potions,'{activeMoney}',jsonb_build_object(
    'type',case when v_effect.money_expires_at>clock_timestamp() then v_effect.money_potion_id else '' end,
    'expiresAt',case when v_effect.money_expires_at>clock_timestamp() then floor(extract(epoch from v_effect.money_expires_at)*1000) else 0 end
  ),true);
  v_potions := jsonb_set(v_potions,'{angelCharges}',to_jsonb(coalesce(v_heaven.remaining_rolls,0)),true);
  v_potions := jsonb_set(v_potions,'{angelMode}',to_jsonb(coalesce(v_heaven.potion_id,'')),true);
  return jsonb_set(coalesce(p_save,'{}'::jsonb),'{potions}',v_potions,true);
end;
$function$;

create or replace function public.get_player_potion_state()
returns jsonb
language plpgsql
stable
security definer
set search_path to ''
as $function$
declare v_uid uuid := auth.uid(); v_save jsonb; v_state jsonb; v_updated timestamptz;
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  select save_data,updated_at into v_save,v_updated from public.game_saves where user_id=v_uid;
  v_state := private.refresh_player_potion_save(v_uid,coalesce(v_save,'{}'::jsonb));
  return jsonb_build_object('potions',v_state->'potions','save_data',v_state,'updated_at',v_updated);
end;
$function$;

create or replace function public.craft_player_potion(p_potion_id text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_save jsonb;
  v_bag jsonb;
  v_potions jsonb;
  v_materials jsonb;
  v_recipe jsonb;
  v_item record;
  v_have integer;
  v_stash integer;
  v_need integer;
  v_take integer;
  v_updated timestamptz := clock_timestamp();
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  v_recipe := case p_potion_id
    when 'luck1' then '[{"id":"d5","qty":2}]'::jsonb
    when 'luck2' then '[{"id":"d7","qty":2},{"id":"d9","qty":1}]'::jsonb
    when 'luck3' then '[{"id":"d11","qty":2},{"id":"d14","qty":1}]'::jsonb
    when 'speed1' then '[{"id":"d7","qty":2}]'::jsonb
    when 'speed2' then '[{"id":"d9","qty":2},{"id":"d8","qty":1}]'::jsonb
    when 'money1' then '[{"id":"d8","qty":2},{"id":"d10","qty":1}]'::jsonb
    when 'money2' then '[{"id":"d11","qty":2},{"id":"d14","qty":1},{"id":"potion:money1","qty":1}]'::jsonb
    when 'angel1' then '[{"id":"d16","qty":2},{"id":"d17","qty":1}]'::jsonb
    when 'angel2' then '[{"id":"potion:angel1","qty":1},{"id":"potion:luck2","qty":10},{"id":"d18","qty":1}]'::jsonb
    when 'angel3' then '[{"id":"potion:angel2","qty":1},{"id":"d29","qty":1},{"id":"d19","qty":1}]'::jsonb
    else null
  end;
  if v_recipe is null then raise exception 'invalid_potion_recipe' using errcode='22023'; end if;

  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;
  if v_heaven_mode is not null then
    if v_charge<=1 then
      delete from private.player_heaven_potion_effects where user_id=v_uid;
    else
      update private.player_heaven_potion_effects set remaining_rolls=v_charge-1,updated_at=v_now where user_id=v_uid;
    end if;
  end if;

  v_bag := coalesce(v_save->'bag','{}'::jsonb);
  v_potions := coalesce(v_save->'potions','{}'::jsonb);
  v_materials := case when jsonb_typeof(v_potions->'materials')='object' then v_potions->'materials' else '{}'::jsonb end;

  for v_item in select * from jsonb_to_recordset(v_recipe) as x(id text,qty integer) loop
    if left(v_item.id,7)='potion:' then
      if right(v_item.id,length(v_item.id)-7) in ('angel1','angel2','angel3') then
        select quantity into v_have from private.player_heaven_potion_inventory
         where user_id=v_uid and potion_id=right(v_item.id,length(v_item.id)-7) for update;
      else
        select quantity into v_have from private.player_potion_inventory
         where user_id=v_uid and potion_id=right(v_item.id,length(v_item.id)-7) for update;
      end if;
      if coalesce(v_have,0)<v_item.qty then raise exception 'potion_material_insufficient' using errcode='22023'; end if;
    else
      v_have := coalesce(nullif(v_materials->>v_item.id,'')::integer,0)
              + coalesce(nullif(v_bag->>v_item.id,'')::integer,0);
      if v_have<v_item.qty then raise exception 'potion_material_insufficient' using errcode='22023'; end if;
    end if;
  end loop;

  for v_item in select * from jsonb_to_recordset(v_recipe) as x(id text,qty integer) loop
    if left(v_item.id,7)='potion:' then
      if right(v_item.id,length(v_item.id)-7) in ('angel1','angel2','angel3') then
        update private.player_heaven_potion_inventory
           set quantity=quantity-v_item.qty,updated_at=v_updated
         where user_id=v_uid and potion_id=right(v_item.id,length(v_item.id)-7);
      else
        update private.player_potion_inventory
           set quantity=quantity-v_item.qty,updated_at=v_updated
         where user_id=v_uid and potion_id=right(v_item.id,length(v_item.id)-7);
      end if;
    else
      v_stash := coalesce(nullif(v_materials->>v_item.id,'')::integer,0);
      v_take := least(v_stash,v_item.qty);
      v_need := v_item.qty-v_take;
      if v_take>0 then
        v_materials := case when v_stash=v_take then v_materials-v_item.id
          else jsonb_set(v_materials,array[v_item.id],to_jsonb(v_stash-v_take),true) end;
      end if;
      if v_need>0 then
        v_have := coalesce(nullif(v_bag->>v_item.id,'')::integer,0)-v_need;
        v_bag := case when v_have<=0 then v_bag-v_item.id
          else jsonb_set(v_bag,array[v_item.id],to_jsonb(v_have),true) end;
      end if;
    end if;
  end loop;

  if p_potion_id in ('angel1','angel2','angel3') then
    perform private.grant_player_heaven_potions(v_uid,p_potion_id,1);
  else
    insert into private.player_potion_inventory(user_id,potion_id,quantity,updated_at)
    values(v_uid,p_potion_id,1,v_updated)
    on conflict(user_id,potion_id) do update
      set quantity=private.player_potion_inventory.quantity+1,updated_at=excluded.updated_at
      where private.player_potion_inventory.quantity<100000;
    if not found then raise exception 'potion_inventory_limit' using errcode='22003'; end if;
  end if;

  v_save := jsonb_set(v_save,'{bag}',v_bag,true);
  v_potions := jsonb_set(v_potions,'{materials}',v_materials,true);
  v_save := jsonb_set(v_save,'{potions}',v_potions,true);
  v_save := private.refresh_player_potion_save(v_uid,v_save);
  v_save := jsonb_set(v_save,'{quest,craft}',to_jsonb(coalesce(nullif(v_save#>>'{quest,craft}','')::integer,0)+1),true);
  update public.game_saves set save_data=v_save,updated_at=v_updated where user_id=v_uid;
  return jsonb_build_object('ok',true,'save_data',v_save,'updated_at',v_updated);
end;
$function$;

create or replace function public.use_player_potion(p_potion_id text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_category text;
  v_expiry timestamptz;
  v_effect private.player_timed_potion_effects%rowtype;
  v_quantity integer;
  v_save jsonb;
  v_updated timestamptz := clock_timestamp();
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;
  v_category := case when p_potion_id in ('luck1','luck2','luck3') then 'luck'
                     when p_potion_id in ('speed1','speed2') then 'speed'
                     when p_potion_id in ('money1','money2') then 'money' end;
  if v_category is null then raise exception 'invalid_timed_potion' using errcode='22023'; end if;

  select quantity into v_quantity from private.player_potion_inventory
   where user_id=v_uid and potion_id=p_potion_id for update;
  if not found or v_quantity<1 then raise exception 'potion_not_owned' using errcode='22023'; end if;
  select * into v_effect from private.player_timed_potion_effects where user_id=v_uid for update;
  if not found then
    insert into private.player_timed_potion_effects(user_id) values(v_uid)
    on conflict(user_id) do nothing;
    select * into v_effect from private.player_timed_potion_effects where user_id=v_uid for update;
  end if;

  if v_category='luck' then
    v_expiry := case when v_effect.luck_potion_id=p_potion_id and v_effect.luck_expires_at>v_updated
      then v_effect.luck_expires_at else v_updated end + interval '5 minutes';
    update private.player_timed_potion_effects set luck_potion_id=p_potion_id,luck_expires_at=v_expiry,updated_at=v_updated where user_id=v_uid;
  elsif v_category='speed' then
    v_expiry := case when v_effect.speed_potion_id=p_potion_id and v_effect.speed_expires_at>v_updated
      then v_effect.speed_expires_at else v_updated end + interval '5 minutes';
    update private.player_timed_potion_effects set speed_potion_id=p_potion_id,speed_expires_at=v_expiry,updated_at=v_updated where user_id=v_uid;
  else
    v_expiry := case when v_effect.money_potion_id=p_potion_id and v_effect.money_expires_at>v_updated
      then v_effect.money_expires_at else v_updated end + interval '5 minutes';
    update private.player_timed_potion_effects set money_potion_id=p_potion_id,money_expires_at=v_expiry,updated_at=v_updated where user_id=v_uid;
  end if;
  update private.player_potion_inventory set quantity=quantity-1,updated_at=v_updated where user_id=v_uid and potion_id=p_potion_id;

  v_save := private.refresh_player_potion_save(v_uid,v_save);
  update public.game_saves set save_data=v_save,updated_at=v_updated where user_id=v_uid;
  return jsonb_build_object('ok',true,'potion_id',p_potion_id,'category',v_category,
    'expires_at',v_expiry,'save_data',v_save,'updated_at',v_updated);
end;
$function$;

create or replace function public.use_heaven_potion(p_potion_id text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_quantity integer;
  v_active_id text;
  v_activation jsonb;
  v_save jsonb;
  v_updated timestamptz := clock_timestamp();
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  if p_potion_id not in ('angel1','angel2','angel3') then raise exception 'invalid_heaven_potion' using errcode='22023'; end if;
  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;
  select quantity into v_quantity from private.player_heaven_potion_inventory
   where user_id=v_uid and potion_id=p_potion_id for update;
  if not found or v_quantity<1 then raise exception 'heaven_potion_not_owned' using errcode='22023'; end if;
  select potion_id into v_active_id from private.player_heaven_potion_effects where user_id=v_uid for update;
  if found and v_active_id<>p_potion_id then raise exception 'heaven_potion_already_active' using errcode='55000'; end if;
  update private.player_heaven_potion_inventory set quantity=quantity-1,updated_at=v_updated
   where user_id=v_uid and potion_id=p_potion_id;
  v_activation := private.activate_player_heaven_potion_effect(v_uid,p_potion_id,1);
  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;
  v_save := private.refresh_player_potion_save(v_uid,v_save);
  update public.game_saves set save_data=v_save,updated_at=v_updated where user_id=v_uid;
  return jsonb_build_object('ok',true,'potion_id',p_potion_id,
    'inventory_count',v_quantity-1,'remaining_rolls',(v_activation->>'remaining_rolls')::integer,
    'save_data',v_save,'updated_at',v_updated);
end;
$function$;

create or replace function public.roll_dice(p_request_id uuid,p_device_id text)
returns jsonb
language plpgsql
volatile
security definer
set search_path to ''
as $function$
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
  v_weather_bonus numeric;
  v_potion_multiplier numeric;
  v_item record;
  v_profile_name text;
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  if p_request_id is null then raise exception 'roll_request_id_required' using errcode='22023'; end if;
  if p_device_id is null or length(p_device_id)<8 or length(p_device_id)>128 then
    raise exception 'device_lock_required' using errcode='42501';
  end if;
  perform 1 from public.account_device_locks
   where user_id=v_uid and device_id=p_device_id
     and heartbeat_at>v_now-interval '45 seconds'
   for update;
  if not found then raise exception 'device_lock_expired' using errcode='42501'; end if;

  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;

  select result into v_existing from private.player_roll_requests
   where user_id=v_uid and request_id=p_request_id;
  if found then return v_existing || jsonb_build_object('duplicate',true); end if;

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

  select coalesce(max(nullif(a.details->>'multiplier','')::numeric),1)
    into v_coin_boost
    from public.admin_actions a
   where a.action_type='coin_boost'
     and a.created_at>v_now-interval '24 hours'
     and nullif(a.details->>'starts_at','')::timestamptz<=v_now
     and nullif(a.details->>'expires_at','')::timestamptz>v_now
     and (a.details->>'scope'='all'
       or (a.details->>'scope'='single' and a.details->>'target_user_id'=v_uid::text));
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
  v_heaven2 := v_heaven_mode in ('angel2','angel3');
  select greatest(coalesce(nullif(v_save->>'rolls','')::bigint,0),coalesce(total_rolls,0))+1
    into v_rolls from public.player_profiles where user_id=v_uid;
  if v_rolls is null then v_rolls:=greatest(0,coalesce(nullif(v_save->>'rolls','')::bigint,0))+1; end if;
  v_tenth := mod(v_rolls,10)=0;
  v_charge_bonus := case when coalesce(nullif(v_save->>'petSkillLuckCharges','')::integer,0)>0
    then greatest(0,coalesce(nullif(v_save->>'petSkillLuckBonus','')::integer,100)) else 0 end;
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
      ) order by e.ordinality),'[]'::jsonb)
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
      )) *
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

  v_auto_sold := not v_auto_collected
    and not (v_weather_key is not null and coalesce((v_save->>'autoDepositWeatherEnabled')::boolean,false)
      and exists(select 1 from jsonb_array_elements_text(coalesce(v_save->'autoDepositDice','[]'::jsonb)) x(id) where x.id=v_dice_id))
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
  insert into private.player_roll_requests(user_id,request_id,result,created_at)
  values(v_uid,p_request_id,v_result,v_now);
  return v_result;
end;
$function$;

revoke all on function private.roll_random_below(bigint) from public,anon,authenticated;
revoke all on function private.roll_weather_minute(bigint) from public,anon,authenticated;
revoke all on function private.pet_weight_skill_multiplier(numeric) from public,anon,authenticated;
revoke all on function private.refresh_player_potion_save(uuid,jsonb) from public,anon,authenticated;
grant usage on schema private to service_role;
grant execute on function private.roll_random_below(bigint) to service_role;
grant execute on function private.roll_weather_minute(bigint) to service_role;
grant execute on function private.pet_weight_skill_multiplier(numeric) to service_role;
grant execute on function private.refresh_player_potion_save(uuid,jsonb) to service_role;

revoke all on function public.get_player_potion_state() from public,anon,authenticated;
revoke all on function public.craft_player_potion(text) from public,anon,authenticated;
revoke all on function public.use_player_potion(text) from public,anon,authenticated;
revoke all on function public.use_heaven_potion(text) from public,anon,authenticated;
revoke all on function public.roll_dice(uuid,text) from public,anon,authenticated;
grant execute on function public.get_player_potion_state() to authenticated;
grant execute on function public.craft_player_potion(text) to authenticated;
grant execute on function public.use_player_potion(text) to authenticated;
grant execute on function public.use_heaven_potion(text) to authenticated;
grant execute on function public.roll_dice(uuid,text) to authenticated;

-- The full-save legacy RPC is no longer an allowed write path. All cloud clients use delta sync.
revoke all on function public.sync_player_game_save(timestamptz,jsonb,jsonb) from public,anon,authenticated;

-- Rebuild the delta save boundary so only preferences may be client-patched. Roll results,
-- inventory, currency, pet ownership, potion inventory/effects and skill charges are server-owned.
create or replace function public.sync_player_game_save_delta(
  p_expected_updated_at timestamptz,
  p_save_patch jsonb,
  p_profile jsonb
)
returns jsonb
language plpgsql
security definer
set search_path to 'public','pg_temp'
as $function$
declare
  v_user_id uuid := auth.uid();
  v_now timestamptz := clock_timestamp();
  v_current_updated_at timestamptz;
  v_current_save jsonb;
  v_next_save jsonb;
  v_saved_data jsonb;
  v_safe_patch jsonb;
  v_safe_potions jsonb;
  v_effective_rolls bigint;
begin
  if v_user_id is null then raise exception 'Authentication required' using errcode='42501'; end if;
  if jsonb_typeof(p_save_patch) is distinct from 'object'
     or jsonb_typeof(p_profile) is distinct from 'object' then
    raise exception 'Invalid save patch' using errcode='22023';
  end if;
  if exists(select 1 from jsonb_object_keys(p_save_patch) k(key) where key not in (
    'dumplingWeatherRewardClaimed','pets','equippedPetUids','petDiscovered','rollHistory',
    'petSkillLuckCharges','petSkillLuckBonus','petSkillDaily','petSkillLogin','petSkillSpeed',
    'name','joined','rolls','bag','bagCapacity','first','rollCounts','lockedDice','gloves',
    'equipped','items','equippedItem','best','coins','currencyVersion','adminGrantApplied',
    'autoSellThreshold','autoDeleteDice','autoSold','autoDepositWeatherEnabled','autoDepositThreshold',
    'autoDepositDice','questDate','quest','dailyQuestCompletions','weatherConvertAt','achievements',
    'achievementRulesVersion','potions','petAutoSellRarities','halloweenUnlocked','dailyShop',
    'giftCoins','purchasedEventEggs','moneyPotionRemainder','moneyPotionRemainder'
  )) then raise exception 'Save patch contains unsupported fields' using errcode='22023'; end if;
  if exists(select 1 from jsonb_object_keys(p_profile) k(key) where key not in (
    'username','unique_dice','rarest_den','pet_income_per_second','achievement_count','achievement_reached_at'
  )) then raise exception 'Profile patch contains unsupported fields' using errcode='22023'; end if;
  if pg_column_size(p_save_patch)>2097152 then raise exception 'Save patch is too large' using errcode='22023'; end if;

  v_safe_patch:=p_save_patch-array[
    'dumplingWeatherRewardClaimed','pets','petDiscovered','potions','petSkillLuckCharges',
    'petSkillLuckBonus','petSkillDaily','petSkillLogin','petSkillSpeed','rolls','bag','first',
    'rollCounts','gloves','items','equippedItem','best','coins','currencyVersion','adminGrantApplied',
    'autoSold','giftCoins','purchasedEventEggs','halloweenUnlocked','moneyPotionRemainder'
  ]::text[];
  if p_save_patch ? 'potions' then
    v_safe_potions:=coalesce(p_save_patch->'potions','{}'::jsonb)
      - array['inventory','materials','active','activeSpeed','activeMoney','angelCharges','angelMode']::text[];
  else
    v_safe_potions:=null;
  end if;

  select save_data,updated_at into v_current_save,v_current_updated_at
    from public.game_saves where user_id=v_user_id for update;

  if not found then
    if p_expected_updated_at is not null then
      return jsonb_build_object('ok',false,'conflict',true,'updated_at',null);
    end if;
    -- New cloud accounts begin with a clean server-issued baseline. Local snapshots
    -- cannot bootstrap dice, coins, pets, equipment, potion inventory or roll counts.
    v_next_save:=jsonb_build_object(
      'bag','{}'::jsonb,'rolls',0,'coins',0,'first','{}'::jsonb,'rollCounts','{}'::jsonb,
      'best','{}'::jsonb,'gloves',jsonb_build_object('g0',1),'equipped','g0',
      'pets','[]'::jsonb,'equippedPetUids','[]'::jsonb,'petSkillLuckCharges',0,
      'petSkillLuckBonus',0,'petSkillDaily',jsonb_build_object('date',(v_now at time zone 'Asia/Taipei')::date,'s4',0,'s5',0),
      'potions',jsonb_build_object('inventory','{}'::jsonb,'materials','{}'::jsonb,
        'active',jsonb_build_object('type','','expiresAt',0),
        'activeSpeed',jsonb_build_object('type','','expiresAt',0),
        'activeMoney',jsonb_build_object('type','','expiresAt',0),'angelCharges',0,'angelMode',''),
      'bagCapacity',35
    ) || (v_safe_patch-array['equipped','equippedPetUids']::text[]);
    if v_safe_potions is not null then
      v_next_save:=jsonb_set(v_next_save,'{potions}',coalesce(v_next_save->'potions','{}'::jsonb)||v_safe_potions,true);
    end if;
    insert into private.player_roll_authority(user_id,legacy_bootstrap)
    values(v_user_id,true) on conflict(user_id) do nothing;
    insert into public.game_saves(user_id,save_data,updated_at) values(v_user_id,v_next_save,v_now)
    on conflict(user_id) do nothing returning save_data,updated_at into v_saved_data,v_current_updated_at;
    if not found then
      select updated_at into v_current_updated_at from public.game_saves where user_id=v_user_id;
      return jsonb_build_object('ok',false,'conflict',true,'updated_at',v_current_updated_at);
    end if;
  else
    if p_expected_updated_at is null or v_current_updated_at is distinct from p_expected_updated_at then
      return jsonb_build_object('ok',false,'conflict',true,'updated_at',v_current_updated_at);
    end if;
    v_next_save:=coalesce(v_current_save,'{}'::jsonb)||v_safe_patch;
    if v_safe_potions is not null then
      v_next_save:=jsonb_set(v_next_save,'{potions}',
        coalesce(v_current_save->'potions','{}'::jsonb)||v_safe_potions,true);
    end if;
    if v_safe_patch ? 'equipped' and coalesce((v_current_save->'gloves'->>(v_safe_patch->>'equipped'))::integer,0)<=0 then
      v_next_save:=jsonb_set(v_next_save,'{equipped}',coalesce(v_current_save->'equipped','"g0"'::jsonb),true);
    end if;
    if v_safe_patch ? 'equippedPetUids' and (
      jsonb_typeof(v_safe_patch->'equippedPetUids') is distinct from 'array'
      or jsonb_array_length(v_safe_patch->'equippedPetUids')>3
      or exists(
        select 1 from jsonb_array_elements_text(v_safe_patch->'equippedPetUids') requested(uid)
        where not exists(select 1 from jsonb_array_elements(coalesce(v_current_save->'pets','[]'::jsonb)) owned(pet)
          where pet->>'uid'=requested.uid)
      )
    ) then
      v_next_save:=jsonb_set(v_next_save,'{equippedPetUids}',coalesce(v_current_save->'equippedPetUids','[]'::jsonb),true);
    end if;
  end if;

  v_effective_rolls:=greatest(
    coalesce(nullif(v_next_save->>'rolls','')::bigint,0),
    coalesce((select total_rolls from public.player_profiles where user_id=v_user_id),0)
  );
  v_next_save:=jsonb_set(v_next_save,'{rolls}',to_jsonb(v_effective_rolls),true);
  update public.game_saves set save_data=v_next_save,updated_at=v_now
   where user_id=v_user_id and (v_current_updated_at is null or updated_at=v_current_updated_at)
  returning save_data,updated_at into v_saved_data,v_current_updated_at;
  if not found then return jsonb_build_object('ok',false,'conflict',true,'updated_at',null); end if;

  insert into public.player_profiles(user_id,username,total_rolls,unique_dice,rarest_den,coins,
    pet_income_per_second,achievement_count,achievement_reached_at,last_seen,updated_at)
  values(v_user_id,coalesce(nullif(v_saved_data->>'name',''),'旅人'),v_effective_rolls,
    (select count(*)::integer from jsonb_object_keys(coalesce(v_saved_data->'first','{}'::jsonb))),
    coalesce(nullif(v_saved_data->'best'->>'den','')::bigint,0),
    greatest(0,coalesce(nullif(v_saved_data->>'coins','')::bigint,0)),
    greatest(0,coalesce(nullif(p_profile->>'pet_income_per_second','')::bigint,0)),
    greatest(0,coalesce(nullif(p_profile->>'achievement_count','')::integer,0)),
    nullif(p_profile->>'achievement_reached_at','')::timestamptz,v_now,v_now)
  on conflict(user_id) do update set
    username=excluded.username,total_rolls=greatest(public.player_profiles.total_rolls,excluded.total_rolls),
    unique_dice=excluded.unique_dice,rarest_den=greatest(public.player_profiles.rarest_den,excluded.rarest_den),
    coins=excluded.coins,pet_income_per_second=excluded.pet_income_per_second,
    achievement_count=excluded.achievement_count,achievement_reached_at=excluded.achievement_reached_at,
    last_seen=excluded.last_seen,updated_at=excluded.updated_at;

  return jsonb_build_object('ok',true,'conflict',false,'updated_at',v_current_updated_at,'total_rolls',v_effective_rolls);
end;
$function$;

revoke all on function public.sync_player_game_save_delta(timestamptz,jsonb,jsonb) from public,anon;
grant execute on function public.sync_player_game_save_delta(timestamptz,jsonb,jsonb) to authenticated;

comment on function public.roll_dice(uuid,text) is
  'T-0006 atomic server-authoritative CSPRNG roll. Result, inventory, counters, potion/skill consumption and rarest guild scoring commit together.';
comment on table private.player_roll_requests is
  'T-0006 idempotency ledger: one authoritative result per user/request UUID.';
 then (gs.save_data #>> '{potions,active,expiresAt}')::numeric else 0 end > extract(epoch from clock_timestamp())*1000
            then gs.save_data #>> '{potions,active,type}' end,
       case when gs.save_data #>> '{potions,active,type}' in ('luck1','luck2','luck3')
                  and coalesce(nullif(gs.save_data #>> '{potions,active,expiresAt}','')::numeric,0) > extract(epoch from clock_timestamp())*1000
            then to_timestamp((gs.save_data #>> '{potions,active,expiresAt}')::numeric/1000) end,
       case when gs.save_data #>> '{potions,activeSpeed,type}' in ('speed1','speed2')
                  and coalesce(nullif(gs.save_data #>> '{potions,activeSpeed,expiresAt}','')::numeric,0) > extract(epoch from clock_timestamp())*1000
            then gs.save_data #>> '{potions,activeSpeed,type}' end,
       case when gs.save_data #>> '{potions,activeSpeed,type}' in ('speed1','speed2')
                  and coalesce(nullif(gs.save_data #>> '{potions,activeSpeed,expiresAt}','')::numeric,0) > extract(epoch from clock_timestamp())*1000
            then to_timestamp((gs.save_data #>> '{potions,activeSpeed,expiresAt}')::numeric/1000) end,
       case when gs.save_data #>> '{potions,activeMoney,type}' in ('money1','money2')
                  and coalesce(nullif(gs.save_data #>> '{potions,activeMoney,expiresAt}','')::numeric,0) > extract(epoch from clock_timestamp())*1000
            then gs.save_data #>> '{potions,activeMoney,type}' end,
       case when gs.save_data #>> '{potions,activeMoney,type}' in ('money1','money2')
                  and coalesce(nullif(gs.save_data #>> '{potions,activeMoney,expiresAt}','')::numeric,0) > extract(epoch from clock_timestamp())*1000
            then to_timestamp((gs.save_data #>> '{potions,activeMoney,expiresAt}')::numeric/1000) end
  from public.game_saves gs
on conflict(user_id) do nothing;

create table if not exists private.player_roll_requests (
  user_id uuid not null references auth.users(id) on delete cascade,
  request_id uuid not null,
  result jsonb not null,
  created_at timestamptz not null default clock_timestamp(),
  primary key(user_id,request_id)
);
alter table private.player_roll_requests enable row level security;
revoke all on table private.player_roll_requests from public,anon,authenticated;

create or replace function private.roll_random_below(p_upper bigint)
returns bigint
language plpgsql
volatile
security definer
set search_path to ''
as $function$
declare
  v_bytes bytea;
  v_value bigint;
  v_limit numeric;
  v_i integer;
begin
  if p_upper is null or p_upper <= 0 then
    raise exception 'invalid_random_range' using errcode='22023';
  end if;
  v_limit := floor(72057594037927936::numeric / p_upper) * p_upper;
  loop
    v_bytes := extensions.gen_random_bytes(7);
    v_value := 0;
    for v_i in 0..6 loop
      v_value := v_value * 256 + get_byte(v_bytes,v_i);
    end loop;
    if v_value::numeric < v_limit then
      return mod(v_value,p_upper);
    end if;
  end loop;
end;
$function$;

create or replace function private.roll_weather_minute(p_minute bigint)
returns numeric
language plpgsql
immutable
set search_path to ''
as $function$
declare
  v_x bigint;
begin
  v_x := mod(p_minute,4294967296)::bigint # 2654435769;
  v_x := mod(((v_x # (v_x >> 16))::numeric * 569420461),4294967296)::bigint;
  v_x := mod(((v_x # (v_x >> 15))::numeric * 1935289751),4294967296)::bigint;
  v_x := (v_x # (v_x >> 15));
  return v_x::numeric / 4294967296::numeric;
end;
$function$;

create or replace function private.pet_weight_skill_multiplier(p_kg numeric)
returns numeric
language sql
immutable
set search_path to ''
as $function$
  select case
    when coalesce(p_kg,1)<100 then 1
    when p_kg<=200 then 1.2
    when p_kg<=500 then 1.5
    when p_kg<=1000 then 1.8
    when p_kg<=2000 then 2
    when p_kg<=5000 then 2.5
    when p_kg<=10000 then 2.8
    when p_kg<=40000 then 3
    when p_kg<=100000 then 3.5
    when p_kg<=500000 then 3.8
    when p_kg<=3000000 then 4
    else 4.5
  end;
$function$;

create or replace function private.refresh_player_potion_save(p_user_id uuid,p_save jsonb)
returns jsonb
language plpgsql
volatile
security definer
set search_path to ''
as $function$
declare
  v_potions jsonb := coalesce(p_save->'potions','{}'::jsonb);
  v_inventory jsonb := '{}'::jsonb;
  v_effect private.player_timed_potion_effects%rowtype;
  v_heaven private.player_heaven_potion_effects%rowtype;
  v_item record;
begin
  for v_item in
    select potion_id,quantity from private.player_potion_inventory where user_id=p_user_id
    union all
    select potion_id,quantity from private.player_heaven_potion_inventory where user_id=p_user_id
  loop
    v_inventory := jsonb_set(v_inventory,array[v_item.potion_id],to_jsonb(v_item.quantity),true);
  end loop;
  select * into v_effect from private.player_timed_potion_effects where user_id=p_user_id;
  select * into v_heaven from private.player_heaven_potion_effects where user_id=p_user_id;

  v_potions := jsonb_set(v_potions,'{inventory}',v_inventory,true);
  v_potions := jsonb_set(v_potions,'{active}',jsonb_build_object(
    'type',case when v_effect.luck_expires_at>clock_timestamp() then v_effect.luck_potion_id else '' end,
    'expiresAt',case when v_effect.luck_expires_at>clock_timestamp() then floor(extract(epoch from v_effect.luck_expires_at)*1000) else 0 end
  ),true);
  v_potions := jsonb_set(v_potions,'{activeSpeed}',jsonb_build_object(
    'type',case when v_effect.speed_expires_at>clock_timestamp() then v_effect.speed_potion_id else '' end,
    'expiresAt',case when v_effect.speed_expires_at>clock_timestamp() then floor(extract(epoch from v_effect.speed_expires_at)*1000) else 0 end
  ),true);
  v_potions := jsonb_set(v_potions,'{activeMoney}',jsonb_build_object(
    'type',case when v_effect.money_expires_at>clock_timestamp() then v_effect.money_potion_id else '' end,
    'expiresAt',case when v_effect.money_expires_at>clock_timestamp() then floor(extract(epoch from v_effect.money_expires_at)*1000) else 0 end
  ),true);
  v_potions := jsonb_set(v_potions,'{angelCharges}',to_jsonb(coalesce(v_heaven.remaining_rolls,0)),true);
  v_potions := jsonb_set(v_potions,'{angelMode}',to_jsonb(coalesce(v_heaven.potion_id,'')),true);
  return jsonb_set(coalesce(p_save,'{}'::jsonb),'{potions}',v_potions,true);
end;
$function$;

create or replace function public.get_player_potion_state()
returns jsonb
language plpgsql
stable
security definer
set search_path to ''
as $function$
declare v_uid uuid := auth.uid(); v_save jsonb; v_state jsonb; v_updated timestamptz;
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  select save_data,updated_at into v_save,v_updated from public.game_saves where user_id=v_uid;
  v_state := private.refresh_player_potion_save(v_uid,coalesce(v_save,'{}'::jsonb));
  return jsonb_build_object('potions',v_state->'potions','save_data',v_state,'updated_at',v_updated);
end;
$function$;

create or replace function public.craft_player_potion(p_potion_id text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_save jsonb;
  v_bag jsonb;
  v_potions jsonb;
  v_materials jsonb;
  v_recipe jsonb;
  v_item record;
  v_have integer;
  v_stash integer;
  v_need integer;
  v_take integer;
  v_updated timestamptz := clock_timestamp();
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  v_recipe := case p_potion_id
    when 'luck1' then '[{"id":"d5","qty":2}]'::jsonb
    when 'luck2' then '[{"id":"d7","qty":2},{"id":"d9","qty":1}]'::jsonb
    when 'luck3' then '[{"id":"d11","qty":2},{"id":"d14","qty":1}]'::jsonb
    when 'speed1' then '[{"id":"d7","qty":2}]'::jsonb
    when 'speed2' then '[{"id":"d9","qty":2},{"id":"d8","qty":1}]'::jsonb
    when 'money1' then '[{"id":"d8","qty":2},{"id":"d10","qty":1}]'::jsonb
    when 'money2' then '[{"id":"d11","qty":2},{"id":"d14","qty":1},{"id":"potion:money1","qty":1}]'::jsonb
    when 'angel1' then '[{"id":"d16","qty":2},{"id":"d17","qty":1}]'::jsonb
    when 'angel2' then '[{"id":"potion:angel1","qty":1},{"id":"potion:luck2","qty":10},{"id":"d18","qty":1}]'::jsonb
    when 'angel3' then '[{"id":"potion:angel2","qty":1},{"id":"d29","qty":1},{"id":"d19","qty":1}]'::jsonb
    else null
  end;
  if v_recipe is null then raise exception 'invalid_potion_recipe' using errcode='22023'; end if;

  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;
  if v_heaven_mode is not null then
    if v_charge<=1 then
      delete from private.player_heaven_potion_effects where user_id=v_uid;
    else
      update private.player_heaven_potion_effects set remaining_rolls=v_charge-1,updated_at=v_now where user_id=v_uid;
    end if;
  end if;

  v_bag := coalesce(v_save->'bag','{}'::jsonb);
  v_potions := coalesce(v_save->'potions','{}'::jsonb);
  v_materials := case when jsonb_typeof(v_potions->'materials')='object' then v_potions->'materials' else '{}'::jsonb end;

  for v_item in select * from jsonb_to_recordset(v_recipe) as x(id text,qty integer) loop
    if left(v_item.id,7)='potion:' then
      if right(v_item.id,length(v_item.id)-7) in ('angel1','angel2','angel3') then
        select quantity into v_have from private.player_heaven_potion_inventory
         where user_id=v_uid and potion_id=right(v_item.id,length(v_item.id)-7) for update;
      else
        select quantity into v_have from private.player_potion_inventory
         where user_id=v_uid and potion_id=right(v_item.id,length(v_item.id)-7) for update;
      end if;
      if coalesce(v_have,0)<v_item.qty then raise exception 'potion_material_insufficient' using errcode='22023'; end if;
    else
      v_have := coalesce(nullif(v_materials->>v_item.id,'')::integer,0)
              + coalesce(nullif(v_bag->>v_item.id,'')::integer,0);
      if v_have<v_item.qty then raise exception 'potion_material_insufficient' using errcode='22023'; end if;
    end if;
  end loop;

  for v_item in select * from jsonb_to_recordset(v_recipe) as x(id text,qty integer) loop
    if left(v_item.id,7)='potion:' then
      if right(v_item.id,length(v_item.id)-7) in ('angel1','angel2','angel3') then
        update private.player_heaven_potion_inventory
           set quantity=quantity-v_item.qty,updated_at=v_updated
         where user_id=v_uid and potion_id=right(v_item.id,length(v_item.id)-7);
      else
        update private.player_potion_inventory
           set quantity=quantity-v_item.qty,updated_at=v_updated
         where user_id=v_uid and potion_id=right(v_item.id,length(v_item.id)-7);
      end if;
    else
      v_stash := coalesce(nullif(v_materials->>v_item.id,'')::integer,0);
      v_take := least(v_stash,v_item.qty);
      v_need := v_item.qty-v_take;
      if v_take>0 then
        v_materials := case when v_stash=v_take then v_materials-v_item.id
          else jsonb_set(v_materials,array[v_item.id],to_jsonb(v_stash-v_take),true) end;
      end if;
      if v_need>0 then
        v_have := coalesce(nullif(v_bag->>v_item.id,'')::integer,0)-v_need;
        v_bag := case when v_have<=0 then v_bag-v_item.id
          else jsonb_set(v_bag,array[v_item.id],to_jsonb(v_have),true) end;
      end if;
    end if;
  end loop;

  if p_potion_id in ('angel1','angel2','angel3') then
    perform private.grant_player_heaven_potions(v_uid,p_potion_id,1);
  else
    insert into private.player_potion_inventory(user_id,potion_id,quantity,updated_at)
    values(v_uid,p_potion_id,1,v_updated)
    on conflict(user_id,potion_id) do update
      set quantity=private.player_potion_inventory.quantity+1,updated_at=excluded.updated_at
      where private.player_potion_inventory.quantity<100000;
    if not found then raise exception 'potion_inventory_limit' using errcode='22003'; end if;
  end if;

  v_save := jsonb_set(v_save,'{bag}',v_bag,true);
  v_potions := jsonb_set(v_potions,'{materials}',v_materials,true);
  v_save := jsonb_set(v_save,'{potions}',v_potions,true);
  v_save := private.refresh_player_potion_save(v_uid,v_save);
  v_save := jsonb_set(v_save,'{quest,craft}',to_jsonb(coalesce(nullif(v_save#>>'{quest,craft}','')::integer,0)+1),true);
  update public.game_saves set save_data=v_save,updated_at=v_updated where user_id=v_uid;
  return jsonb_build_object('ok',true,'save_data',v_save,'updated_at',v_updated);
end;
$function$;

create or replace function public.use_player_potion(p_potion_id text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_category text;
  v_expiry timestamptz;
  v_effect private.player_timed_potion_effects%rowtype;
  v_quantity integer;
  v_save jsonb;
  v_updated timestamptz := clock_timestamp();
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;
  v_category := case when p_potion_id in ('luck1','luck2','luck3') then 'luck'
                     when p_potion_id in ('speed1','speed2') then 'speed'
                     when p_potion_id in ('money1','money2') then 'money' end;
  if v_category is null then raise exception 'invalid_timed_potion' using errcode='22023'; end if;

  select quantity into v_quantity from private.player_potion_inventory
   where user_id=v_uid and potion_id=p_potion_id for update;
  if not found or v_quantity<1 then raise exception 'potion_not_owned' using errcode='22023'; end if;
  select * into v_effect from private.player_timed_potion_effects where user_id=v_uid for update;
  if not found then
    insert into private.player_timed_potion_effects(user_id) values(v_uid)
    on conflict(user_id) do nothing;
    select * into v_effect from private.player_timed_potion_effects where user_id=v_uid for update;
  end if;

  if v_category='luck' then
    v_expiry := case when v_effect.luck_potion_id=p_potion_id and v_effect.luck_expires_at>v_updated
      then v_effect.luck_expires_at else v_updated end + interval '5 minutes';
    update private.player_timed_potion_effects set luck_potion_id=p_potion_id,luck_expires_at=v_expiry,updated_at=v_updated where user_id=v_uid;
  elsif v_category='speed' then
    v_expiry := case when v_effect.speed_potion_id=p_potion_id and v_effect.speed_expires_at>v_updated
      then v_effect.speed_expires_at else v_updated end + interval '5 minutes';
    update private.player_timed_potion_effects set speed_potion_id=p_potion_id,speed_expires_at=v_expiry,updated_at=v_updated where user_id=v_uid;
  else
    v_expiry := case when v_effect.money_potion_id=p_potion_id and v_effect.money_expires_at>v_updated
      then v_effect.money_expires_at else v_updated end + interval '5 minutes';
    update private.player_timed_potion_effects set money_potion_id=p_potion_id,money_expires_at=v_expiry,updated_at=v_updated where user_id=v_uid;
  end if;
  update private.player_potion_inventory set quantity=quantity-1,updated_at=v_updated where user_id=v_uid and potion_id=p_potion_id;

  v_save := private.refresh_player_potion_save(v_uid,v_save);
  update public.game_saves set save_data=v_save,updated_at=v_updated where user_id=v_uid;
  return jsonb_build_object('ok',true,'potion_id',p_potion_id,'category',v_category,
    'expires_at',v_expiry,'save_data',v_save,'updated_at',v_updated);
end;
$function$;

create or replace function public.use_heaven_potion(p_potion_id text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_quantity integer;
  v_active_id text;
  v_activation jsonb;
  v_save jsonb;
  v_updated timestamptz := clock_timestamp();
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  if p_potion_id not in ('angel1','angel2','angel3') then raise exception 'invalid_heaven_potion' using errcode='22023'; end if;
  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;
  select quantity into v_quantity from private.player_heaven_potion_inventory
   where user_id=v_uid and potion_id=p_potion_id for update;
  if not found or v_quantity<1 then raise exception 'heaven_potion_not_owned' using errcode='22023'; end if;
  select potion_id into v_active_id from private.player_heaven_potion_effects where user_id=v_uid for update;
  if found and v_active_id<>p_potion_id then raise exception 'heaven_potion_already_active' using errcode='55000'; end if;
  update private.player_heaven_potion_inventory set quantity=quantity-1,updated_at=v_updated
   where user_id=v_uid and potion_id=p_potion_id;
  v_activation := private.activate_player_heaven_potion_effect(v_uid,p_potion_id,1);
  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;
  v_save := private.refresh_player_potion_save(v_uid,v_save);
  update public.game_saves set save_data=v_save,updated_at=v_updated where user_id=v_uid;
  return jsonb_build_object('ok',true,'potion_id',p_potion_id,
    'inventory_count',v_quantity-1,'remaining_rolls',(v_activation->>'remaining_rolls')::integer,
    'save_data',v_save,'updated_at',v_updated);
end;
$function$;

create or replace function public.roll_dice(p_request_id uuid,p_device_id text)
returns jsonb
language plpgsql
volatile
security definer
set search_path to ''
as $function$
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
  v_weather_bonus numeric;
  v_potion_multiplier numeric;
  v_item record;
  v_profile_name text;
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  if p_request_id is null then raise exception 'roll_request_id_required' using errcode='22023'; end if;
  if p_device_id is null or length(p_device_id)<8 or length(p_device_id)>128 then
    raise exception 'device_lock_required' using errcode='42501';
  end if;
  perform 1 from public.account_device_locks
   where user_id=v_uid and device_id=p_device_id
     and heartbeat_at>v_now-interval '45 seconds'
   for update;
  if not found then raise exception 'device_lock_expired' using errcode='42501'; end if;

  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;

  select result into v_existing from private.player_roll_requests
   where user_id=v_uid and request_id=p_request_id;
  if found then return v_existing || jsonb_build_object('duplicate',true); end if;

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

  select coalesce(max(nullif(a.details->>'multiplier','')::numeric),1)
    into v_coin_boost
    from public.admin_actions a
   where a.action_type='coin_boost'
     and a.created_at>v_now-interval '24 hours'
     and nullif(a.details->>'starts_at','')::timestamptz<=v_now
     and nullif(a.details->>'expires_at','')::timestamptz>v_now
     and (a.details->>'scope'='all'
       or (a.details->>'scope'='single' and a.details->>'target_user_id'=v_uid::text));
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
  v_heaven2 := v_heaven_mode in ('angel2','angel3');
  select greatest(coalesce(nullif(v_save->>'rolls','')::bigint,0),coalesce(total_rolls,0))+1
    into v_rolls from public.player_profiles where user_id=v_uid;
  if v_rolls is null then v_rolls:=greatest(0,coalesce(nullif(v_save->>'rolls','')::bigint,0))+1; end if;
  v_tenth := mod(v_rolls,10)=0;
  v_charge_bonus := case when coalesce(nullif(v_save->>'petSkillLuckCharges','')::integer,0)>0
    then greatest(0,coalesce(nullif(v_save->>'petSkillLuckBonus','')::integer,100)) else 0 end;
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
      ) order by e.ordinality),'[]'::jsonb)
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
      )) *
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

  v_auto_sold := not v_auto_collected
    and not (v_weather_key is not null and coalesce((v_save->>'autoDepositWeatherEnabled')::boolean,false)
      and exists(select 1 from jsonb_array_elements_text(coalesce(v_save->'autoDepositDice','[]'::jsonb)) x(id) where x.id=v_dice_id))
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
  insert into private.player_roll_requests(user_id,request_id,result,created_at)
  values(v_uid,p_request_id,v_result,v_now);
  return v_result;
end;
$function$;

revoke all on function private.roll_random_below(bigint) from public,anon,authenticated;
revoke all on function private.roll_weather_minute(bigint) from public,anon,authenticated;
revoke all on function private.pet_weight_skill_multiplier(numeric) from public,anon,authenticated;
revoke all on function private.refresh_player_potion_save(uuid,jsonb) from public,anon,authenticated;
grant usage on schema private to service_role;
grant execute on function private.roll_random_below(bigint) to service_role;
grant execute on function private.roll_weather_minute(bigint) to service_role;
grant execute on function private.pet_weight_skill_multiplier(numeric) to service_role;
grant execute on function private.refresh_player_potion_save(uuid,jsonb) to service_role;

revoke all on function public.get_player_potion_state() from public,anon,authenticated;
revoke all on function public.craft_player_potion(text) from public,anon,authenticated;
revoke all on function public.use_player_potion(text) from public,anon,authenticated;
revoke all on function public.use_heaven_potion(text) from public,anon,authenticated;
revoke all on function public.roll_dice(uuid,text) from public,anon,authenticated;
grant execute on function public.get_player_potion_state() to authenticated;
grant execute on function public.craft_player_potion(text) to authenticated;
grant execute on function public.use_player_potion(text) to authenticated;
grant execute on function public.use_heaven_potion(text) to authenticated;
grant execute on function public.roll_dice(uuid,text) to authenticated;

-- The full-save legacy RPC is no longer an allowed write path. All cloud clients use delta sync.
revoke all on function public.sync_player_game_save(timestamptz,jsonb,jsonb) from public,anon,authenticated;

-- Rebuild the delta save boundary so only preferences may be client-patched. Roll results,
-- inventory, currency, pet ownership, potion inventory/effects and skill charges are server-owned.
create or replace function public.sync_player_game_save_delta(
  p_expected_updated_at timestamptz,
  p_save_patch jsonb,
  p_profile jsonb
)
returns jsonb
language plpgsql
security definer
set search_path to 'public','pg_temp'
as $function$
declare
  v_user_id uuid := auth.uid();
  v_now timestamptz := clock_timestamp();
  v_current_updated_at timestamptz;
  v_current_save jsonb;
  v_next_save jsonb;
  v_saved_data jsonb;
  v_safe_patch jsonb;
  v_safe_potions jsonb;
  v_effective_rolls bigint;
begin
  if v_user_id is null then raise exception 'Authentication required' using errcode='42501'; end if;
  if jsonb_typeof(p_save_patch) is distinct from 'object'
     or jsonb_typeof(p_profile) is distinct from 'object' then
    raise exception 'Invalid save patch' using errcode='22023';
  end if;
  if exists(select 1 from jsonb_object_keys(p_save_patch) k(key) where key not in (
    'dumplingWeatherRewardClaimed','pets','equippedPetUids','petDiscovered','rollHistory',
    'petSkillLuckCharges','petSkillLuckBonus','petSkillDaily','petSkillLogin','petSkillSpeed',
    'name','joined','rolls','bag','bagCapacity','first','rollCounts','lockedDice','gloves',
    'equipped','items','equippedItem','best','coins','currencyVersion','adminGrantApplied',
    'autoSellThreshold','autoDeleteDice','autoSold','autoDepositWeatherEnabled','autoDepositThreshold',
    'autoDepositDice','questDate','quest','dailyQuestCompletions','weatherConvertAt','achievements',
    'achievementRulesVersion','potions','petAutoSellRarities','halloweenUnlocked','dailyShop',
    'giftCoins','purchasedEventEggs','moneyPotionRemainder','moneyPotionRemainder'
  )) then raise exception 'Save patch contains unsupported fields' using errcode='22023'; end if;
  if exists(select 1 from jsonb_object_keys(p_profile) k(key) where key not in (
    'username','unique_dice','rarest_den','pet_income_per_second','achievement_count','achievement_reached_at'
  )) then raise exception 'Profile patch contains unsupported fields' using errcode='22023'; end if;
  if pg_column_size(p_save_patch)>2097152 then raise exception 'Save patch is too large' using errcode='22023'; end if;

  v_safe_patch:=p_save_patch-array[
    'dumplingWeatherRewardClaimed','pets','petDiscovered','potions','petSkillLuckCharges',
    'petSkillLuckBonus','petSkillDaily','petSkillLogin','petSkillSpeed','rolls','bag','first',
    'rollCounts','gloves','items','equippedItem','best','coins','currencyVersion','adminGrantApplied',
    'autoSold','giftCoins','purchasedEventEggs','halloweenUnlocked','moneyPotionRemainder'
  ]::text[];
  if p_save_patch ? 'potions' then
    v_safe_potions:=coalesce(p_save_patch->'potions','{}'::jsonb)
      - array['inventory','materials','active','activeSpeed','activeMoney','angelCharges','angelMode']::text[];
  else
    v_safe_potions:=null;
  end if;

  select save_data,updated_at into v_current_save,v_current_updated_at
    from public.game_saves where user_id=v_user_id for update;

  if not found then
    if p_expected_updated_at is not null then
      return jsonb_build_object('ok',false,'conflict',true,'updated_at',null);
    end if;
    -- New cloud accounts begin with a clean server-issued baseline. Local snapshots
    -- cannot bootstrap dice, coins, pets, equipment, potion inventory or roll counts.
    v_next_save:=jsonb_build_object(
      'bag','{}'::jsonb,'rolls',0,'coins',0,'first','{}'::jsonb,'rollCounts','{}'::jsonb,
      'best','{}'::jsonb,'gloves',jsonb_build_object('g0',1),'equipped','g0',
      'pets','[]'::jsonb,'equippedPetUids','[]'::jsonb,'petSkillLuckCharges',0,
      'petSkillLuckBonus',0,'petSkillDaily',jsonb_build_object('date',(v_now at time zone 'Asia/Taipei')::date,'s4',0,'s5',0),
      'potions',jsonb_build_object('inventory','{}'::jsonb,'materials','{}'::jsonb,
        'active',jsonb_build_object('type','','expiresAt',0),
        'activeSpeed',jsonb_build_object('type','','expiresAt',0),
        'activeMoney',jsonb_build_object('type','','expiresAt',0),'angelCharges',0,'angelMode',''),
      'bagCapacity',35
    ) || (v_safe_patch-array['equipped','equippedPetUids']::text[]);
    if v_safe_potions is not null then
      v_next_save:=jsonb_set(v_next_save,'{potions}',coalesce(v_next_save->'potions','{}'::jsonb)||v_safe_potions,true);
    end if;
    insert into private.player_roll_authority(user_id,legacy_bootstrap)
    values(v_user_id,true) on conflict(user_id) do nothing;
    insert into public.game_saves(user_id,save_data,updated_at) values(v_user_id,v_next_save,v_now)
    on conflict(user_id) do nothing returning save_data,updated_at into v_saved_data,v_current_updated_at;
    if not found then
      select updated_at into v_current_updated_at from public.game_saves where user_id=v_user_id;
      return jsonb_build_object('ok',false,'conflict',true,'updated_at',v_current_updated_at);
    end if;
  else
    if p_expected_updated_at is null or v_current_updated_at is distinct from p_expected_updated_at then
      return jsonb_build_object('ok',false,'conflict',true,'updated_at',v_current_updated_at);
    end if;
    v_next_save:=coalesce(v_current_save,'{}'::jsonb)||v_safe_patch;
    if v_safe_potions is not null then
      v_next_save:=jsonb_set(v_next_save,'{potions}',
        coalesce(v_current_save->'potions','{}'::jsonb)||v_safe_potions,true);
    end if;
    if v_safe_patch ? 'equipped' and coalesce((v_current_save->'gloves'->>(v_safe_patch->>'equipped'))::integer,0)<=0 then
      v_next_save:=jsonb_set(v_next_save,'{equipped}',coalesce(v_current_save->'equipped','"g0"'::jsonb),true);
    end if;
    if v_safe_patch ? 'equippedPetUids' and (
      jsonb_typeof(v_safe_patch->'equippedPetUids') is distinct from 'array'
      or jsonb_array_length(v_safe_patch->'equippedPetUids')>3
      or exists(
        select 1 from jsonb_array_elements_text(v_safe_patch->'equippedPetUids') requested(uid)
        where not exists(select 1 from jsonb_array_elements(coalesce(v_current_save->'pets','[]'::jsonb)) owned(pet)
          where pet->>'uid'=requested.uid)
      )
    ) then
      v_next_save:=jsonb_set(v_next_save,'{equippedPetUids}',coalesce(v_current_save->'equippedPetUids','[]'::jsonb),true);
    end if;
  end if;

  v_effective_rolls:=greatest(
    coalesce(nullif(v_next_save->>'rolls','')::bigint,0),
    coalesce((select total_rolls from public.player_profiles where user_id=v_user_id),0)
  );
  v_next_save:=jsonb_set(v_next_save,'{rolls}',to_jsonb(v_effective_rolls),true);
  update public.game_saves set save_data=v_next_save,updated_at=v_now
   where user_id=v_user_id and (v_current_updated_at is null or updated_at=v_current_updated_at)
  returning save_data,updated_at into v_saved_data,v_current_updated_at;
  if not found then return jsonb_build_object('ok',false,'conflict',true,'updated_at',null); end if;

  insert into public.player_profiles(user_id,username,total_rolls,unique_dice,rarest_den,coins,
    pet_income_per_second,achievement_count,achievement_reached_at,last_seen,updated_at)
  values(v_user_id,coalesce(nullif(v_saved_data->>'name',''),'旅人'),v_effective_rolls,
    (select count(*)::integer from jsonb_object_keys(coalesce(v_saved_data->'first','{}'::jsonb))),
    coalesce(nullif(v_saved_data->'best'->>'den','')::bigint,0),
    greatest(0,coalesce(nullif(v_saved_data->>'coins','')::bigint,0)),
    greatest(0,coalesce(nullif(p_profile->>'pet_income_per_second','')::bigint,0)),
    greatest(0,coalesce(nullif(p_profile->>'achievement_count','')::integer,0)),
    nullif(p_profile->>'achievement_reached_at','')::timestamptz,v_now,v_now)
  on conflict(user_id) do update set
    username=excluded.username,total_rolls=greatest(public.player_profiles.total_rolls,excluded.total_rolls),
    unique_dice=excluded.unique_dice,rarest_den=greatest(public.player_profiles.rarest_den,excluded.rarest_den),
    coins=excluded.coins,pet_income_per_second=excluded.pet_income_per_second,
    achievement_count=excluded.achievement_count,achievement_reached_at=excluded.achievement_reached_at,
    last_seen=excluded.last_seen,updated_at=excluded.updated_at;

  return jsonb_build_object('ok',true,'conflict',false,'updated_at',v_current_updated_at,'total_rolls',v_effective_rolls);
end;
$function$;

revoke all on function public.sync_player_game_save_delta(timestamptz,jsonb,jsonb) from public,anon;
grant execute on function public.sync_player_game_save_delta(timestamptz,jsonb,jsonb) to authenticated;

comment on function public.roll_dice(uuid,text) is
  'T-0006 atomic server-authoritative CSPRNG roll. Result, inventory, counters, potion/skill consumption and rarest guild scoring commit together.';
comment on table private.player_roll_requests is
  'T-0006 idempotency ledger: one authoritative result per user/request UUID.';
