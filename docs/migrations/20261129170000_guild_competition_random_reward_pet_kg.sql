-- T-0169 follow-up: make Lion King reward KG match the fusion machine distribution.
-- The base competition schema/RPC migration is already applied in production.
-- This migration only replaces the two private functions; it does not touch player data or tables.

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
      join public.guild_competition_scores eligible_member
        on eligible_member.event_id=v_event.id
       and eligible_member.guild_id=r.guild_id
       and eligible_member.user_id=m.user_id
       and eligible_member.is_active_member
      cross join lateral (
        select 'lion_king_golden'::text as reward_key,
               jsonb_build_object('pet_id','lion_king_mythic','variant','golden') as reward_payload
         where r.final_rank=1
        union all
        select 'angel2',jsonb_build_object('potion_id','angel2','amount',1)
         where r.final_rank in (1,2,3)
        union all
        select 'luck3',jsonb_build_object('potion_id','luck3','amount',1)
         where r.final_rank >= 1
        union all
        select 'lion_king',jsonb_build_object('pet_id','lion_king_mythic','variant',null)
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
        -- Match the existing fusion machine's weighted KG distribution.
        v_weight_roll := random() * 100;
        v_weight_min := null;
        v_weight_max := null;
        v_pet_kg := null;
        if v_weight_roll < 70 then v_weight_min := 1; v_weight_max := 50;
        elsif v_weight_roll < 90 then v_weight_min := 51; v_weight_max := 99;
        elsif v_weight_roll < 98 then v_weight_min := 100; v_weight_max := 200;
        elsif v_weight_roll < 99.5 then v_weight_min := 201; v_weight_max := 500;
        elsif v_weight_roll < 99.75 then v_weight_min := 501; v_weight_max := 1000;
        elsif v_weight_roll < 99.87 then v_weight_min := 1001; v_weight_max := 2000;
        elsif v_weight_roll < 99.93 then v_weight_min := 2001; v_weight_max := 5000;
        elsif v_weight_roll < 99.955 then v_weight_min := 5001; v_weight_max := 10000;
        elsif v_weight_roll < 99.975 then v_weight_min := 10001; v_weight_max := 40000;
        elsif v_weight_roll < 99.985 then v_weight_min := 40001; v_weight_max := 100000;
        elsif v_weight_roll < 99.990 then v_weight_min := 100001; v_weight_max := 500000;
        elsif v_weight_roll < 99.993 then v_weight_min := 500001; v_weight_max := 3000000;
        elsif v_weight_roll < 99.995 then v_weight_min := 3000001; v_weight_max := 8000000;
        elsif v_weight_roll < 99.996 then v_weight_min := 8000001; v_weight_max := 10000000;
        elsif v_weight_roll < 99.999 then v_weight_min := 10000001; v_weight_max := 1000000000;
        elsif v_weight_roll < 99.9999 then v_weight_min := 1000000001; v_weight_max := 149597870699;
        elsif v_weight_roll < 99.999999 then v_pet_kg := 149597870700;
        else v_weight_min := 1; v_weight_max := 50;
        end if;
        if v_pet_kg is null then
          v_pet_kg := v_weight_min + floor(random() * (v_weight_max - v_weight_min + 1))::bigint;
        end if;
        v_pets := v_pets || jsonb_build_array(jsonb_build_object(
          'uid',v_pet_uid,
          'id','lion_king_mythic',
          'createdAt',clock_timestamp(),
          'kg',v_pet_kg,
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
