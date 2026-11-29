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

  return jsonb_build_object(
    'event', v_event_json,
    'guild', v_guild,
    'personal', coalesce(v_personal, jsonb_build_object('best_score', 0, 'best_kg', 0)),
    'guild_total_score', v_total,
    'members', v_members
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
  v_result jsonb;
begin
  if v_uid is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;

  select e.id into v_event_id
    from public.guild_competitions e
   where e.status in ('active','settled')
   order by e.created_at desc, e.id desc
   limit 1;

  if v_event_id is null then return '[]'::jsonb; end if;

  select coalesce(jsonb_agg(jsonb_build_object(
    'rank', null,
    'guild_name', ranked.guild_name,
    'member_count', ranked.member_count,
    'total_score', ranked.total_score
  ) order by ranked.total_score desc, ranked.guild_name asc), '[]'::jsonb)
    into v_result
    from (
      select g.name as guild_name,
             count(s.user_id)::integer as member_count,
             coalesce(sum(s.best_score), 0) as total_score
        from public.guilds g
        left join public.guild_competition_scores s
          on s.guild_id = g.id
         and s.event_id = v_event_id
         and s.is_active_member
       group by g.id, g.name
    ) ranked;

  return v_result;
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
