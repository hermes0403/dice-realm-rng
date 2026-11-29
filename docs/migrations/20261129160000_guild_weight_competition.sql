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
returns jsonb language plpgsql volatile security definer set search_path to ''
as $function$
begin
  if auth.role() <> 'service_role' then
    raise exception 'trusted_fusion_service_required' using errcode='42501';
  end if;
  return private.guild_competition_record_score(
    p_user_id,p_pet_uid,p_pet_id,p_pet_name,p_pet_rarity,p_pet_kg
  );
end;
$function$;

revoke all on function private.guild_competition_record_score(uuid,text,text,text,text,numeric) from public,anon,authenticated;
revoke all on function public.guild_competition_record_score(uuid,text,text,text,text,numeric) from public,anon,authenticated;
grant execute on function public.guild_competition_record_score(uuid,text,text,text,text,numeric) to service_role;


-- Server-authoritative pet fusion catalog and transaction receipts.
create table if not exists private.pet_fusion_dice_catalog (
  dice_id text primary key,
  dice_name text not null,
  denominator bigint not null check (denominator>0),
  weather_key text
);
create table if not exists private.pet_fusion_pet_catalog (
  pet_id text primary key,
  pet_name text not null,
  rarity text not null check (rarity in ('common','rare','legendary','mythic','secret','eternal')),
  selection_weight numeric not null check (selection_weight>=0)
);
create table if not exists private.pet_fusion_transactions (
  user_id uuid not null references auth.users(id) on delete cascade,
  request_id uuid not null,
  result jsonb not null,
  created_at timestamptz not null default clock_timestamp(),
  primary key(user_id,request_id)
);
revoke all on table private.pet_fusion_dice_catalog,private.pet_fusion_pet_catalog,private.pet_fusion_transactions from public,anon,authenticated;

insert into private.pet_fusion_dice_catalog(dice_id,dice_name,denominator,weather_key)
values
('d1','初始骰子',2,null),
('d2','微光骰子',4,null),
('d3','潮汐骰子',8,null),
('d4','月影骰子',16,null),
('d5','星塵骰子',32,null),
('d6','霜晶骰子',64,null),
('d7','幻影骰子',128,null),
('d8','雷鳴骰子',256,null),
('d9','深海骰子',512,null),
('d33','萬聖節：深海',2560,null),
('d34','萬聖節：彗星',20500,null),
('d35','萬聖節：星爆',261031,null),
('d36','萬聖節：幽靈之眼',60012,null),
('d10','極光骰子',1024,null),
('d11','裂隙骰子',2048,null),
('d12','彗星骰子',4096,null),
('d13','日冕骰子',8192,null),
('d14','虛空骰子',16384,null),
('d15','時序骰子',32768,null),
('d16','混沌骰子',65536,null),
('d17','天體骰子',131072,null),
('d18','星爆骰子',262144,null),
('d19','維度骰子',524288,null),
('d20','奇點骰子',1048576,null),
('d21','創世骰子',2097152,null),
('d22','永夜骰子',4194304,null),
('d23','終焉骰子',8388608,null),
('d24','原初骰子',33554432,null),
('d25','深紅',10000000,null),
('d26','星核骰子',20480000,null),
('d27','終極界限骰子',49999999,null),
('d28','裂光骰子',2500,null),
('d29','時空座標骰子',99999,null),
('d30','超新星骰子',1000000,null),
('d31','異常座標骰子',24681012,null),
('d32','骰界核心',75000000,null),
('d37','雨滴骰子',500,'rain'),
('d38','細雨骰子',2308,'rain'),
('d39','雨幕骰子',9800,'rain'),
('d40','天瀑骰子',85500,'rain'),
('d41','初雪骰子',555,'snow'),
('d42','冰晶骰子',5300,'snow'),
('d43','暴雪骰子',9150,'snow'),
('d44','極寒骰子',54005,'snow'),
('d45','電弧骰子',700,'thunder'),
('d46','雷鳴骰子',1480,'thunder'),
('d47','雷暴骰子',7560,'thunder'),
('d48','天罰骰子',35800,'thunder'),
('d49','神雷骰子',70500,'thunder'),
('d50','晶露骰子',960,'crystal'),
('d51','紫晶骰子',1780,'crystal'),
('d52','稜光骰子',6223,'crystal'),
('d53','星晶骰子',11111,'crystal'),
('d54','餘燼骰子',1111,'hell'),
('d55','煉火骰子',2222,'hell'),
('d56','深獄骰子',5555,'hell'),
('d57','煉獄核心',8282,'hell'),
('d58','星雲骰子',6000000,null),
('d59','超界骰子',60000000,null),
('d60','晶耀核心',17100,'crystal'),
('d61','熾獄之心',15222,'hell'),
('d62','永霜核心',34321,'snow'),
('d63','深雨之核',62200,'rain'),
('d64','錯誤代碼',100000000,null),
('d65','異常殘響',7777777,null),
('d66','系統崩解',25000000,null),
('d67','虛空漏洞',800000,null),
('d68','星界殘片',24888888,null),
('d69','深空裂隙',8050000,null),
('d70','永劫核心',110050000,null),
('d71','量子悖論',8255000,null),
('d72','原初之眼',974000,null)
on conflict(dice_id) do update set
  dice_name=excluded.dice_name,denominator=excluded.denominator,weather_key=excluded.weather_key;

insert into private.pet_fusion_pet_catalog(pet_id,pet_name,rarity,selection_weight)
values
('c1','灰狼幼崽','common',15),
('c2','暮色狐','common',15),
('c3','暗羽烏鴉','common',15),
('c4','影紋貓','common',14),
('c5','岩甲龜','common',12),
('c6','霧林鹿','common',11),
('c7','鐵喙鷹','common',9),
('c8','洞穴蝙蝠','common',5),
('r1','霜痕狼','rare',15),
('r2','雷翼鴉','rare',15),
('r3','星尾狐','rare',14),
('r5','冰棘鹿','rare',12),
('r6','電弧獵犬','rare',10),
('r7','深淵魟','rare',9),
('r8','月環貓頭鷹','rare',7),
('r9','晶角山羊','rare',5),
('l2','耀日鳳凰','legendary',15),
('l3','星冠神鹿','legendary',14),
('l4','黃金機龍','legendary',13),
('l5','裂空獅鷲','legendary',12),
('l6','永夜巨蛇','legendary',10),
('l7','熔核巨鷹','legendary',9),
('l8','時序獵犬','legendary',7),
('l9','極光天馬','legendary',5),
('m1','赤白天龍','mythic',15),
('m3','混沌天狼','mythic',14),
('m4','天隕白虎','mythic',13),
('m5','創世神鹿','mythic',12),
('m6','深空巨龍','mythic',10),
('m7','紅月天鯨','mythic',9),
('m8','萬象玄龜','mythic',7),
('m9','時空九尾','mythic',5),
('s1','星界之狼','secret',25),
('s2','無序之龍','secret',22),
('s3','終焉渡鴉','secret',18),
('s4','永寂環蛇','secret',15),
('s5','虛無君王','secret',12),
('s6','原初奇點','secret',8),
('eternal_dawn_guardian','曙光守望者','eternal',60),
('eternal_starwish_deer','星願靈鹿','eternal',40)
on conflict(pet_id) do update set
  pet_name=excluded.pet_name,rarity=excluded.rarity,selection_weight=excluded.selection_weight;

create or replace function private.perform_pet_fusion(
  p_dice_id_a text,p_dice_id_b text,p_request_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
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

  select q.tier into v_tier
    from (
      select tier,min_den,max_den from public.pet_fusion_odds
      union all values
        (10,1100001::bigint,5000001::bigint),
        (11,5000002::bigint,10000000::bigint),
        (12,10000001::bigint,25000000::bigint),
        (13,25000001::bigint,40000000::bigint),
        (14,40000001::bigint,60000000::bigint),
        (15,60000001::bigint,80000000::bigint),
        (16,80000001::bigint,100000000::bigint),
        (17,100000001::bigint,119999999::bigint),
        (18,120000000::bigint,null::bigint)
    ) q
   where v_den_sum>=q.min_den and (q.max_den is null or v_den_sum<=q.max_den)
   order by q.tier
   limit 1;
  if v_tier is null then raise exception 'fusion_tier_not_found' using errcode='22023'; end if;

  if v_tier<=9 then
    select rates into v_rates from public.pet_fusion_odds where tier=v_tier;
  else
    v_rates := case v_tier
      when 10 then '{"common":0,"rare":0,"legendary":70,"mythic":27.95,"secret":2,"eternal":0.05}'::jsonb
      when 11 then '{"common":0,"rare":0,"legendary":63,"mythic":30.9,"secret":6,"eternal":0.1}'::jsonb
      when 12 then '{"common":0,"rare":0,"legendary":52,"mythic":32,"secret":15,"eternal":1}'::jsonb
      when 13 then '{"common":0,"rare":0,"legendary":20,"mythic":38,"secret":37,"eternal":5}'::jsonb
      when 14 then '{"common":0,"rare":0,"legendary":0,"mythic":40,"secret":53,"eternal":7}'::jsonb
      when 15 then '{"common":0,"rare":0,"legendary":0,"mythic":8,"secret":80,"eternal":12}'::jsonb
      when 16 then '{"common":0,"rare":0,"legendary":0,"mythic":1,"secret":50,"eternal":49}'::jsonb
      when 17 then '{"common":0,"rare":0,"legendary":0,"mythic":0,"secret":5,"eternal":95}'::jsonb
      else '{"common":0,"rare":0,"legendary":0,"mythic":0,"secret":0,"eternal":100}'::jsonb
    end;
  end if;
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
    from private.pet_fusion_pet_catalog
   where rarity=v_rarity;
  if coalesce(v_total_weight,0)<=0 then raise exception 'fusion_pet_pool_empty' using errcode='55000'; end if;
  v_roll := random()*v_total_weight;
  select pet_id,pet_name into v_pet_id,v_pet_name
    from (
      select pet_id,pet_name,
             sum(selection_weight) over(order by pet_id) as cumulative_weight
        from private.pet_fusion_pet_catalog
       where rarity=v_rarity
    ) pool
   where pool.cumulative_weight>v_roll
   order by pool.cumulative_weight
   limit 1;
  if v_pet_id is null then raise exception 'fusion_pet_selection_failed' using errcode='55000'; end if;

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
  v_auto_sell := (v_save->'petAutoSellRarities'->>v_rarity)='true' and v_rarity not in ('secret','eternal');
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
       where split_part(x.lock_key,':',2) ~ '^[0-9]+
    v_count := greatest(0,coalesce(nullif(v_bag->>v_dice_id,'')::numeric,0)::integer);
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
$function$;

create or replace function public.perform_pet_fusion(
  p_dice_id_a text,p_dice_id_b text,p_request_id uuid
)
returns jsonb
language sql
volatile
security definer
set search_path to ''
as $function$
  select private.perform_pet_fusion(p_dice_id_a,p_dice_id_b,p_request_id);
$function$;

revoke all on function private.perform_pet_fusion(text,text,uuid) from public,anon,authenticated;
revoke all on function public.perform_pet_fusion(text,text,uuid) from public,anon;
grant execute on function public.perform_pet_fusion(text,text,uuid) to authenticated;


-- Fusion logs and competition records must originate from the trusted fusion RPC.
drop policy if exists "Players can insert own pet fusion logs" on public.pet_fusion_logs;
revoke insert on table public.pet_fusion_logs from anon,authenticated;

         and (v_bag->>split_part(x.lock_key,':',1)) is not null
         and split_part(x.lock_key,':',2)::integer>=0
         and split_part(x.lock_key,':',2)::integer<greatest(0,coalesce((v_bag->>split_part(x.lock_key,':',1))::numeric,0)::integer)
       group by split_part(x.lock_key,':',1),split_part(x.lock_key,':',2)
    ) norm;
  foreach v_dice_id in array v_dice_ids loop
    v_count := greatest(0,coalesce(nullif(v_bag->>v_dice_id,'')::numeric,0)::integer);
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
$function$;

create or replace function public.perform_pet_fusion(
  p_dice_id_a text,p_dice_id_b text,p_request_id uuid
)
returns jsonb
language sql
volatile
security definer
set search_path to ''
as $function$
  select private.perform_pet_fusion(p_dice_id_a,p_dice_id_b,p_request_id);
$function$;

revoke all on function private.perform_pet_fusion(text,text,uuid) from public,anon,authenticated;
revoke all on function public.perform_pet_fusion(text,text,uuid) from public,anon;
grant execute on function public.perform_pet_fusion(text,text,uuid) to authenticated;


-- Fusion logs and competition records must originate from the trusted fusion RPC.
drop policy if exists "Players can insert own pet fusion logs" on public.pet_fusion_logs;
revoke insert on table public.pet_fusion_logs from anon,authenticated;
