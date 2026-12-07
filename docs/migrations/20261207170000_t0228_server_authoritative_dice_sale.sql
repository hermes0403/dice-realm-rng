-- T-0228: authoritative, idempotent manual dice sale.
-- All asset decisions are derived from the locked cloud save; the client only
-- supplies a dice-id -> requested-count intent map.
create table if not exists private.player_dice_sale_requests (
  user_id uuid not null references auth.users(id) on delete cascade,
  request_id uuid not null,
  device_id text not null,
  request_payload jsonb not null,
  result jsonb not null,
  created_at timestamptz not null default clock_timestamp(),
  primary key (user_id, request_id)
);
alter table private.player_dice_sale_requests enable row level security;
revoke all on table private.player_dice_sale_requests from public, anon, authenticated;

create or replace function public.sell_owned_dice(
  p_request_id uuid,
  p_device_id text,
  p_dice_counts jsonb
)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_user_id uuid := auth.uid();
  v_now timestamptz := clock_timestamp();
  v_save jsonb;
  v_updated_at timestamptz;
  v_existing_device text;
  v_existing_payload jsonb;
  v_existing_result jsonb;
  v_bag jsonb;
  v_locked jsonb;
  v_quest jsonb;
  v_item record;
  v_amount integer;
  v_count integer;
  v_locked_count integer;
  v_remove_index integer;
  v_copy integer;
  v_total_sold integer := 0;
  v_money_potion_id text;
  v_money_potion_multiplier numeric := 1;
  v_coin_boost numeric := 1;
  v_coin_multiplier numeric := 1;
  v_old_coins numeric := 0;
  v_new_coins numeric := 0;
  v_old_quest_coins numeric := 0;
  v_new_quest_coins numeric := 0;
  v_coins_earned numeric := 0;
  v_result jsonb;
  v_key_count integer := 0;
begin
  if v_user_id is null then
    raise exception 'authentication_required' using errcode = '42501';
  end if;
  if p_request_id is null then
    raise exception 'dice_sale_request_id_required' using errcode = '22023';
  end if;
  if p_device_id is null or length(p_device_id) < 8 or length(p_device_id) > 128 then
    raise exception 'device_lock_required' using errcode = '42501';
  end if;
  if jsonb_typeof(p_dice_counts) is distinct from 'object' then
    raise exception 'invalid_dice_sale_counts' using errcode = '22023';
  end if;
  select count(*)::integer into v_key_count from jsonb_object_keys(p_dice_counts);
  if v_key_count < 1 or v_key_count > 100 then
    raise exception 'invalid_dice_sale_counts' using errcode = '22023';
  end if;

  -- Match roll_dice/save-sync lock order: cloud save first, profile last.
  select gs.save_data, gs.updated_at
    into v_save, v_updated_at
    from public.game_saves gs
   where gs.user_id = v_user_id
   for update;
  if not found then
    raise exception 'cloud_save_not_found' using errcode = 'P0002';
  end if;

  -- Idempotent retries return the latest authoritative snapshot, not a stale
  -- snapshot from the original request.
  select r.device_id, r.request_payload, r.result
    into v_existing_device, v_existing_payload, v_existing_result
    from private.player_dice_sale_requests r
   where r.user_id = v_user_id and r.request_id = p_request_id;
  if found then
    if v_existing_device is distinct from p_device_id
       or v_existing_payload is distinct from p_dice_counts then
      raise exception 'dice_sale_request_parameter_mismatch' using errcode = '22023';
    end if;
    return v_existing_result || jsonb_build_object(
      'duplicate', true,
      'save_data', v_save,
      'updated_at', v_updated_at
    );
  end if;

  perform 1
    from public.account_device_locks
   where user_id = v_user_id
     and device_id = p_device_id
     and heartbeat_at > v_now - interval '45 seconds'
   for update;
  if not found then
    raise exception 'device_lock_expired' using errcode = '42501';
  end if;

  v_bag := case when jsonb_typeof(v_save -> 'bag') = 'object'
    then v_save -> 'bag' else '{}'::jsonb end;
  v_locked := case when jsonb_typeof(v_save -> 'lockedDice') = 'array'
    then v_save -> 'lockedDice' else '[]'::jsonb end;

  -- Remove malformed, duplicate and stale lock indexes before evaluating a sale.
  select coalesce(jsonb_agg(to_jsonb(valid.lock_key) order by valid.first_ordinal), '[]'::jsonb)
    into v_locked
    from (
      select l.key as lock_key, min(l.ordinality) as first_ordinal
        from jsonb_array_elements_text(v_locked) with ordinality as l(key, ordinality)
       where l.key ~ '^[A-Za-z0-9_-]{1,32}:(0|[1-9][0-9]{0,5})$'
         and split_part(l.key, ':', 2)::integer <
           case
             when coalesce(v_bag ->> split_part(l.key, ':', 1), '0') ~ '^[0-9]{1,9}$'
             then coalesce(v_bag ->> split_part(l.key, ':', 1), '0')::integer
             else 0
           end
       group by l.key
    ) as valid;

  for v_item in
    select e.key, e.value
      from jsonb_each(p_dice_counts) as e(key, value)
     order by e.key
  loop
    if v_item.key !~ '^[A-Za-z0-9_-]{1,32}$'
       or jsonb_typeof(v_item.value) is distinct from 'number'
       or (v_item.value #>> '{}') !~ '^[1-9][0-9]{0,2}$' then
      raise exception 'invalid_dice_sale_counts' using errcode = '22023';
    end if;

    v_amount := (v_item.value #>> '{}')::integer;
    v_total_sold := v_total_sold + v_amount;
    if v_total_sold > 200 then
      raise exception 'dice_sale_limit_exceeded' using errcode = '22023';
    end if;

    if not exists (
      select 1 from private.pet_fusion_dice_catalog c where c.dice_id = v_item.key
    ) then
      raise exception 'invalid_dice_id' using errcode = '22023';
    end if;

    if coalesce(v_bag ->> v_item.key, '0') !~ '^[0-9]{1,9}$' then
      raise exception 'invalid_cloud_inventory' using errcode = '22023';
    end if;
    v_count := coalesce(nullif(v_bag ->> v_item.key, '')::integer, 0);
    if v_count < 1 then
      raise exception 'dice_sale_inventory_out_of_sync' using errcode = 'P0002';
    end if;

    select count(*)::integer
      into v_locked_count
      from jsonb_array_elements_text(v_locked) as l(key)
     where l.key like v_item.key || ':%';
    if v_amount > v_count - v_locked_count then
      raise exception 'dice_sale_insufficient_unlocked' using errcode = '22023';
    end if;

    -- Mirror consumeUnlockedDice(): remove from the highest unlocked index and
    -- compact higher lock indexes so a star remains attached to the same copy.
    for v_copy in 1..v_amount loop
      v_remove_index := v_count - 1;
      while v_remove_index >= 0
        and v_locked ? (v_item.key || ':' || v_remove_index::text)
      loop
        v_remove_index := v_remove_index - 1;
      end loop;
      if v_remove_index < 0 then
        raise exception 'dice_sale_insufficient_unlocked' using errcode = '22023';
      end if;

      select coalesce(jsonb_agg(to_jsonb(
        case
          when split_part(l.key, ':', 1) = v_item.key
           and split_part(l.key, ':', 2) ~ '^(0|[1-9][0-9]{0,5})$'
           and split_part(l.key, ':', 2)::integer > v_remove_index
          then v_item.key || ':' || (split_part(l.key, ':', 2)::integer - 1)::text
          else l.key
        end
      ) order by l.ordinality), '[]'::jsonb)
        into v_locked
        from jsonb_array_elements_text(v_locked) with ordinality as l(key, ordinality)
       where l.key <> (v_item.key || ':' || v_remove_index::text);

      v_count := v_count - 1;
    end loop;

    if v_count > 0 then
      v_bag := jsonb_set(v_bag, array[v_item.key], to_jsonb(v_count), true);
    else
      v_bag := v_bag - v_item.key;
    end if;
  end loop;

  -- Keep manual sale pricing aligned with roll_dice: 1 coin per die, multiplied
  -- by the greater active global/personal boost and active money potion.
  select money_potion_id
    into v_money_potion_id
    from private.player_timed_potion_effects
   where user_id = v_user_id and money_expires_at > v_now;
  v_money_potion_multiplier := case v_money_potion_id
    when 'money1' then 2.5
    when 'money2' then 5
    else 1
  end;

  select greatest(
    coalesce((
      select nullif(a.details ->> 'multiplier', '')::numeric
        from public.admin_actions a
       where a.action_type = 'coin_boost'
         and a.details ->> 'scope' = 'all'
         and a.created_at > v_now - interval '24 hours'
         and nullif(a.details ->> 'expires_at', '')::timestamptz > v_now
       order by a.created_at desc limit 1
    ), 1),
    coalesce((
      select nullif(a.details ->> 'multiplier', '')::numeric
        from public.admin_actions a
       where a.action_type = 'coin_boost'
         and a.details ->> 'scope' = 'single'
         and a.details ->> 'target_user_id' = v_user_id::text
         and a.created_at > v_now - interval '24 hours'
         and nullif(a.details ->> 'expires_at', '')::timestamptz > v_now
       order by a.created_at desc limit 1
    ), 1)
  ) into v_coin_boost;

  v_coin_multiplier := greatest(1, least(5000, v_coin_boost * v_money_potion_multiplier));
  v_coins_earned := floor(v_total_sold * v_coin_multiplier);
  v_old_coins := greatest(0, coalesce(nullif(v_save ->> 'coins', '')::numeric, 0));
  v_new_coins := v_old_coins + v_coins_earned;
  if v_new_coins > 9223372036854775807 then
    raise exception 'coin_balance_limit' using errcode = '22003';
  end if;

  v_quest := case when jsonb_typeof(v_save -> 'quest') = 'object'
    then v_save -> 'quest' else '{}'::jsonb end;
  v_old_quest_coins := greatest(0, coalesce(nullif(v_quest ->> 'coinsEarned', '')::numeric, 0));
  v_new_quest_coins := v_old_quest_coins + v_coins_earned;
  if v_new_quest_coins > 9223372036854775807 then
    raise exception 'quest_coin_total_limit' using errcode = '22003';
  end if;
  v_quest := jsonb_set(v_quest, '{coinsEarned}', to_jsonb(v_new_quest_coins::bigint), true);

  v_save := jsonb_set(v_save, '{bag}', v_bag, true);
  v_save := jsonb_set(v_save, '{lockedDice}', v_locked, true);
  v_save := jsonb_set(v_save, '{coins}', to_jsonb(v_new_coins::bigint), true);
  v_save := jsonb_set(v_save, '{quest}', v_quest, true);

  update public.game_saves
     set save_data = v_save, updated_at = v_now
   where user_id = v_user_id;

  insert into public.player_profiles(
    user_id, username, total_rolls, unique_dice, rarest_den, coins, last_seen, updated_at
  )
  values (
    v_user_id,
    coalesce(nullif(v_save ->> 'name', ''), '旅人'),
    greatest(0, coalesce(nullif(v_save ->> 'rolls', '')::bigint, 0)),
    (select count(*)::integer from jsonb_object_keys(coalesce(v_save -> 'first', '{}'::jsonb))),
    greatest(0, coalesce(nullif(v_save -> 'best' ->> 'den', '')::bigint, 0)),
    v_new_coins::bigint,
    v_now,
    v_now
  )
  on conflict (user_id) do update
    set coins = excluded.coins,
        last_seen = excluded.last_seen,
        updated_at = excluded.updated_at;

  v_result := jsonb_build_object(
    'success', true,
    'duplicate', false,
    'sold_count', v_total_sold,
    'coins_added', v_coins_earned::bigint,
    'coins', v_new_coins::bigint,
    'save_data', v_save,
    'updated_at', v_now
  );

  insert into private.player_dice_sale_requests(
    user_id, request_id, device_id, request_payload, result, created_at
  )
  values (
    v_user_id, p_request_id, p_device_id, p_dice_counts, v_result, v_now
  );

  return v_result;
end;
$function$;

revoke all on function public.sell_owned_dice(uuid, text, jsonb) from public, anon, authenticated;
grant execute on function public.sell_owned_dice(uuid, text, jsonb) to authenticated;
