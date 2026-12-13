-- T-0248: stop repeated daily-login bonus checks from taking the shared guild lock.
-- Once a guild has received the bonus for this Taipei date, subsequent 60s
-- presence heartbeats can return using the unique (guild_id, task_date) lookup.
-- The second check after FOR UPDATE handles concurrent first-time awards safely.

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

  -- Fast exit for every heartbeat after today's one-time reward was issued.
  IF EXISTS (
    SELECT 1
      FROM public.guild_daily_login_bonuses
     WHERE guild_id = p_guild_id
       AND task_date = p_task_date
  ) THEN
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

  -- Serialize only the first award attempt. Recheck after locking because
  -- another heartbeat may have completed the award while this call waited.
  PERFORM 1 FROM public.guilds WHERE id = p_guild_id FOR UPDATE;
  IF NOT FOUND THEN
    RETURN;
  END IF;

  IF EXISTS (
    SELECT 1
      FROM public.guild_daily_login_bonuses
     WHERE guild_id = p_guild_id
       AND task_date = p_task_date
  ) THEN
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
