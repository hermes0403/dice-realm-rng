-- T-0233: event egg purchase and hatch are server-authoritative and idempotent.
create table if not exists private.event_egg_transactions (
  user_id uuid not null references auth.users(id) on delete cascade,
  request_id uuid not null,
  action text not null check (action in ('purchase','hatch')),
  result jsonb not null,
  created_at timestamptz not null default clock_timestamp(),
  primary key (user_id, request_id)
);
alter table private.event_egg_transactions enable row level security;
revoke all on table private.event_egg_transactions from public, anon, authenticated;

drop function if exists public.purchase_event_egg();
drop function if exists public.hatch_event_egg();

create or replace function public.purchase_event_egg(p_request_id uuid)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_user_id uuid := auth.uid();
  v_save jsonb;
  v_save_updated_at timestamptz;
  v_now timestamptz;
  v_gift_coins bigint;
  v_eggs integer;
  v_pets integer;
  v_grant_data jsonb;
  v_grant_total integer;
  v_grant_consumed integer;
  v_existing_action text;
  v_existing_result jsonb;
  v_result jsonb;
begin
  if v_user_id is null then raise exception 'authentication_required' using errcode='42501'; end if;
  if p_request_id is null then raise exception 'event_egg_request_id_required' using errcode='22023'; end if;
  select save_data,updated_at into v_save,v_save_updated_at
    from public.game_saves where user_id=v_user_id for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;
  select action,result into v_existing_action,v_existing_result
    from private.event_egg_transactions where user_id=v_user_id and request_id=p_request_id;
  if found then
    if v_existing_action <> 'purchase' then raise exception 'event_egg_request_action_mismatch' using errcode='22023'; end if;
    return v_existing_result || jsonb_build_object('duplicate',true,'save_data',v_save,'updated_at',v_save_updated_at);
  end if;
  v_now := greatest(clock_timestamp(),coalesce(v_save_updated_at,'-infinity'::timestamptz)+interval '1 microsecond');
  insert into public.player_grants(user_id) values(v_user_id) on conflict(user_id) do nothing;
  select dice_grants into v_grant_data from public.player_grants where user_id=v_user_id for update;
  v_grant_total := greatest(0,coalesce(nullif(v_grant_data->>'event_egg','')::integer,0));
  v_grant_consumed := greatest(0,coalesce(nullif(v_save->'adminGrantApplied'->>'event_egg','')::integer,0));
  v_eggs := greatest(0,v_grant_total-v_grant_consumed)+greatest(0,coalesce(nullif(v_save->>'purchasedEventEggs','')::integer,0));
  v_pets := case when jsonb_typeof(v_save->'pets')='array' then jsonb_array_length(v_save->'pets') else 0 end;
  v_gift_coins := greatest(0,coalesce(nullif(v_save->>'giftCoins','')::bigint,0));
  if v_gift_coins < 10 then raise exception 'event_egg_gift_coins_insufficient' using errcode='22023'; end if;
  if v_pets+v_eggs >= 20 then raise exception 'event_egg_inventory_full' using errcode='22023'; end if;
  v_save := jsonb_set(v_save,'{giftCoins}',to_jsonb(v_gift_coins-10),true);
  v_save := jsonb_set(v_save,'{purchasedEventEggs}',to_jsonb(greatest(0,coalesce(nullif(v_save->>'purchasedEventEggs','')::integer,0))+1),true);
  update public.game_saves set save_data=v_save,updated_at=v_now where user_id=v_user_id returning save_data,updated_at into v_save,v_save_updated_at;
  v_result := jsonb_build_object('ok',true,'save_data',v_save,'updated_at',v_save_updated_at);
  insert into private.event_egg_transactions(user_id,request_id,action,result) values(v_user_id,p_request_id,'purchase',v_result);
  return v_result;
end;
$function$;
revoke all on function public.purchase_event_egg(uuid) from public,anon;
grant execute on function public.purchase_event_egg(uuid) to authenticated,service_role;

create or replace function public.hatch_event_egg(p_request_id uuid)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_user_id uuid := auth.uid();
  v_save jsonb;
  v_save_updated_at timestamptz;
  v_now timestamptz;
  v_pets jsonb;
  v_pet_id text;
  v_pet jsonb;
  v_roll bigint;
  v_weight_roll bigint;
  v_variant_roll bigint;
  v_weight_min bigint;
  v_weight_max bigint;
  v_kg bigint;
  v_variant text;
  v_purchased integer;
  v_granted integer;
  v_grant_data jsonb;
  v_grant_total integer;
  v_grant_consumed integer;
  v_event_eggs_remaining integer;
  v_grants jsonb;
  v_discovered jsonb;
  v_existing_action text;
  v_existing_result jsonb;
  v_result jsonb;
begin
  if v_user_id is null then raise exception 'authentication_required' using errcode='42501'; end if;
  if p_request_id is null then raise exception 'event_egg_request_id_required' using errcode='22023'; end if;
  select save_data,updated_at into v_save,v_save_updated_at from public.game_saves where user_id=v_user_id for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;
  select action,result into v_existing_action,v_existing_result from private.event_egg_transactions where user_id=v_user_id and request_id=p_request_id;
  if found then
    if v_existing_action <> 'hatch' then raise exception 'event_egg_request_action_mismatch' using errcode='22023'; end if;
    return v_existing_result || jsonb_build_object('duplicate',true,'save_data',v_save,'updated_at',v_save_updated_at);
  end if;
  v_now := greatest(clock_timestamp(),coalesce(v_save_updated_at,'-infinity'::timestamptz)+interval '1 microsecond');
  v_pets := case when jsonb_typeof(v_save->'pets')='array' then v_save->'pets' else '[]'::jsonb end;
  if jsonb_array_length(v_pets)>=20 then raise exception 'event_egg_inventory_full' using errcode='22023'; end if;
  insert into public.player_grants(user_id) values(v_user_id) on conflict(user_id) do nothing;
  select dice_grants into v_grant_data from public.player_grants where user_id=v_user_id for update;
  v_grant_total := greatest(0,coalesce(nullif(v_grant_data->>'event_egg','')::integer,0));
  v_grant_consumed := greatest(0,coalesce(nullif(v_save->'adminGrantApplied'->>'event_egg','')::integer,0));
  v_granted := greatest(0,v_grant_total-v_grant_consumed);
  v_purchased := greatest(0,coalesce(nullif(v_save->>'purchasedEventEggs','')::integer,0));
  if v_purchased > 0 then
    v_save := jsonb_set(v_save,'{purchasedEventEggs}',to_jsonb(v_purchased-1),true);
    v_event_eggs_remaining := v_granted;
  elsif v_granted > 0 then
    v_grants := case when jsonb_typeof(v_save->'adminGrantApplied')='object' then v_save->'adminGrantApplied' else '{}'::jsonb end;
    v_grants := jsonb_set(v_grants,'{event_egg}',to_jsonb(v_grant_consumed+1),true);
    v_save := jsonb_set(v_save,'{adminGrantApplied}',v_grants,true);
    v_event_eggs_remaining := greatest(0,v_granted-1);
  else
    raise exception 'event_egg_not_owned' using errcode='22023';
  end if;
  -- Keep the six-pet pool, weights and variants unchanged; only move the roll server-side.
  v_roll := private.roll_random_below(1000000);
  v_pet_id := case when v_roll<450000 then 'christmas_snowball_rabbit'
    when v_roll<750000 then 'christmas_penguin' when v_roll<896000 then 'christmas_snowman'
    when v_roll<981000 then 'christmas_sleigh_reindeer' when v_roll<996000 then 'christmas_candy_cane_elf'
    else 'christmas_reindeer_king' end;
  v_weight_roll := private.roll_random_below(100000000);
  if v_weight_roll<70000000 then v_weight_min:=1; v_weight_max:=50;
  elsif v_weight_roll<90000000 then v_weight_min:=51; v_weight_max:=99;
  elsif v_weight_roll<98000000 then v_weight_min:=100; v_weight_max:=200;
  elsif v_weight_roll<99500000 then v_weight_min:=201; v_weight_max:=500;
  elsif v_weight_roll<99750000 then v_weight_min:=501; v_weight_max:=1000;
  elsif v_weight_roll<99870000 then v_weight_min:=1001; v_weight_max:=2000;
  elsif v_weight_roll<99930000 then v_weight_min:=2001; v_weight_max:=5000;
  elsif v_weight_roll<99955000 then v_weight_min:=5001; v_weight_max:=10000;
  elsif v_weight_roll<99975000 then v_weight_min:=10001; v_weight_max:=40000;
  elsif v_weight_roll<99985000 then v_weight_min:=40001; v_weight_max:=100000;
  elsif v_weight_roll<99990000 then v_weight_min:=100001; v_weight_max:=500000;
  elsif v_weight_roll<99993000 then v_weight_min:=500001; v_weight_max:=3000000;
  elsif v_weight_roll<99995000 then v_weight_min:=3000001; v_weight_max:=8000000;
  elsif v_weight_roll<99996000 then v_weight_min:=8000001; v_weight_max:=10000000;
  elsif v_weight_roll<99999000 then v_weight_min:=10000001; v_weight_max:=1000000000;
  elsif v_weight_roll<99999900 then v_weight_min:=1000000001; v_weight_max:=149597870699;
  elsif v_weight_roll<99999999 then v_weight_min:=149597870700; v_weight_max:=149597870700;
  else v_weight_min:=1; v_weight_max:=50; end if;
  v_kg := v_weight_min+private.roll_random_below(v_weight_max-v_weight_min+1);
  v_variant_roll := private.roll_random_below(10000);
  v_variant := case when v_variant_roll<10 then 'rainbow' when v_variant_roll<110 then 'diamond' when v_variant_roll<500 then 'golden' else null end;
  v_pet := jsonb_build_object('uid','pet-'||replace(gen_random_uuid()::text,'-',''),'id',v_pet_id,'sourceTier','event_egg','source','event_egg','variant',v_variant,'createdAt',v_now,'kg',v_kg);
  v_pets := v_pets || jsonb_build_array(v_pet);
  v_save := jsonb_set(v_save,'{pets}',v_pets,true);
  v_discovered := case when jsonb_typeof(v_save->'petDiscovered')='object' then v_save->'petDiscovered' else '{}'::jsonb end;
  v_save := jsonb_set(v_save,'{petDiscovered}',jsonb_set(v_discovered,array[v_pet_id],'true'::jsonb,true),true);
  update public.game_saves set save_data=v_save,updated_at=v_now where user_id=v_user_id returning save_data,updated_at into v_save,v_save_updated_at;
  v_result := jsonb_build_object('ok',true,'pet',v_pet,'event_eggs_remaining',v_event_eggs_remaining,'save_data',v_save,'updated_at',v_save_updated_at);
  insert into private.event_egg_transactions(user_id,request_id,action,result) values(v_user_id,p_request_id,'hatch',v_result);
  return v_result;
end;
$function$;
revoke all on function public.hatch_event_egg(uuid) from public,anon;
grant execute on function public.hatch_event_egg(uuid) to authenticated,service_role;
