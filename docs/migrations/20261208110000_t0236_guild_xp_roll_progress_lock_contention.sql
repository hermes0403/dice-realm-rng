-- Reduce cross-member contention caused by locking the shared guild row on every dice roll.
-- Guild XP awards still acquire the guild lock inside add_guild_xp_with_ledger,
-- but only when a member actually completes a 1,000-roll cycle.

CREATE OR REPLACE FUNCTION private.track_guild_roll_progress()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_guild_id uuid;
  v_task_date date;
  v_old_rolls bigint := 0;
  v_new_rolls bigint := 0;
  v_delta bigint := 0;
  v_elapsed numeric := 0;
  v_credit bigint := 0;
  v_roll_count integer := 0;
  v_roll_cycles_completed bigint := 0;
  v_total_rolls bigint := 0;
  v_new_cycles bigint := 0;
  v_next_count integer := 0;
  v_inserted bigint := 0;
BEGIN
  IF tg_op <> 'UPDATE' THEN
    RETURN NEW;
  END IF;

  v_old_rolls := greatest(0, coalesce(nullif(old.save_data->>'rolls', '')::bigint, 0));
  v_new_rolls := greatest(0, coalesce(nullif(new.save_data->>'rolls', '')::bigint, 0));
  v_delta := v_new_rolls - v_old_rolls;
  IF v_delta <= 0 THEN
    RETURN NEW;
  END IF;

  -- Most roll writes do not earn a guild credit. Exit before touching guild rows.
  v_elapsed := greatest(0, extract(epoch FROM (new.updated_at - old.updated_at)));
  v_credit := least(v_delta, floor(v_elapsed * 8)::bigint);
  IF v_credit <= 0 THEN
    RETURN NEW;
  END IF;

  -- Lock only this member's membership row. Do not lock the shared guild row
  -- for routine roll writes; that serialized every active member in a guild.
  SELECT guild_id
    INTO v_guild_id
    FROM public.guild_members
   WHERE user_id = new.user_id
   FOR SHARE;

  IF v_guild_id IS NULL THEN
    RETURN NEW;
  END IF;

  v_task_date := (new.updated_at AT TIME ZONE 'Asia/Taipei')::date;

  INSERT INTO public.guild_daily_member_progress (guild_id, user_id, task_date)
  VALUES (v_guild_id, new.user_id, v_task_date)
  ON CONFLICT (guild_id, user_id, task_date) DO NOTHING;

  SELECT roll_count, roll_cycles_completed
    INTO v_roll_count, v_roll_cycles_completed
    FROM public.guild_daily_member_progress
   WHERE guild_id = v_guild_id
     AND user_id = new.user_id
     AND task_date = v_task_date
   FOR UPDATE;

  v_total_rolls := v_roll_count::bigint + v_credit;
  v_new_cycles := floor(v_total_rolls / 1000)::bigint;
  v_next_count := mod(v_total_rolls, 1000)::integer;

  UPDATE public.guild_daily_member_progress
     SET roll_count = v_next_count,
         roll_cycles_completed = roll_cycles_completed + v_new_cycles,
         roll_xp_awarded = roll_xp_awarded OR v_new_cycles > 0,
         updated_at = new.updated_at
   WHERE guild_id = v_guild_id
     AND user_id = new.user_id
     AND task_date = v_task_date;

  IF v_new_cycles > 0 THEN
    INSERT INTO public.guild_daily_task_claims
      (guild_id, user_id, task_date, task_key, cycle_number, xp_awarded, awarded_at)
    SELECT v_guild_id, new.user_id, v_task_date, 'rolls', cycles.cycle_number, 15, new.updated_at
      FROM generate_series(
        v_roll_cycles_completed + 1,
        v_roll_cycles_completed + v_new_cycles
      ) AS cycles(cycle_number)
    ON CONFLICT DO NOTHING;

    GET DIAGNOSTICS v_inserted = ROW_COUNT;
    IF v_inserted > 0 THEN
      -- This helper performs the shared guild-row lock only for a real XP award.
      PERFORM private.add_guild_xp_with_ledger(
        v_guild_id,
        v_inserted * 15::bigint,
        new.user_id,
        new.user_id,
        'task',
        'rolls',
        'rolls:' || v_guild_id::text || ':' || new.user_id::text || ':' ||
          v_task_date::text || ':' || (v_roll_cycles_completed + 1)::text || ':' ||
          (v_roll_cycles_completed + v_new_cycles)::text,
        v_task_date,
        v_roll_cycles_completed + 1,
        NULL,
        NULL,
        jsonb_build_object('cycles', v_new_cycles, 'cycle_end', v_roll_cycles_completed + v_new_cycles)
      );
    END IF;
  END IF;

  RETURN NEW;
END;
$function$;
