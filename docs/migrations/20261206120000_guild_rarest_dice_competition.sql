-- T-0221: additive schema and trusted-recording seam for guild rarest-dice competition.
-- Source only. Do not deploy until T-0006 server-authoritative roll integration and reward assets are verified.

alter table public.guild_competitions
  add column if not exists competition_type text not null default 'weight'
  check (competition_type in ('weight','rarest_dice'));

alter table public.guild_competition_scores
  add column if not exists best_dice_id text,
  add column if not exists best_dice_name text,
  add column if not exists best_denominator bigint
    check (best_denominator is null or best_denominator > 0);

create table if not exists public.guild_competition_dice_ledger (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references public.guild_competitions(id) on delete cascade,
  guild_id uuid not null references public.guilds(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  roll_request_id uuid not null,
  dice_id text not null,
  dice_name text not null,
  denominator bigint not null check (denominator > 0),
  rolled_at timestamptz not null default clock_timestamp(),
  unique (event_id, user_id, roll_request_id)
);
create index if not exists guild_competition_dice_ledger_guild_idx
  on public.guild_competition_dice_ledger(event_id,guild_id,denominator desc);
alter table public.guild_competition_dice_ledger enable row level security;
revoke all on table public.guild_competition_dice_ledger from public,anon,authenticated;

-- Existing membership triggers zero the legacy score on leave. Clear the new dice fields
-- whenever that reset occurs so a departed member contributes no dice score either.
create or replace function private.guild_competition_clear_dice_record_on_reset()
returns trigger
language plpgsql
security definer
set search_path to ''
as $function$
begin
  if new.best_score = 0 and old.best_score > 0 then
    new.best_dice_id := null;
    new.best_dice_name := null;
    new.best_denominator := null;
  end if;
  return new;
end;
$function$;

drop trigger if exists guild_competition_clear_dice_record_on_reset on public.guild_competition_scores;
create trigger guild_competition_clear_dice_record_on_reset
before update of best_score on public.guild_competition_scores
for each row execute function private.guild_competition_clear_dice_record_on_reset();

-- The two-argument overload is additive; the original one-argument weight RPC remains intact.
-- Rarest-dice start is intentionally refused until the server roll path and reward grant path
-- are both ready. This prevents an admin from opening an event that cannot be scored/settled.
create or replace function public.admin_start_guild_competition(
  p_ends_at timestamptz,
  p_competition_type text
)
returns jsonb
language plpgsql
volatile
security definer
set search_path to ''
as $function$
declare
  v_event public.guild_competitions%rowtype;
  v_now timestamptz := clock_timestamp();
begin
  if auth.uid() is null
     or lower(coalesce(auth.jwt()->>'email','')) <> 'toby110403@gmail.com' then
    raise exception 'admin_required' using errcode='42501';
  end if;
  if p_competition_type is distinct from 'rarest_dice' then
    raise exception 'unsupported_competition_type' using errcode='22023';
  end if;
  if p_ends_at is null or p_ends_at <= v_now then
    raise exception '請設定晚於現在的競賽結束時間' using errcode='22023';
  end if;
  raise exception 'rarest_dice_scoring_not_ready' using
    errcode='55000',
    detail='Wait for T-0006 trusted roll integration and verified rarest-dice reward assets.';
end;
$function$;

revoke all on function public.admin_start_guild_competition(timestamptz,text) from public,anon;
grant execute on function public.admin_start_guild_competition(timestamptz,text) to authenticated;

-- Wrap the existing read RPCs to expose the event type and an explicit false readiness
-- flag until the trusted roll and idempotent reward paths are completed.
create or replace function public.guild_competition_get_overview()
returns jsonb
language plpgsql
stable
security definer
set search_path to ''
as $function$
declare
  v_data jsonb := private.guild_competition_get_overview();
  v_event_id uuid;
  v_type text;
  v_guild_id uuid;
  v_uid uuid := auth.uid();
  v_personal jsonb;
  v_members jsonb;
begin
  v_event_id := nullif(v_data->'event'->>'id','')::uuid;
  v_guild_id := nullif(v_data->'guild'->>'id','')::uuid;
  if v_event_id is not null then
    select competition_type into v_type
      from public.guild_competitions where id=v_event_id;
    v_data := jsonb_set(v_data,'{event,competition_type}',to_jsonb(coalesce(v_type,'weight')),true);

    if coalesce(v_type,'weight')='rarest_dice' and v_guild_id is not null then
      select jsonb_build_object(
        'best_score',s.best_score,
        'best_denominator',s.best_denominator,
        'best_dice_id',s.best_dice_id,
        'best_dice_name',s.best_dice_name,
        'recorded_at',s.recorded_at
      ) into v_personal
        from public.guild_competition_scores s
       where s.event_id=v_event_id and s.user_id=v_uid
         and s.guild_id=v_guild_id and s.is_active_member;
      select coalesce(jsonb_agg(jsonb_build_object(
        'username',coalesce(pp.username,'玩家'),
        'best_score',s.best_score,
        'best_denominator',s.best_denominator,
        'best_dice_id',s.best_dice_id,
        'best_dice_name',s.best_dice_name
      ) order by s.best_score desc,pp.username asc),'[]'::jsonb)
        into v_members
        from public.guild_competition_scores s
        left join public.player_profiles pp on pp.user_id=s.user_id
       where s.event_id=v_event_id and s.guild_id=v_guild_id and s.is_active_member;
      v_data := jsonb_set(v_data,'{personal}',coalesce(v_personal,jsonb_build_object(
        'best_score',0,'best_denominator',null,'best_dice_id',null,'best_dice_name',null
      )),true);
      v_data := jsonb_set(v_data,'{members}',coalesce(v_members,'[]'::jsonb),true);
    end if;
  end if;
  return v_data || jsonb_build_object('rarest_dice_scoring_ready',false);
end;
$function$;

create or replace function public.guild_competition_get_ranking()
returns jsonb
language plpgsql
stable
security definer
set search_path to ''
as $function$
declare
  v_data jsonb := private.guild_competition_get_ranking();
  v_event_id uuid;
  v_type text;
  v_guild_id uuid;
  v_members jsonb;
begin
  select id,competition_type into v_event_id,v_type
    from public.guild_competitions
   where status in ('active','settled')
   order by created_at desc,id desc
   limit 1;
  v_guild_id := nullif(v_data->>'my_guild_id','')::uuid;
  if v_event_id is not null and v_guild_id is not null and v_type='rarest_dice' then
    select coalesce(jsonb_agg(jsonb_build_object(
      'username',coalesce(pp.username,'玩家'),
      'best_score',s.best_score,
      'best_denominator',s.best_denominator,
      'best_dice_id',s.best_dice_id,
      'best_dice_name',s.best_dice_name
    ) order by s.best_score desc,pp.username asc),'[]'::jsonb)
      into v_members
      from public.guild_competition_scores s
      left join public.player_profiles pp on pp.user_id=s.user_id
     where s.event_id=v_event_id and s.guild_id=v_guild_id and s.is_active_member;
    v_data := jsonb_set(v_data,'{my_guild_members}',coalesce(v_members,'[]'::jsonb),true);
  end if;
  return v_data || jsonb_build_object(
    'competition_type',coalesce(v_type,'weight'),
    'event_id',v_event_id
  );
end;
$function$;

revoke all on function public.guild_competition_get_overview() from public,anon;
revoke all on function public.guild_competition_get_ranking() from public,anon;
grant execute on function public.guild_competition_get_overview() to authenticated;
grant execute on function public.guild_competition_get_ranking() to authenticated;

-- Keep the existing pet-weight competition recorder scoped to weight events.
-- Without this filter, the fusion RPC could also write pet KG into a rarest-dice event.
create or replace function private.guild_competition_record_score(
  p_user_id uuid,
  p_pet_uid text,
  p_pet_id text,
  p_pet_name text,
  p_pet_rarity text,
  p_pet_kg numeric
)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_event public.guild_competitions%rowtype;
  v_guild_id uuid;
  v_multiplier numeric;
  v_score numeric(30,3);
  v_inserted boolean := false;
  v_best numeric(30,3);
begin
  if p_user_id is null or p_pet_uid is null or length(btrim(p_pet_uid))<1 or length(p_pet_uid)>128
     or p_pet_id is null or length(btrim(p_pet_id))<1 or length(p_pet_id)>80
     or p_pet_name is null or length(btrim(p_pet_name))<1 or length(p_pet_name)>80
     or p_pet_rarity not in ('common','rare','legendary','mythic','secret','eternal')
     or p_pet_kg is null or p_pet_kg<=0 or p_pet_kg>1000000000000 then
    raise exception 'invalid_competition_pet_result' using errcode='22023';
  end if;

  select * into v_event
    from public.guild_competitions
   where status='active'
     and competition_type='weight'
     and (starts_at is null or starts_at<=clock_timestamp())
     and (ends_at is null or ends_at>clock_timestamp())
   order by created_at desc,id desc
   limit 1
   for update;
  if not found then return jsonb_build_object('recorded',false,'reason','no_active_weight_event'); end if;

  select guild_id into v_guild_id
    from public.guild_members
   where user_id=p_user_id;
  if v_guild_id is null then return jsonb_build_object('recorded',false,'reason','not_in_guild'); end if;

  v_multiplier := case p_pet_rarity
    when 'common' then 1 when 'rare' then 1.2 when 'legendary' then 1.4
    when 'mythic' then 2 when 'secret' then 3 when 'eternal' then 5
  end;
  v_score := round(p_pet_kg*v_multiplier,3);

  insert into public.guild_competition_fusion_ledger(
    event_id,guild_id,user_id,pet_uid,pet_id,pet_name,pet_rarity,pet_kg,score
  ) values (
    v_event.id,v_guild_id,p_user_id,p_pet_uid,p_pet_id,p_pet_name,p_pet_rarity,p_pet_kg,v_score
  )
  on conflict(event_id,user_id,pet_uid) do nothing;
  v_inserted := found;
  if not v_inserted then
    select best_score into v_best from public.guild_competition_scores
     where event_id=v_event.id and user_id=p_user_id and guild_id=v_guild_id;
    return jsonb_build_object('recorded',false,'duplicate',true,'best_score',coalesce(v_best,0));
  end if;

  insert into public.guild_competition_scores(
    event_id,guild_id,user_id,best_score,best_kg,pet_uid,pet_id,pet_name,pet_rarity,recorded_at,is_active_member,updated_at
  ) values (
    v_event.id,v_guild_id,p_user_id,v_score,p_pet_kg,p_pet_uid,p_pet_id,p_pet_name,p_pet_rarity,clock_timestamp(),true,clock_timestamp()
  )
  on conflict(event_id,user_id) do update
    set guild_id=excluded.guild_id,best_score=excluded.best_score,best_kg=excluded.best_kg,
        pet_uid=excluded.pet_uid,pet_id=excluded.pet_id,pet_name=excluded.pet_name,
        pet_rarity=excluded.pet_rarity,recorded_at=excluded.recorded_at,
        is_active_member=true,updated_at=clock_timestamp()
    where public.guild_competition_scores.is_active_member
      and excluded.best_score>public.guild_competition_scores.best_score
      and public.guild_competition_scores.guild_id=excluded.guild_id
  returning best_score into v_best;

  if v_best is null then
    select best_score into v_best from public.guild_competition_scores
     where event_id=v_event.id and user_id=p_user_id and guild_id=v_guild_id;
  end if;
  return jsonb_build_object('recorded',true,'best_score',coalesce(v_best,0),'submitted_score',v_score);
end;
$function$;

-- Called only inside the future server-authoritative roll transaction (T-0006).
-- Dice identity and denominator are read from the protected server catalog, never client supplied.
create or replace function private.guild_competition_record_dice_roll(
  p_user_id uuid,
  p_roll_request_id uuid,
  p_dice_id text,
  p_heaven_potion_mode text
)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_event public.guild_competitions%rowtype;
  v_guild_id uuid;
  v_dice record;
  v_inserted boolean := false;
  v_best bigint;
begin
  -- This helper has no EXECUTE grant for authenticated/anon users. It is intended
  -- to be called only by the trusted SECURITY DEFINER roll transaction in T-0006
  -- (or directly by service_role). Do not inspect auth.role() here: nested
  -- SECURITY DEFINER calls retain the caller JWT role even though current_user
  -- is the trusted function owner.
  if p_user_id is null or p_roll_request_id is null or p_dice_id is null
     or length(btrim(p_dice_id))=0 or length(p_dice_id)>80
     or (p_heaven_potion_mode is not null and p_heaven_potion_mode not in ('angel1','angel2','angel3')) then
    raise exception 'invalid_guild_dice_roll' using errcode='22023';
  end if;

  if p_heaven_potion_mode is not null then
    return jsonb_build_object('recorded',false,'reason','heaven_potion_active');
  end if;

  select dice_id,dice_name,denominator
    into v_dice
    from private.pet_fusion_dice_catalog
   where dice_id=p_dice_id;
  if not found then
    raise exception 'unknown_dice_id' using errcode='22023';
  end if;

  select * into v_event
    from public.guild_competitions
   where competition_type='rarest_dice'
     and status='active'
     and (starts_at is null or starts_at<=clock_timestamp())
     and (ends_at is null or ends_at>clock_timestamp())
   order by created_at desc,id desc
   limit 1
   for update;
  if not found then
    return jsonb_build_object('recorded',false,'reason','no_active_rarest_dice_event');
  end if;

  select guild_id into v_guild_id
    from public.guild_members
   where user_id=p_user_id;
  if v_guild_id is null then
    return jsonb_build_object('recorded',false,'reason','not_in_guild');
  end if;

  insert into public.guild_competition_dice_ledger(
    event_id,guild_id,user_id,roll_request_id,dice_id,dice_name,denominator
  ) values (
    v_event.id,v_guild_id,p_user_id,p_roll_request_id,v_dice.dice_id,v_dice.dice_name,v_dice.denominator
  )
  on conflict(event_id,user_id,roll_request_id) do nothing;
  v_inserted := found;

  if not v_inserted then
    select best_denominator into v_best
      from public.guild_competition_scores
     where event_id=v_event.id and user_id=p_user_id and guild_id=v_guild_id;
    return jsonb_build_object('recorded',false,'duplicate',true,'best_denominator',coalesce(v_best,0));
  end if;

  insert into public.guild_competition_scores(
    event_id,guild_id,user_id,best_score,best_kg,best_dice_id,best_dice_name,
    best_denominator,recorded_at,is_active_member,updated_at
  ) values (
    v_event.id,v_guild_id,p_user_id,v_dice.denominator,0,v_dice.dice_id,v_dice.dice_name,
    v_dice.denominator,clock_timestamp(),true,clock_timestamp()
  )
  on conflict(event_id,user_id) do update
    set guild_id=excluded.guild_id,
        best_score=excluded.best_score,
        best_dice_id=excluded.best_dice_id,
        best_dice_name=excluded.best_dice_name,
        best_denominator=excluded.best_denominator,
        recorded_at=excluded.recorded_at,
        is_active_member=true,
        updated_at=clock_timestamp()
    where public.guild_competition_scores.is_active_member
      and public.guild_competition_scores.guild_id=excluded.guild_id
      and excluded.best_denominator>coalesce(public.guild_competition_scores.best_denominator,0)
  returning best_denominator into v_best;

  if v_best is null then
    select best_denominator into v_best
      from public.guild_competition_scores
     where event_id=v_event.id and user_id=p_user_id and guild_id=v_guild_id;
  end if;

  return jsonb_build_object(
    'recorded',true,'best_denominator',coalesce(v_best,0),
    'submitted_denominator',v_dice.denominator
  );
end;
$function$;

revoke all on function private.guild_competition_record_dice_roll(uuid,uuid,text,text) from public,anon,authenticated;
grant usage on schema private to service_role;
grant execute on function private.guild_competition_record_dice_roll(uuid,uuid,text,boolean) to service_role;

-- Do not let the legacy weight-reward settlement distribute the wrong rewards for this mode.
create or replace function private.guild_competition_block_wrong_dice_settlement()
returns trigger
language plpgsql
security definer
set search_path to ''
as $function$
begin
  if new.status='settled' and old.status<>'settled' and new.competition_type='rarest_dice' then
    raise exception 'rarest_dice_reward_settlement_not_ready' using
      errcode='55000',
      detail='Implement and verify the three limited A-pet asset IDs before settling this event.';
  end if;
  return new;
end;
$function$;

drop trigger if exists guild_competition_block_wrong_dice_settlement on public.guild_competitions;
create trigger guild_competition_block_wrong_dice_settlement
before update of status on public.guild_competitions
for each row execute function private.guild_competition_block_wrong_dice_settlement();

revoke all on function private.guild_competition_clear_dice_record_on_reset() from public,anon,authenticated;
revoke all on function private.guild_competition_block_wrong_dice_settlement() from public,anon,authenticated;
