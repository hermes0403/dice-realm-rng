-- T-0221 reward settlement for the rarest-dice competition.
-- The scoring readiness gate remains false until T-0006 trusted roll wiring is deployed.
-- This migration does not alter or rewrite legacy weight-competition rewards.

create table if not exists private.guild_competition_readiness (
  singleton boolean primary key default true check (singleton),
  rarest_dice_scoring_ready boolean not null default false,
  updated_at timestamptz not null default clock_timestamp()
);
alter table private.guild_competition_readiness enable row level security;
revoke all on table private.guild_competition_readiness from public, anon, authenticated;
insert into private.guild_competition_readiness(singleton,rarest_dice_scoring_ready)
values(true,false)
on conflict(singleton) do nothing;

-- Only trusted server-side code may open the scoring gate after the complete roll
-- transaction, potion qualification and idempotency tests have been verified.
create or replace function private.set_rarest_dice_scoring_ready(p_ready boolean)
returns void
language plpgsql
security definer
set search_path to ''
as $function$
begin
  if p_ready is null then
    raise exception 'readiness_value_required' using errcode='22023';
  end if;
  update private.guild_competition_readiness
     set rarest_dice_scoring_ready=p_ready,updated_at=clock_timestamp()
   where singleton=true;
  if not found then
    insert into private.guild_competition_readiness(singleton,rarest_dice_scoring_ready)
    values(true,p_ready);
  end if;
end;
$function$;
revoke all on function private.set_rarest_dice_scoring_ready(boolean) from public,anon,authenticated;
grant execute on function private.set_rarest_dice_scoring_ready(boolean) to service_role;

-- Replace the earlier permanent false gate with a server-owned readiness flag.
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
  v_ready boolean := false;
begin
  if auth.uid() is null
     or lower(coalesce(auth.jwt()->>'email','')) <> 'toby110403@gmail.com' then
    raise exception 'admin_required' using errcode='42501';
  end if;
  if p_competition_type is distinct from 'rarest_dice' then
    raise exception 'unsupported_competition_type' using errcode='22023';
  end if;
  select rarest_dice_scoring_ready into v_ready
    from private.guild_competition_readiness where singleton=true;
  if not coalesce(v_ready,false) then
    raise exception 'rarest_dice_scoring_not_ready' using
      errcode='55000',
      detail='T-0006 trusted roll and potion qualification integration has not been enabled.';
  end if;
  if p_ends_at is null or p_ends_at <= v_now then
    raise exception '請設定晚於現在的競賽結束時間' using errcode='22023';
  end if;
  if exists(select 1 from public.guild_competitions where status in ('scheduled','active')) then
    raise exception '已有尚未結束的公會競賽' using errcode='23505';
  end if;

  insert into public.guild_competitions(title,status,starts_at,ends_at,created_by,competition_type)
  values('公會稀有骰子競賽','active',v_now,p_ends_at,auth.uid(),'rarest_dice')
  returning * into v_event;

  return jsonb_build_object(
    'id',v_event.id,'status',v_event.status,
    'starts_at',v_event.starts_at,'ends_at',v_event.ends_at,
    'competition_type',v_event.competition_type
  );
end;
$function$;
revoke all on function public.admin_start_guild_competition(timestamptz,text) from public,anon;
grant execute on function public.admin_start_guild_competition(timestamptz,text) to authenticated;

create or replace function private.guild_competition_get_overview_rarest()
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
  v_ready boolean := false;
begin
  select rarest_dice_scoring_ready into v_ready
    from private.guild_competition_readiness where singleton=true;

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
  return v_data || jsonb_build_object('rarest_dice_scoring_ready',coalesce(v_ready,false));
end;
$function$;

revoke all on function private.guild_competition_get_overview_rarest() from public,anon,authenticated;
create or replace function public.guild_competition_get_overview()
returns jsonb
language sql
stable
security definer
set search_path to ''
as $function$
  select private.guild_competition_get_overview_rarest();
$function$;
revoke all on function public.guild_competition_get_overview() from public,anon;
grant execute on function public.guild_competition_get_overview() to authenticated;

-- Settlement for rarest-dice events is separate from the legacy weight settlement.
-- Idempotency ledger: each ranked guild receives its competition XP once per event.
create table if not exists private.guild_competition_guild_xp_grants (
  event_id uuid not null references public.guild_competitions(id) on delete cascade,
  guild_id uuid not null references public.guilds(id) on delete cascade,
  xp_amount bigint not null check (xp_amount > 0),
  granted_at timestamptz not null default clock_timestamp(),
  primary key (event_id, guild_id)
);
alter table private.guild_competition_guild_xp_grants enable row level security;
revoke all on table private.guild_competition_guild_xp_grants from public, anon, authenticated;

create or replace function private.guild_competition_settle_rarest(p_event_id uuid)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_event public.guild_competitions%rowtype;
  v_ready boolean := false;
  v_grants integer := 0;
  v_xp_award record;
begin
  if auth.uid() is null
     or lower(coalesce(auth.jwt()->>'email','')) <> 'toby110403@gmail.com' then
    raise exception 'admin_required' using errcode='42501';
  end if;

  select rarest_dice_scoring_ready into v_ready
    from private.guild_competition_readiness where singleton=true;
  if not coalesce(v_ready,false) then
    raise exception 'rarest_dice_scoring_not_ready' using errcode='55000';
  end if;

  select * into v_event
    from public.guild_competitions
   where id=p_event_id
   for update;
  if not found then raise exception 'competition_not_found' using errcode='P0002'; end if;
  if v_event.competition_type is distinct from 'rarest_dice' then
    raise exception 'wrong_competition_type' using errcode='22023';
  end if;
  if v_event.status='settled' then
    return jsonb_build_object('success',true,'already_settled',true,'event_id',v_event.id);
  end if;
  if v_event.status not in ('active','scheduled')
     or v_event.ends_at is null or v_event.ends_at>clock_timestamp() then
    raise exception 'competition_not_ended' using errcode='55000';
  end if;

  with guild_totals as (
    select g.id as guild_id,
           coalesce(sum(s.best_score) filter(where s.is_active_member),0) as total_score
      from public.guilds g
      left join public.guild_competition_scores s
        on s.guild_id=g.id and s.event_id=v_event.id and s.is_active_member
     group by g.id
  ), ranked as (
    select guild_id,rank() over(order by total_score desc) as final_rank
      from guild_totals
     where total_score>0
  ), reward_items as (
    select r.guild_id,r.final_rank,m.user_id,item.reward_key,item.reward_payload
      from ranked r
      join public.guild_members m on m.guild_id=r.guild_id
      join public.guild_competition_scores eligible_member
        on eligible_member.event_id=v_event.id
       and eligible_member.guild_id=r.guild_id
       and eligible_member.user_id=m.user_id
       and eligible_member.is_active_member
      cross join lateral (
        select 'rarest_ember_gold_100kg'::text as reward_key,
               jsonb_build_object('pet_id','guild_rarest_gold_a','minimum_kg',100) as reward_payload
         where r.final_rank=1
        union all
        select 'rarest_heaven2',jsonb_build_object('potion_id','angel2','amount',1)
         where r.final_rank in (1,2,3,4)
        union all
        select 'rarest_heaven1',jsonb_build_object('potion_id','angel1','amount',1)
         where r.final_rank in (1,2)
        union all
        select 'rarest_heaven1',jsonb_build_object('potion_id','angel1','amount',1)
         where r.final_rank>=5
        union all
        select 'rarest_ember_gold',jsonb_build_object('pet_id','guild_rarest_gold_a')
         where r.final_rank=2
        union all
        select 'rarest_ember',jsonb_build_object('pet_id','guild_rarest_a')
         where r.final_rank=3
        union all
        select 'rarest_heaven1',jsonb_build_object('potion_id','angel1','amount',1)
         where r.final_rank>=5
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

  -- Grant guild XP once per ranked guild. The private ledger makes settlement retries safe.
  for v_xp_award in
    with guild_totals as (
      select g.id as guild_id,
             coalesce(sum(s.best_score) filter(where s.is_active_member),0) as total_score
        from public.guilds g
        left join public.guild_competition_scores s
          on s.guild_id=g.id and s.event_id=v_event.id and s.is_active_member
       group by g.id
    ), ranked as (
      select guild_id,rank() over(order by total_score desc) as final_rank
        from guild_totals
       where total_score>0
    )
    insert into private.guild_competition_guild_xp_grants(event_id,guild_id,xp_amount)
    select v_event.id,r.guild_id,
      case
        when r.final_rank=1 then 1500
        when r.final_rank=2 then 1000
        when r.final_rank=3 then 700
        when r.final_rank=4 then 400
        else 100
      end
      from ranked r
    on conflict(event_id,guild_id) do nothing
    returning guild_id,xp_amount
  loop
    perform private.add_guild_xp(v_xp_award.guild_id,v_xp_award.xp_amount);
  end loop;

  update public.guild_competitions
     set status='settled',settled_at=clock_timestamp()
   where id=v_event.id;

  return jsonb_build_object('success',true,'event_id',v_event.id,'new_reward_grants',v_grants);
end;
$function$;
revoke all on function private.guild_competition_settle_rarest(uuid) from public,anon,authenticated;

create or replace function public.admin_settle_guild_competition(p_event_id uuid)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare v_type text;
begin
  select competition_type into v_type from public.guild_competitions where id=p_event_id;
  if not found then raise exception 'competition_not_found' using errcode='P0002'; end if;
  if v_type='rarest_dice' then
    return private.guild_competition_settle_rarest(p_event_id);
  end if;
  return private.guild_competition_settle(p_event_id);
end;
$function$;
revoke all on function public.admin_settle_guild_competition(uuid) from public,anon;
grant execute on function public.admin_settle_guild_competition(uuid) to authenticated;

-- The trigger now blocks rarest-dice settlement only while trusted scoring is disabled.
create or replace function private.guild_competition_block_wrong_dice_settlement()
returns trigger
language plpgsql
security definer
set search_path to ''
as $function$
declare v_ready boolean := false;
begin
  if new.status='settled' and old.status<>'settled' and new.competition_type='rarest_dice' then
    select rarest_dice_scoring_ready into v_ready
      from private.guild_competition_readiness where singleton=true;
    if not coalesce(v_ready,false) then
      raise exception 'rarest_dice_reward_settlement_not_ready' using errcode='55000';
    end if;
  end if;
  return new;
end;
$function$;
revoke all on function private.guild_competition_block_wrong_dice_settlement() from public,anon,authenticated;

-- Claim helper: preserve old weight rewards while adding the exact rarest-dice
-- reward IDs and server-enforced minimum weight for the first-place Golden Ember.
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
  v_pet_id text;
  v_potion_id text;
  v_amount integer;
  v_weight_roll double precision;
  v_weight_min bigint;
  v_weight_max bigint;
  v_pet_kg bigint;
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
    elsif v_reward.reward_key in ('rarest_heaven1','rarest_heaven2') then
      v_potion_id := case v_reward.reward_key
        when 'rarest_heaven1' then 'angel1'
        else 'angel2'
      end;
      v_amount := greatest(1,coalesce((v_reward.reward_payload->>'amount')::integer,1));
      perform private.grant_player_heaven_potions(v_uid,v_potion_id,v_amount);
    elsif v_reward.reward_key in (
      'lion_king','lion_king_golden',
      'rarest_ember_gold_100kg','rarest_ember_gold','rarest_ember'
    ) then
      select save_data into v_save
        from public.game_saves
       where user_id=v_uid
       for update;
      if not found then raise exception '請先建立雲端存檔再領取競賽寵物' using errcode='P0002'; end if;
      v_pets := case when jsonb_typeof(v_save->'pets')='array' then v_save->'pets' else '[]'::jsonb end;
      if jsonb_array_length(v_pets)>=20 then
        raise exception '寵物背包已滿，請先空出一格再領取競賽寵物' using errcode='22023';
      end if;
      v_pet_uid := 'guild-reward-'||v_reward.id::text;

      if v_reward.reward_key like 'rarest_ember%' then
        v_pet_id := case
          when v_reward.reward_key in ('rarest_ember_gold_100kg','rarest_ember_gold') then 'guild_rarest_gold_a'
          else 'guild_rarest_a'
        end;
        if not exists (
          select 1 from jsonb_array_elements(v_pets) as pet(value)
           where pet.value->>'uid'=v_pet_uid
        ) then
          if v_reward.reward_key='rarest_ember_gold_100kg' then
            -- Guaranteed 100kg minimum: this is enforced at claim time on the server.
            v_pet_kg := 100 + floor(random()*101)::bigint;
          else
            v_weight_roll := random()*100;
            v_weight_min := null;
            v_weight_max := null;
            v_pet_kg := null;
            if v_weight_roll < 70 then v_weight_min:=1; v_weight_max:=50;
            elsif v_weight_roll < 90 then v_weight_min:=51; v_weight_max:=99;
            elsif v_weight_roll < 98 then v_weight_min:=100; v_weight_max:=200;
            elsif v_weight_roll < 99.5 then v_weight_min:=201; v_weight_max:=500;
            elsif v_weight_roll < 99.75 then v_weight_min:=501; v_weight_max:=1000;
            elsif v_weight_roll < 99.87 then v_weight_min:=1001; v_weight_max:=2000;
            elsif v_weight_roll < 99.93 then v_weight_min:=2001; v_weight_max:=5000;
            elsif v_weight_roll < 99.955 then v_weight_min:=5001; v_weight_max:=10000;
            elsif v_weight_roll < 99.975 then v_weight_min:=10001; v_weight_max:=40000;
            elsif v_weight_roll < 99.985 then v_weight_min:=40001; v_weight_max:=100000;
            elsif v_weight_roll < 99.990 then v_weight_min:=100001; v_weight_max:=500000;
            elsif v_weight_roll < 99.993 then v_weight_min:=500001; v_weight_max:=3000000;
            elsif v_weight_roll < 99.995 then v_weight_min:=3000001; v_weight_max:=8000000;
            elsif v_weight_roll < 99.996 then v_weight_min:=8000001; v_weight_max:=10000000;
            elsif v_weight_roll < 99.999 then v_weight_min:=10000001; v_weight_max:=1000000000;
            elsif v_weight_roll < 99.9999 then v_weight_min:=1000000001; v_weight_max:=149597870699;
            elsif v_weight_roll < 99.999999 then v_pet_kg:=149597870700;
            else v_weight_min:=1; v_weight_max:=50;
            end if;
            if v_pet_kg is null then
              v_pet_kg := v_weight_min + floor(random()*(v_weight_max-v_weight_min+1))::bigint;
            end if;
          end if;
          v_pets := v_pets || jsonb_build_array(jsonb_build_object(
            'uid',v_pet_uid,'id',v_pet_id,'createdAt',clock_timestamp(),
            'kg',v_pet_kg,'variant',null,'mutation',null
          ));
          v_discovered := case when jsonb_typeof(v_save->'petDiscovered')='object'
            then v_save->'petDiscovered' else '{}'::jsonb end;
          v_discovered := jsonb_set(v_discovered,array[v_pet_id],'true'::jsonb,true);
          v_save := jsonb_set(v_save,'{pets}',v_pets,true);
          v_save := jsonb_set(v_save,'{petDiscovered}',v_discovered,true);
          update public.game_saves
             set save_data=v_save,updated_at=clock_timestamp()
           where user_id=v_uid;
        end if;
      else
        -- Legacy weight competition reward: preserve its existing pet and variant.
        v_pet_id := 'lion_king_mythic';
        if not exists (
          select 1 from jsonb_array_elements(v_pets) as pet(value)
           where pet.value->>'uid'=v_pet_uid
        ) then
          v_weight_roll := random()*100;
          v_weight_min := null;
          v_weight_max := null;
          v_pet_kg := null;
          if v_weight_roll < 70 then v_weight_min:=1; v_weight_max:=50;
          elsif v_weight_roll < 90 then v_weight_min:=51; v_weight_max:=99;
          elsif v_weight_roll < 98 then v_weight_min:=100; v_weight_max:=200;
          elsif v_weight_roll < 99.5 then v_weight_min:=201; v_weight_max:=500;
          elsif v_weight_roll < 99.75 then v_weight_min:=501; v_weight_max:=1000;
          elsif v_weight_roll < 99.87 then v_weight_min:=1001; v_weight_max:=2000;
          elsif v_weight_roll < 99.93 then v_weight_min:=2001; v_weight_max:=5000;
          elsif v_weight_roll < 99.955 then v_weight_min:=5001; v_weight_max:=10000;
          elsif v_weight_roll < 99.975 then v_weight_min:=10001; v_weight_max:=40000;
          elsif v_weight_roll < 99.985 then v_weight_min:=40001; v_weight_max:=100000;
          elsif v_weight_roll < 99.990 then v_weight_min:=100001; v_weight_max:=500000;
          elsif v_weight_roll < 99.993 then v_weight_min:=500001; v_weight_max:=3000000;
          elsif v_weight_roll < 99.995 then v_weight_min:=3000001; v_weight_max:=8000000;
          elsif v_weight_roll < 99.996 then v_weight_min:=8000001; v_weight_max:=10000000;
          elsif v_weight_roll < 99.999 then v_weight_min:=10000001; v_weight_max:=1000000000;
          elsif v_weight_roll < 99.9999 then v_weight_min:=1000000001; v_weight_max:=149597870699;
          elsif v_weight_roll < 99.999999 then v_pet_kg:=149597870700;
          else v_weight_min:=1; v_weight_max:=50;
          end if;
          if v_pet_kg is null then
            v_pet_kg := v_weight_min + floor(random()*(v_weight_max-v_weight_min+1))::bigint;
          end if;
          v_pets := v_pets || jsonb_build_array(jsonb_build_object(
            'uid',v_pet_uid,'id',v_pet_id,'createdAt',clock_timestamp(),
            'kg',v_pet_kg,
            'variant',case when v_reward.reward_key='lion_king_golden' then 'golden' else null end,
            'mutation',null
          ));
          v_discovered := case when jsonb_typeof(v_save->'petDiscovered')='object'
            then v_save->'petDiscovered' else '{}'::jsonb end;
          v_discovered := jsonb_set(v_discovered,array[v_pet_id],'true'::jsonb,true);
          v_save := jsonb_set(v_save,'{pets}',v_pets,true);
          v_save := jsonb_set(v_save,'{petDiscovered}',v_discovered,true);
          update public.game_saves
             set save_data=v_save,updated_at=clock_timestamp()
           where user_id=v_uid;
        end if;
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

revoke all on function private.guild_competition_claim_rewards() from public,anon,authenticated;
