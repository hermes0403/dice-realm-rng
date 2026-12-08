-- T-0242: align guild presence and dice-roll lock ordering.
-- Both paths must lock the member progress row before taking the shared guild
-- XP lock. The previous presence path locked guilds first, while roll_dice's
-- game_saves trigger locked progress first; concurrent requests could deadlock.
--
-- Presence now takes the progress row first. Guild rows are locked only when
-- a real XP award is about to be recorded, and the all-login bonus performs a
-- cheap threshold check before taking the guild lock and rechecking.

CREATE OR REPLACE FUNCTION private.record_guild_presence(
  p_user_id uuid,
  p_now timestamptz
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_guild_id uuid;
  v_task_date date := (p_now AT TIME ZONE 'Asia/Taipei')::date;
  v_online_seconds integer := 0;
  v_online_cycles_completed bigint := 0;
  v_login_awarded boolean := false;
  v_last_presence_at timestamptz;
  v_elapsed integer := 0;
  v_total_seconds bigint := 0;
  v_next_online integer := 0;
  v_new_cycles bigint := 0;
  v_inserted bigint := 0;
  v_award_login boolean := false;
BEGIN
  IF p_user_id IS NULL OR p_user_id IS DISTINCT FROM auth.uid() THEN
    RAISE EXCEPTION 'authentication_required' USING errcode = '42501';
  END IF;

  SELECT guild_id
    INTO v_guild_id
    FROM public.guild_members
   WHERE user_id = p_user_id
   FOR SHARE;
  IF v_guild_id IS NULL THEN
    RETURN;
  END IF;

  -- Lock this member's progress before any shared guild XP row lock.
  INSERT INTO public.guild_daily_member_progress (
    guild_id, user_id, task_date, login_completed_at, last_presence_at
  )
  VALUES (v_guild_id, p_user_id, v_task_date, p_now, p_now)
  ON CONFLICT (guild_id, user_id, task_date) DO NOTHING;

  SELECT online_seconds, online_cycles_completed, login_xp_awarded, last_presence_at
    INTO v_online_seconds, v_online_cycles_completed, v_login_awarded, v_last_presence_at
    FROM public.guild_daily_member_progress
   WHERE guild_id = v_guild_id
     AND user_id = p_user_id
     AND task_date = v_task_date
   FOR UPDATE;

  IF v_last_presence_at IS NOT NULL THEN
    v_elapsed := greatest(0, least(90, floor(extract(epoch FROM (p_now - v_last_presence_at)))::integer));
  END IF;

  v_total_seconds := v_online_seconds::bigint + v_elapsed;
  v_new_cycles := floor(v_total_seconds / 1800)::bigint;
  v_next_online := mod(v_total_seconds, 1800)::integer;
  v_award_login := NOT v_login_awarded;

  UPDATE public.guild_daily_member_progress
     SET login_completed_at = coalesce(login_completed_at, p_now),
         online_seconds = v_next_online,
         online_cycles_completed = online_cycles_completed + v_new_cycles,
         last_presence_at = p_now,
         login_xp_awarded = true,
         online_xp_awarded = online_xp_awarded OR v_new_cycles > 0,
         updated_at = p_now
   WHERE guild_id = v_guild_id
     AND user_id = p_user_id
     AND task_date = v_task_date;

  IF v_award_login THEN
    PERFORM private.add_guild_xp_with_ledger(
      v_guild_id, 15::bigint, p_user_id, p_user_id,
      'task', 'login',
      'login:' || v_guild_id::text || ':' || p_user_id::text || ':' || v_task_date::text,
      v_task_date, NULL, NULL, NULL, '{}'::jsonb
    );
  END IF;

  IF v_new_cycles > 0 THEN
    INSERT INTO public.guild_daily_task_claims
      (guild_id, user_id, task_date, task_key, cycle_number, xp_awarded, awarded_at)
    SELECT v_guild_id, p_user_id, v_task_date, 'online', cycles.cycle_number, 10, p_now
      FROM generate_series(
        v_online_cycles_completed + 1,
        v_online_cycles_completed + v_new_cycles
      ) AS cycles(cycle_number)
    ON CONFLICT DO NOTHING;

    GET DIAGNOSTICS v_inserted = ROW_COUNT;
    IF v_inserted > 0 THEN
      PERFORM private.add_guild_xp_with_ledger(
        v_guild_id, v_inserted * 10::bigint, p_user_id, p_user_id,
        'task', 'online',
        'online:' || v_guild_id::text || ':' || p_user_id::text || ':' ||
          v_task_date::text || ':' || (v_online_cycles_completed + 1)::text || ':' ||
          (v_online_cycles_completed + v_new_cycles)::text,
        v_task_date, v_online_cycles_completed + 1, NULL, NULL,
        jsonb_build_object('cycles', v_new_cycles, 'cycle_end', v_online_cycles_completed + v_new_cycles)
      );
    END IF;
  END IF;

  PERFORM private.award_guild_daily_login_bonus(v_guild_id, v_task_date, p_now, p_user_id);
END;
$function$;

CREATE OR REPLACE FUNCTION private.award_guild_daily_login_bonus(
  p_guild_id uuid,
  p_task_date date,
  p_now timestamptz,
  p_trigger_user_id uuid
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_member_count integer := 0;
  v_logged_in_count integer := 0;
  v_awarded_guild_id uuid;
  v_snapshot jsonb := '[]'::jsonb;
  v_trigger_name text;
BEGIN
  IF p_guild_id IS NULL OR p_task_date IS NULL OR p_now IS NULL OR p_trigger_user_id IS NULL THEN
    RETURN;
  END IF;

  -- Fast path: most heartbeats do not meet the group-login threshold.
  SELECT count(*)::integer,
         count(*) FILTER (WHERE p.login_completed_at IS NOT NULL)::integer
    INTO v_member_count, v_logged_in_count
    FROM public.guild_members m
    LEFT JOIN public.guild_daily_member_progress p
      ON p.guild_id = m.guild_id
     AND p.user_id = m.user_id
     AND p.task_date = p_task_date
   WHERE m.guild_id = p_guild_id;

  IF v_member_count < 2 OR v_logged_in_count < least(v_member_count, 3) THEN
    RETURN;
  END IF;

  -- The progress row is already locked by record_guild_presence. Acquire the
  -- guild lock only after that, then recheck before awarding the one-time bonus.
  PERFORM 1 FROM public.guilds WHERE id = p_guild_id FOR UPDATE;
  IF NOT FOUND THEN
    RETURN;
  END IF;

  SELECT count(*)::integer,
         count(*) FILTER (WHERE p.login_completed_at IS NOT NULL)::integer
    INTO v_member_count, v_logged_in_count
    FROM public.guild_members m
    LEFT JOIN public.guild_daily_member_progress p
      ON p.guild_id = m.guild_id
     AND p.user_id = m.user_id
     AND p.task_date = p_task_date
   WHERE m.guild_id = p_guild_id;

  IF v_member_count < 2 OR v_logged_in_count < least(v_member_count, 3) THEN
    RETURN;
  END IF;

  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'user_id', m.user_id,
    'username', coalesce(pp.username, '玩家')
  ) ORDER BY m.joined_at, m.user_id), '[]'::jsonb)
    INTO v_snapshot
    FROM public.guild_members m
    LEFT JOIN public.player_profiles pp ON pp.user_id = m.user_id
   WHERE m.guild_id = p_guild_id;

  SELECT coalesce(username, '玩家')
    INTO v_trigger_name
    FROM public.player_profiles
   WHERE user_id = p_trigger_user_id;

  INSERT INTO public.guild_daily_login_bonuses(guild_id, task_date, awarded_at)
  VALUES (p_guild_id, p_task_date, p_now)
  ON CONFLICT (guild_id, task_date) DO NOTHING
  RETURNING guild_id INTO v_awarded_guild_id;

  IF FOUND THEN
    PERFORM private.add_guild_xp_with_ledger(
      p_guild_id, 20::bigint, p_trigger_user_id, p_trigger_user_id,
      'task', 'all_login',
      'all_login:' || p_guild_id::text || ':' || p_task_date::text,
      p_task_date, NULL, NULL, NULL,
      jsonb_build_object(
        'trigger_member_id', p_trigger_user_id,
        'trigger_member_name', v_trigger_name,
        'member_snapshot', v_snapshot,
        'reward_scope', 'guild'
      )
    );
  END IF;
END;
$function$;
