-- T-0006 phase 1: establish a server-owned save boundary before wiring roll_dice.
-- Source-only until the complete roll transaction and all existing transaction paths are connected.
-- Existing rows are preserved. One-time first-save bootstrap remains for local-only legacy accounts.

create table if not exists private.player_roll_authority (
  user_id uuid primary key references auth.users(id) on delete cascade,
  legacy_bootstrap boolean not null default false,
  trusted_roll_count bigint not null default 0 check (trusted_roll_count >= 0),
  first_trusted_roll_at timestamptz,
  updated_at timestamptz not null default clock_timestamp()
);
alter table private.player_roll_authority enable row level security;
revoke all on table private.player_roll_authority from public, anon, authenticated;

insert into private.player_roll_authority(user_id, legacy_bootstrap)
select user_id, false from public.game_saves
on conflict (user_id) do nothing;

CREATE OR REPLACE FUNCTION public.sync_player_game_save_delta(p_expected_updated_at timestamp with time zone, p_save_patch jsonb, p_profile jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_user_id uuid := auth.uid();
  v_now timestamptz := clock_timestamp();
  v_current_updated_at timestamptz;
  v_current_save jsonb;
  v_next_save jsonb;
  v_saved_data jsonb;
  v_profile_rolls bigint := 0;
  v_effective_rolls bigint := 0;
  v_safe_patch jsonb;
begin
  if v_user_id is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;
  if jsonb_typeof(p_save_patch) is distinct from 'object'
     or jsonb_typeof(p_profile) is distinct from 'object' then
    raise exception 'Invalid save patch' using errcode = '22023';
  end if;
  if exists (
    select 1 from jsonb_object_keys(p_save_patch) as keys(key)
     where key not in (
       'dumplingWeatherRewardClaimed', 'pets', 'equippedPetUids',
       'petDiscovered', 'rollHistory', 'petSkillLuckCharges', 'petSkillDaily', 'petSkillLogin', 'petSkillSpeed',
       'name', 'joined', 'rolls', 'bag', 'bagCapacity', 'first',
       'rollCounts', 'lockedDice', 'gloves', 'equipped', 'items', 'equippedItem', 'best', 'coins',
       'currencyVersion', 'adminGrantApplied', 'autoSellThreshold',
       'autoDeleteDice', 'autoSold', 'autoDepositWeatherEnabled',
       'autoDepositThreshold', 'autoDepositDice', 'questDate', 'quest',
       'dailyQuestCompletions', 'weatherConvertAt', 'achievements', 'achievementRulesVersion',
       'potions', 'petAutoSellRarities', 'halloweenUnlocked', 'dailyShop',
       'giftCoins', 'purchasedEventEggs'
     )
  ) then
    raise exception 'Save patch contains unsupported fields' using errcode = '22023';
  end if;
  if exists (
    select 1 from jsonb_object_keys(p_profile) as keys(key)
     where key not in (
       'username', 'unique_dice', 'rarest_den', 'pet_income_per_second',
       'achievement_count', 'achievement_reached_at'
     )
  ) then
    raise exception 'Profile patch contains unsupported fields' using errcode = '22023';
  end if;
  if pg_column_size(p_save_patch) > 2097152 then
    raise exception 'Save patch is too large' using errcode = '22023';
  end if;

  -- Existing cloud saves are the baseline. Client snapshots may update preferences,
  -- but never overwrite assets, roll outcomes, currency, or probability-affecting effects.
  -- The first cloud save remains a one-time legacy bootstrap for existing local-only accounts.
  v_safe_patch := p_save_patch - array[
    'dumplingWeatherRewardClaimed','pets','petDiscovered','rollHistory',
    'petSkillLuckCharges','petSkillLuckBonus','petSkillDaily','petSkillLogin','petSkillSpeed',
    'rolls','bag','first','rollCounts','gloves','items','equippedItem','best','coins',
    'currencyVersion','adminGrantApplied','autoSold','potions','giftCoins',
    'purchasedEventEggs','halloweenUnlocked'
  ]::text[];


  select save_data, updated_at into v_current_save, v_current_updated_at
    from public.game_saves where user_id = v_user_id for update;

  if not found then
    if p_expected_updated_at is not null then
      return jsonb_build_object('ok', false, 'conflict', true, 'updated_at', null);
    end if;
    if not (p_save_patch ? 'bag')
       or not (p_save_patch ? 'rolls')
       or not (p_save_patch ? 'coins') then
      raise exception 'Initial save must include bag, rolls and coins' using errcode = '22023';
    end if;
    v_next_save := p_save_patch;
  else
    if p_expected_updated_at is null
       or v_current_updated_at is distinct from p_expected_updated_at then
      return jsonb_build_object('ok', false, 'conflict', true, 'updated_at', v_current_updated_at);
    end if;
    insert into private.player_roll_authority(user_id, legacy_bootstrap)
    values (v_user_id, false)
    on conflict (user_id) do nothing;

    v_next_save := coalesce(v_current_save, '{}'::jsonb) || v_safe_patch;

    -- Equipment selection is a preference only when the player already owns it.
    if v_safe_patch ? 'equipped'
       and coalesce(
         case
           when coalesce(v_current_save->'gloves'->>(v_safe_patch->>'equipped'), '') ~ '^[0-9]+
      v_next_save := jsonb_set(v_next_save, '{equipped}',
        coalesce(v_current_save->'equipped', '"g0"'::jsonb), true);
    end if;

    -- Pet selection may reference only existing cloud-owned UIDs and keeps the 3-slot cap.
    if v_safe_patch ? 'equippedPetUids' and (
      case
        when jsonb_typeof(v_safe_patch->'equippedPetUids') is distinct from 'array' then true
        when jsonb_array_length(v_safe_patch->'equippedPetUids') > 3 then true
        else exists (
          select 1
            from jsonb_array_elements_text(v_safe_patch->'equippedPetUids') as requested(uid)
           where not exists (
             select 1
               from jsonb_array_elements(
               case
                 when jsonb_typeof(v_current_save->'pets') = 'array' then v_current_save->'pets'
                 else '[]'::jsonb
               end
             ) as owned(pet)
              where pet->>'uid' = requested.uid
           )
        )
      end
    ) then
      v_next_save := jsonb_set(v_next_save, '{equippedPetUids}',
        coalesce(v_current_save->'equippedPetUids', '[]'::jsonb), true);
    end if;
  end if;

  if jsonb_typeof(v_next_save -> 'bag') is distinct from 'object' then
    raise exception 'Invalid bag payload' using errcode = '22023';
  end if;
  if coalesce(nullif(v_next_save->>'rolls', '')::bigint, -1) < 0
     or coalesce(nullif(v_next_save->>'coins', '')::numeric, -1) < 0 then
    raise exception 'Invalid save counters' using errcode = '22023';
  end if;

  select total_rolls into v_profile_rolls
    from public.player_profiles where user_id = v_user_id for update;
  v_effective_rolls := greatest(
    coalesce(nullif(v_next_save->>'rolls', '')::bigint, 0),
    coalesce(v_profile_rolls, 0),
    coalesce(nullif(v_current_save->>'rolls', '')::bigint, 0)
  );
  v_next_save := jsonb_set(v_next_save, '{rolls}', to_jsonb(v_effective_rolls), true);

  if v_current_updated_at is null then
    -- Mark every client-created first snapshot as a legacy bootstrap. Existing
    -- accounts were backfilled above; the trusted roll RPC can apply stricter
    -- eligibility to newly imported state without discarding it.
    insert into private.player_roll_authority(user_id, legacy_bootstrap)
    values (v_user_id, true)
    on conflict (user_id) do nothing;

    insert into public.game_saves(user_id, save_data, updated_at)
    values (v_user_id, v_next_save, v_now)
    on conflict (user_id) do nothing
    returning save_data, updated_at into v_saved_data, v_current_updated_at;
    if not found then
      select updated_at into v_current_updated_at from public.game_saves where user_id = v_user_id;
      return jsonb_build_object('ok', false, 'conflict', true, 'updated_at', v_current_updated_at);
    end if;
    insert into private.player_roll_authority(user_id, legacy_bootstrap)
    values (v_user_id, true)
    on conflict (user_id) do nothing;
  else
    update public.game_saves set save_data = v_next_save, updated_at = v_now
     where user_id = v_user_id and updated_at = p_expected_updated_at
    returning save_data, updated_at into v_saved_data, v_current_updated_at;
    if not found then
      return jsonb_build_object('ok', false, 'conflict', true, 'updated_at', null);
    end if;
  end if;

  v_effective_rolls := coalesce(nullif(v_saved_data->>'rolls', '')::bigint, 0);
  insert into public.player_profiles(
    user_id, username, total_rolls, unique_dice, rarest_den, coins,
    pet_income_per_second, achievement_count, achievement_reached_at, last_seen, updated_at
  )
  values (
    v_user_id,
    coalesce(nullif(p_profile->>'username', ''), '旅人'),
    v_effective_rolls,
    (select count(*)::integer from jsonb_object_keys(coalesce(v_saved_data->'first', '{}'::jsonb))),
    greatest(0, coalesce(nullif(v_saved_data->'best'->>'den', '')::bigint, 0)),
    greatest(0, coalesce(nullif(v_saved_data->>'coins', '')::bigint, 0)),
    greatest(0, coalesce(nullif(p_profile->>'pet_income_per_second', '')::bigint, 0)),
    greatest(0, coalesce(nullif(p_profile->>'achievement_count', '')::integer, 0)),
    nullif(p_profile->>'achievement_reached_at', '')::timestamptz,
    v_now, v_now
  )
  on conflict (user_id) do update set
    username = excluded.username,
    total_rolls = greatest(public.player_profiles.total_rolls, excluded.total_rolls),
    unique_dice = excluded.unique_dice,
    rarest_den = greatest(public.player_profiles.rarest_den, excluded.rarest_den),
    coins = excluded.coins,
    pet_income_per_second = excluded.pet_income_per_second,
    achievement_count = excluded.achievement_count,
    achievement_reached_at = excluded.achievement_reached_at,
    last_seen = excluded.last_seen,
    updated_at = excluded.updated_at;

  return jsonb_build_object('ok', true, 'conflict', false,
    'updated_at', v_current_updated_at, 'total_rolls', v_effective_rolls);
end;
$function$


comment on table private.player_roll_authority is
  'Server-only trust metadata for T-0006. Existing cloud saves are the baseline; legacy first-save imports are explicitly marked.';

             then (v_current_save->'gloves'->>(v_safe_patch->>'equipped'))::integer
           else 0
         end, 0
       ) <= 0 then
      v_next_save := jsonb_set(v_next_save, '{equipped}',
        coalesce(v_current_save->'equipped', '"g0"'::jsonb), true);
    end if;

    -- Pet selection may reference only existing cloud-owned UIDs and keeps the 3-slot cap.
    if v_safe_patch ? 'equippedPetUids' and (
      case
        when jsonb_typeof(v_safe_patch->'equippedPetUids') is distinct from 'array' then true
        when jsonb_array_length(v_safe_patch->'equippedPetUids') > 3 then true
        else exists (
          select 1
            from jsonb_array_elements_text(v_safe_patch->'equippedPetUids') as requested(uid)
           where not exists (
             select 1
               from jsonb_array_elements(coalesce(v_current_save->'pets', '[]'::jsonb)) as owned(pet)
              where pet->>'uid' = requested.uid
           )
        )
      end
    ) then
      v_next_save := jsonb_set(v_next_save, '{equippedPetUids}',
        coalesce(v_current_save->'equippedPetUids', '[]'::jsonb), true);
    end if;
  end if;

  if jsonb_typeof(v_next_save -> 'bag') is distinct from 'object' then
    raise exception 'Invalid bag payload' using errcode = '22023';
  end if;
  if coalesce(nullif(v_next_save->>'rolls', '')::bigint, -1) < 0
     or coalesce(nullif(v_next_save->>'coins', '')::numeric, -1) < 0 then
    raise exception 'Invalid save counters' using errcode = '22023';
  end if;

  select total_rolls into v_profile_rolls
    from public.player_profiles where user_id = v_user_id for update;
  v_effective_rolls := greatest(
    coalesce(nullif(v_next_save->>'rolls', '')::bigint, 0),
    coalesce(v_profile_rolls, 0),
    coalesce(nullif(v_current_save->>'rolls', '')::bigint, 0)
  );
  v_next_save := jsonb_set(v_next_save, '{rolls}', to_jsonb(v_effective_rolls), true);

  if v_current_updated_at is null then
    -- Mark every client-created first snapshot as a legacy bootstrap. Existing
    -- accounts were backfilled above; the trusted roll RPC can apply stricter
    -- eligibility to newly imported state without discarding it.
    insert into private.player_roll_authority(user_id, legacy_bootstrap)
    values (v_user_id, true)
    on conflict (user_id) do nothing;

    insert into public.game_saves(user_id, save_data, updated_at)
    values (v_user_id, v_next_save, v_now)
    on conflict (user_id) do nothing
    returning save_data, updated_at into v_saved_data, v_current_updated_at;
    if not found then
      select updated_at into v_current_updated_at from public.game_saves where user_id = v_user_id;
      return jsonb_build_object('ok', false, 'conflict', true, 'updated_at', v_current_updated_at);
    end if;
  else
    update public.game_saves set save_data = v_next_save, updated_at = v_now
     where user_id = v_user_id and updated_at = p_expected_updated_at
    returning save_data, updated_at into v_saved_data, v_current_updated_at;
    if not found then
      return jsonb_build_object('ok', false, 'conflict', true, 'updated_at', null);
    end if;
  end if;

  v_effective_rolls := coalesce(nullif(v_saved_data->>'rolls', '')::bigint, 0);
  insert into public.player_profiles(
    user_id, username, total_rolls, unique_dice, rarest_den, coins,
    pet_income_per_second, achievement_count, achievement_reached_at, last_seen, updated_at
  )
  values (
    v_user_id,
    coalesce(nullif(p_profile->>'username', ''), '旅人'),
    v_effective_rolls,
    (select count(*)::integer from jsonb_object_keys(coalesce(v_saved_data->'first', '{}'::jsonb))),
    greatest(0, coalesce(nullif(v_saved_data->'best'->>'den', '')::bigint, 0)),
    greatest(0, coalesce(nullif(v_saved_data->>'coins', '')::bigint, 0)),
    greatest(0, coalesce(nullif(p_profile->>'pet_income_per_second', '')::bigint, 0)),
    greatest(0, coalesce(nullif(p_profile->>'achievement_count', '')::integer, 0)),
    nullif(p_profile->>'achievement_reached_at', '')::timestamptz,
    v_now, v_now
  )
  on conflict (user_id) do update set
    username = excluded.username,
    total_rolls = greatest(public.player_profiles.total_rolls, excluded.total_rolls),
    unique_dice = excluded.unique_dice,
    rarest_den = greatest(public.player_profiles.rarest_den, excluded.rarest_den),
    coins = excluded.coins,
    pet_income_per_second = excluded.pet_income_per_second,
    achievement_count = excluded.achievement_count,
    achievement_reached_at = excluded.achievement_reached_at,
    last_seen = excluded.last_seen,
    updated_at = excluded.updated_at;

  return jsonb_build_object('ok', true, 'conflict', false,
    'updated_at', v_current_updated_at, 'total_rolls', v_effective_rolls);
end;
$function$


comment on table private.player_roll_authority is
  'Server-only trust metadata for T-0006. Existing cloud saves are the baseline; legacy first-save imports are explicitly marked.';
