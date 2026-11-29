-- T-0169: Guild weight competition storage and read-only RPC surface.
-- This migration is source-only until the owner authorizes deployment.
create schema if not exists private;
revoke all on schema private from public, anon;
grant usage on schema private to authenticated;

create table if not exists public.guild_competitions (
  id uuid primary key default gen_random_uuid(),
  title text not null default '公會重量競賽',
  status text not null default 'draft'
    check (status in ('draft','scheduled','active','settled','cancelled')),
  starts_at timestamptz,
  ends_at timestamptz,
  settled_at timestamptz,
  created_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  constraint guild_competitions_time_order check (
    starts_at is null or ends_at is null or ends_at > starts_at
  )
);

create unique index if not exists guild_competitions_one_open_event_idx
  on public.guild_competitions ((true))
  where status in ('scheduled','active');

create table if not exists public.guild_competition_scores (
  event_id uuid not null references public.guild_competitions(id) on delete cascade,
  guild_id uuid not null references public.guilds(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  best_score numeric(30,3) not null default 0 check (best_score >= 0),
  best_kg numeric(20,3) not null default 0 check (best_kg >= 0),
  pet_uid text,
  pet_id text,
  pet_name text,
  pet_rarity text,
  recorded_at timestamptz,
  is_active_member boolean not null default true,
  updated_at timestamptz not null default now(),
  primary key (event_id, user_id)
);

create index if not exists guild_competition_scores_guild_idx
  on public.guild_competition_scores (event_id, guild_id, is_active_member, best_score desc);

create table if not exists public.guild_competition_reward_grants (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references public.guild_competitions(id) on delete cascade,
  guild_id uuid not null references public.guilds(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  final_rank integer not null check (final_rank >= 1),
  reward_key text not null,
  reward_payload jsonb not null default '{}'::jsonb,
  granted_at timestamptz not null default now(),
  unique (event_id, user_id, reward_key)
);

alter table public.guild_competitions enable row level security;
alter table public.guild_competition_scores enable row level security;
alter table public.guild_competition_reward_grants enable row level security;
revoke all on table public.guild_competitions, public.guild_competition_scores,
  public.guild_competition_reward_grants from anon, authenticated;

create or replace function private.guild_competition_sync_membership()
returns trigger
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_event record;
begin
  if tg_op = 'DELETE' then
    update public.guild_competition_scores s
       set best_score = 0,
           best_kg = 0,
           pet_uid = null,
           pet_id = null,
           pet_name = null,
           pet_rarity = null,
           recorded_at = null,
           is_active_member = false,
           updated_at = clock_timestamp()
      from public.guild_competitions e
     where s.event_id = e.id
       and s.user_id = old.user_id
       and s.guild_id = old.guild_id
       and e.status in ('scheduled','active')
       and (e.ends_at is null or e.ends_at > clock_timestamp());
    return old;
  end if;

  for v_event in
    select e.id
      from public.guild_competitions e
     where e.status in ('scheduled','active')
       and (e.ends_at is null or e.ends_at > clock_timestamp())
  loop
    insert into public.guild_competition_scores (
      event_id, guild_id, user_id, best_score, best_kg,
      pet_uid, pet_id, pet_name, pet_rarity, recorded_at,
      is_active_member, updated_at
    ) values (
      v_event.id, new.guild_id, new.user_id, 0, 0,
      null, null, null, null, null, true, clock_timestamp()
    )
    on conflict (event_id, user_id) do update
      set guild_id = excluded.guild_id,
          best_score = 0,
          best_kg = 0,
          pet_uid = null,
          pet_id = null,
          pet_name = null,
          pet_rarity = null,
          recorded_at = null,
          is_active_member = true,
          updated_at = clock_timestamp();
  end loop;
  return new;
end;
$function$;

drop trigger if exists guild_competition_member_insert on public.guild_members;
create trigger guild_competition_member_insert
after insert on public.guild_members
for each row execute function private.guild_competition_sync_membership();

drop trigger if exists guild_competition_member_delete on public.guild_members;
create trigger guild_competition_member_delete
after delete on public.guild_members
for each row execute function private.guild_competition_sync_membership();

create or replace function private.guild_competition_seed_members()
returns trigger
language plpgsql
security definer
set search_path to ''
as $function$
begin
  if new.status in ('scheduled','active') then
    insert into public.guild_competition_scores (
      event_id, guild_id, user_id, best_score, best_kg,
      is_active_member, updated_at
    )
    select new.id, m.guild_id, m.user_id, 0, 0, true, clock_timestamp()
      from public.guild_members m
    on conflict (event_id, user_id) do nothing;
  end if;
  return new;
end;
$function$;

drop trigger if exists guild_competition_seed_members on public.guild_competitions;
create trigger guild_competition_seed_members
after insert or update of status on public.guild_competitions
for each row execute function private.guild_competition_seed_members();

create or replace function private.guild_competition_get_overview()
returns jsonb
language plpgsql
stable
security definer
set search_path to ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_event public.guild_competitions%rowtype;
  v_event_json jsonb := null;
  v_guild_id uuid;
  v_guild jsonb := null;
  v_personal jsonb := jsonb_build_object('best_score', 0, 'best_kg', 0);
  v_members jsonb := '[]'::jsonb;
  v_total numeric := 0;
  v_pending_rewards integer := 0;
begin
  if v_uid is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;

  select * into v_event
    from public.guild_competitions e
   where e.status in ('scheduled','active','settled')
   order by e.created_at desc, e.id desc
   limit 1;

  if v_event.id is not null then
    v_event_json := jsonb_build_object(
      'id', v_event.id,
      'title', v_event.title,
      'status', case
        when v_event.status = 'settled' then 'settled'
        when v_event.starts_at is not null and clock_timestamp() < v_event.starts_at then 'scheduled'
        when v_event.ends_at is not null and clock_timestamp() >= v_event.ends_at then 'ended'
        else 'active'
      end,
      'starts_at', v_event.starts_at,
      'ends_at', v_event.ends_at,
      'settled_at', v_event.settled_at
    );
  end if;

  select m.guild_id into v_guild_id
    from public.guild_members m
   where m.user_id = v_uid;

  if v_guild_id is not null then
    select jsonb_build_object(
      'id', g.id,
      'name', g.name,
      'member_count', (select count(*)::integer from public.guild_members gm where gm.guild_id = g.id)
    ) into v_guild
      from public.guilds g
     where g.id = v_guild_id;

    if v_event.id is not null then
      select jsonb_build_object(
        'best_score', s.best_score,
        'best_kg', s.best_kg,
        'pet_id', s.pet_id,
        'pet_name', s.pet_name,
        'pet_rarity', s.pet_rarity,
        'recorded_at', s.recorded_at
      ) into v_personal
        from public.guild_competition_scores s
       where s.event_id = v_event.id
         and s.user_id = v_uid
         and s.guild_id = v_guild_id
         and s.is_active_member;

      select coalesce(sum(s.best_score), 0) into v_total
        from public.guild_competition_scores s
       where s.event_id = v_event.id
         and s.guild_id = v_guild_id
         and s.is_active_member;

      select coalesce(jsonb_agg(jsonb_build_object(
        'username', coalesce(pp.username, '玩家'),
        'best_score', s.best_score,
        'best_kg', s.best_kg,
        'pet_name', s.pet_name,
        'pet_rarity', s.pet_rarity
      ) order by s.best_score desc, pp.username asc), '[]'::jsonb)
        into v_members
        from public.guild_competition_scores s
        left join public.player_profiles pp on pp.user_id = s.user_id
       where s.event_id = v_event.id
         and s.guild_id = v_guild_id
         and s.is_active_member;
    end if;
  end if;

  select count(*)::integer into v_pending_rewards
    from public.guild_competition_reward_grants
   where user_id=v_uid and claimed_at is null;

  return jsonb_build_object(
    'event', v_event_json,
    'guild', v_guild,
    'personal', coalesce(v_personal, jsonb_build_object('best_score', 0, 'best_kg', 0)),
    'guild_total_score', v_total,
    'members', v_members,
    'pending_rewards_count', v_pending_rewards
  );
end;
$function$;

create or replace function private.guild_competition_get_ranking()
returns jsonb
language plpgsql
stable
security definer
set search_path to ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_event_id uuid;
  v_my_guild_id uuid;
  v_guilds jsonb := '[]'::jsonb;
  v_my_members jsonb := '[]'::jsonb;
begin
  if v_uid is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;

  select e.id into v_event_id
    from public.guild_competitions e
   where e.status in ('active','settled')
   order by e.created_at desc, e.id desc
   limit 1;

  select gm.guild_id into v_my_guild_id
    from public.guild_members gm
   where gm.user_id=v_uid;

  if v_event_id is null then
    return jsonb_build_object('guilds','[]'::jsonb,'my_guild_id',v_my_guild_id,'my_guild_members','[]'::jsonb);
  end if;

  with guild_totals as (
    select g.id,g.name,
           count(s.user_id)::integer as member_count,
           coalesce(sum(s.best_score) filter(where s.is_active_member),0) as total_score
      from public.guilds g
      left join public.guild_competition_scores s
        on s.guild_id=g.id and s.event_id=v_event_id and s.is_active_member
     group by g.id,g.name
  ), ranked as (
    select gt.*,
           rank() over(order by gt.total_score desc) as competition_rank
      from guild_totals gt
  )
  select coalesce(jsonb_agg(jsonb_build_object(
    'rank',r.competition_rank,
    'guild_id',r.id,
    'guild_name',r.name,
    'member_count',r.member_count,
    'total_score',r.total_score,
    'is_my_guild',r.id=v_my_guild_id
  ) order by r.total_score desc,r.name asc),'[]'::jsonb)
    into v_guilds
    from ranked r;

  if v_my_guild_id is not null then
    select coalesce(jsonb_agg(jsonb_build_object(
      'username',coalesce(pp.username,'玩家'),
      'best_score',s.best_score,
      'best_kg',s.best_kg,
      'pet_name',s.pet_name,
      'pet_rarity',s.pet_rarity
    ) order by s.best_score desc,pp.username asc),'[]'::jsonb)
      into v_my_members
      from public.guild_competition_scores s
      left join public.player_profiles pp on pp.user_id=s.user_id
     where s.event_id=v_event_id
       and s.guild_id=v_my_guild_id
       and s.is_active_member;
  end if;

  return jsonb_build_object(
    'guilds',v_guilds,
    'my_guild_id',v_my_guild_id,
    'my_guild_members',v_my_members
  );
end;
$function$;

create or replace function public.guild_competition_get_overview()
returns jsonb
language sql
stable
security definer
set search_path to ''
as $function$
  select private.guild_competition_get_overview();
$function$;

create or replace function public.guild_competition_get_ranking()
returns jsonb
language sql
stable
security definer
set search_path to ''
as $function$
  select private.guild_competition_get_ranking();
$function$;

revoke all on function private.guild_competition_sync_membership() from public, anon, authenticated;
revoke all on function private.guild_competition_seed_members() from public, anon, authenticated;
revoke all on function private.guild_competition_get_overview() from public, anon, authenticated;
revoke all on function private.guild_competition_get_ranking() from public, anon, authenticated;
revoke all on function public.guild_competition_get_overview() from public, anon;
revoke all on function public.guild_competition_get_ranking() from public, anon;
grant execute on function public.guild_competition_get_overview() to authenticated;
grant execute on function public.guild_competition_get_ranking() to authenticated;


-- Owner-controlled event lifecycle. End time is explicitly supplied; no duration is assumed.
alter table public.guild_competition_reward_grants
  add column if not exists claimed_at timestamptz;

create or replace function private.guild_competition_start(p_ends_at timestamptz)
returns jsonb
language plpgsql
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
  if p_ends_at is null or p_ends_at <= v_now then
    raise exception '請設定晚於現在的競賽結束時間' using errcode='22023';
  end if;
  if exists (
    select 1 from public.guild_competitions e
     where e.status in ('scheduled','active')
       and (e.ends_at is null or e.ends_at > v_now)
  ) then
    raise exception '已有尚未結束的公會競賽' using errcode='23505';
  end if;
  insert into public.guild_competitions(title,status,starts_at,ends_at,created_by)
  values ('公會重量競賽','active',v_now,p_ends_at,auth.uid())
  returning * into v_event;
  return jsonb_build_object('id',v_event.id,'status',v_event.status,
    'starts_at',v_event.starts_at,'ends_at',v_event.ends_at);
end;
$function$;

create or replace function private.guild_competition_settle(p_event_id uuid)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_event public.guild_competitions%rowtype;
  v_grants integer := 0;
begin
  if auth.uid() is null
     or lower(coalesce(auth.jwt()->>'email','')) <> 'toby110403@gmail.com' then
    raise exception 'admin_required' using errcode='42501';
  end if;
  select * into v_event
    from public.guild_competitions
   where id=p_event_id
   for update;
  if not found then raise exception 'competition_not_found' using errcode='P0002'; end if;
  if v_event.status='settled' then
    return jsonb_build_object('success',true,'already_settled',true,'event_id',v_event.id);
  end if;
  if v_event.status not in ('active','scheduled')
     or v_event.ends_at is null
     or v_event.ends_at > clock_timestamp() then
    raise exception 'competition_not_ended' using errcode='55000';
  end if;

  with guild_totals as (
    select g.id as guild_id, coalesce(sum(s.best_score) filter(where s.is_active_member),0) as total_score
      from public.guilds g
      left join public.guild_competition_scores s
        on s.guild_id=g.id and s.event_id=v_event.id and s.is_active_member
     group by g.id
  ), ranked as (
    select guild_id, rank() over(order by total_score desc) as final_rank
      from guild_totals
  ), reward_items as (
    select r.guild_id,r.final_rank,m.user_id,
           item.reward_key,item.reward_payload
      from ranked r
      join public.guild_members m on m.guild_id=r.guild_id
      cross join lateral (
        select 'lion_king_golden'::text as reward_key,
               jsonb_build_object('pet_id','lion_king_mythic','variant','golden','kg',1) as reward_payload
         where r.final_rank=1
        union all
        select 'angel2',jsonb_build_object('potion_id','angel2','amount',1)
         where r.final_rank in (1,2,3)
        union all
        select 'luck3',jsonb_build_object('potion_id','luck3','amount',1)
         where r.final_rank >= 1
        union all
        select 'lion_king',jsonb_build_object('pet_id','lion_king_mythic','variant',null,'kg',1)
         where r.final_rank=2
        union all
        select 'angel1',jsonb_build_object('potion_id','angel1','amount',1)
         where r.final_rank >= 4
      ) item
  ), inserted as (
    insert into public.guild_competition_reward_grants(
      event_id,guild_id,user_id,final_rank,reward_key,reward_payload
    )
    select v_event.id,guild_id,user_id,final_rank,reward_key,reward_payload
      from reward_items
    on conflict(event_id,user_id,reward_key) do nothing
    returning id
  )
  select count(*)::integer into v_grants from inserted;

  update public.guild_competitions
     set status='settled',settled_at=clock_timestamp()
   where id=v_event.id;

  return jsonb_build_object('success',true,'event_id',v_event.id,'new_reward_grants',v_grants);
end;
$function$;

create or replace function private.guild_competition_claim_rewards()
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_reward public.guild_competition_reward_grants%rowtype;
  v_save jsonb;
  v_pets jsonb;
  v_discovered jsonb;
  v_pet_uid text;
  v_potion_id text;
  v_amount integer;
  v_claimed integer := 0;
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='28000'; end if;

  for v_reward in
    select * from public.guild_competition_reward_grants
     where user_id=v_uid and claimed_at is null
     order by granted_at,id
     for update
  loop
    if v_reward.reward_key in ('angel1','angel2','luck3') then
      v_potion_id := v_reward.reward_key;
      v_amount := greatest(1,coalesce((v_reward.reward_payload->>'amount')::integer,1));
      insert into public.player_grants(user_id) values(v_uid) on conflict(user_id) do nothing;
      update public.player_grants
         set angel1_total=angel1_total+case when v_potion_id='angel1' then v_amount else 0 end,
             angel2_total=angel2_total+case when v_potion_id='angel2' then v_amount else 0 end,
             luck3_total=luck3_total+case when v_potion_id='luck3' then v_amount else 0 end,
             updated_at=clock_timestamp()
       where user_id=v_uid;
    elsif v_reward.reward_key in ('lion_king','lion_king_golden') then
      select save_data into v_save
        from public.game_saves
       where user_id=v_uid
       for update;
      if not found then raise exception '請先建立雲端存檔再領取獅子王' using errcode='P0002'; end if;
      v_pets := case when jsonb_typeof(v_save->'pets')='array' then v_save->'pets' else '[]'::jsonb end;
      if jsonb_array_length(v_pets)>=20 then
        raise exception '寵物背包已滿，請先空出一格再領取獅子王' using errcode='22023';
      end if;
      v_pet_uid := 'guild-reward-'||v_reward.id::text;
      if not exists (
        select 1 from jsonb_array_elements(v_pets) as pet(value)
         where pet.value->>'uid'=v_pet_uid
      ) then
        v_pets := v_pets || jsonb_build_array(jsonb_build_object(
          'uid',v_pet_uid,
          'id','lion_king_mythic',
          'createdAt',clock_timestamp(),
          'kg',1,
          'variant',case when v_reward.reward_key='lion_king_golden' then 'golden' else null end,
          'mutation',null
        ));
        v_discovered := case when jsonb_typeof(v_save->'petDiscovered')='object'
          then v_save->'petDiscovered' else '{}'::jsonb end;
        v_discovered := jsonb_set(v_discovered,'{lion_king_mythic}','true'::jsonb,true);
        v_save := jsonb_set(v_save,'{pets}',v_pets,true);
        v_save := jsonb_set(v_save,'{petDiscovered}',v_discovered,true);
        update public.game_saves
           set save_data=v_save,updated_at=clock_timestamp()
         where user_id=v_uid;
      end if;
    else
      raise exception 'unknown_guild_competition_reward' using errcode='22023';
    end if;

    update public.guild_competition_reward_grants
       set claimed_at=clock_timestamp()
     where id=v_reward.id and user_id=v_uid and claimed_at is null;
    if found then v_claimed:=v_claimed+1; end if;
  end loop;

  return jsonb_build_object('success',true,'claimed_count',v_claimed);
end;
$function$;

create or replace function public.admin_start_guild_competition(p_ends_at timestamptz)
returns jsonb language sql volatile security definer set search_path to ''
as $function$ select private.guild_competition_start(p_ends_at); $function$;

create or replace function public.admin_settle_guild_competition(p_event_id uuid)
returns jsonb language sql volatile security definer set search_path to ''
as $function$ select private.guild_competition_settle(p_event_id); $function$;

create or replace function public.guild_competition_claim_rewards()
returns jsonb language sql volatile security definer set search_path to ''
as $function$ select private.guild_competition_claim_rewards(); $function$;

revoke all on function private.guild_competition_start(timestamptz) from public,anon,authenticated;
revoke all on function private.guild_competition_settle(uuid) from public,anon,authenticated;
revoke all on function private.guild_competition_claim_rewards() from public,anon,authenticated;
revoke all on function public.admin_start_guild_competition(timestamptz) from public,anon;
revoke all on function public.admin_settle_guild_competition(uuid) from public,anon;
revoke all on function public.guild_competition_claim_rewards() from public,anon;
grant execute on function public.admin_start_guild_competition(timestamptz) to authenticated;
grant execute on function public.admin_settle_guild_competition(uuid) to authenticated;
grant execute on function public.guild_competition_claim_rewards() to authenticated;


-- Only a trusted server-side fusion transaction may submit a pet result for scoring.
create table if not exists public.guild_competition_fusion_ledger (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references public.guild_competitions(id) on delete cascade,
  guild_id uuid not null references public.guilds(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  pet_uid text not null,
  pet_id text not null,
  pet_name text not null,
  pet_rarity text not null check (pet_rarity in ('common','rare','legendary','mythic','secret','eternal')),
  pet_kg numeric(20,3) not null check (pet_kg > 0),
  score numeric(30,3) not null check (score > 0),
  created_at timestamptz not null default clock_timestamp(),
  unique(event_id,user_id,pet_uid)
);
create index if not exists guild_competition_fusion_ledger_guild_idx
  on public.guild_competition_fusion_ledger(event_id,guild_id,created_at desc);
alter table public.guild_competition_fusion_ledger enable row level security;
revoke all on table public.guild_competition_fusion_ledger from anon,authenticated;
grant usage on schema private to service_role;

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
  if auth.role() <> 'service_role' then
    raise exception 'trusted_fusion_service_required' using errcode='42501';
  end if;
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
     and (starts_at is null or starts_at<=clock_timestamp())
     and (ends_at is null or ends_at>clock_timestamp())
   order by created_at desc,id desc
   limit 1
   for update;
  if not found then return jsonb_build_object('recorded',false,'reason','no_active_event'); end if;

  select guild_id into v_guild_id
    from public.guild_members
   where user_id=p_user_id;
  if v_guild_id is null then return jsonb_build_object('recorded',false,'reason','not_in_guild'); end if;

  v_multiplier := case p_pet_rarity
    when 'common' then 1
    when 'rare' then 1.2
    when 'legendary' then 1.4
    when 'mythic' then 2
    when 'secret' then 3
    when 'eternal' then 5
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
    select best_score into v_best
      from public.guild_competition_scores
     where event_id=v_event.id and user_id=p_user_id and guild_id=v_guild_id;
    return jsonb_build_object('recorded',false,'duplicate',true,'best_score',coalesce(v_best,0));
  end if;

  insert into public.guild_competition_scores(
    event_id,guild_id,user_id,best_score,best_kg,pet_uid,pet_id,pet_name,pet_rarity,recorded_at,is_active_member,updated_at
  ) values (
    v_event.id,v_guild_id,p_user_id,v_score,p_pet_kg,p_pet_uid,p_pet_id,p_pet_name,p_pet_rarity,clock_timestamp(),true,clock_timestamp()
  )
  on conflict(event_id,user_id) do update
    set guild_id=excluded.guild_id,
        best_score=excluded.best_score,
        best_kg=excluded.best_kg,
        pet_uid=excluded.pet_uid,
        pet_id=excluded.pet_id,
        pet_name=excluded.pet_name,
        pet_rarity=excluded.pet_rarity,
        recorded_at=excluded.recorded_at,
        is_active_member=true,
        updated_at=clock_timestamp()
    where public.guild_competition_scores.is_active_member
      and excluded.best_score>public.guild_competition_scores.best_score
      and public.guild_competition_scores.guild_id=excluded.guild_id
  returning best_score into v_best;

  if v_best is null then
    select best_score into v_best
      from public.guild_competition_scores
     where event_id=v_event.id and user_id=p_user_id and guild_id=v_guild_id;
  end if;
  return jsonb_build_object('recorded',true,'best_score',coalesce(v_best,0),'submitted_score',v_score);
end;
$function$;

create or replace function public.guild_competition_record_score(
  p_user_id uuid,p_pet_uid text,p_pet_id text,p_pet_name text,p_pet_rarity text,p_pet_kg numeric
)
returns jsonb language sql volatile security definer set search_path to ''
as $function$
  select private.guild_competition_record_score(
    p_user_id,p_pet_uid,p_pet_id,p_pet_name,p_pet_rarity,p_pet_kg
  );
$function$;

revoke all on function private.guild_competition_record_score(uuid,text,text,text,text,numeric) from public,anon,authenticated;
revoke all on function public.guild_competition_record_score(uuid,text,text,text,text,numeric) from public,anon,authenticated;
grant execute on function public.guild_competition_record_score(uuid,text,text,text,text,numeric) to service_role;
