-- T-0247: timed and all-player multiplier settings, with automatic restoration.
ALTER TABLE public.admin_player_multipliers
  ADD COLUMN IF NOT EXISTS expires_at timestamptz,
  ADD COLUMN IF NOT EXISTS previous_settings jsonb;

CREATE OR REPLACE FUNCTION public.admin_set_player_multipliers_v2(
  p_admin_user_id uuid,
  p_admin_email text,
  p_target_user_id uuid,
  p_luck_percent integer,
  p_speed_percent integer,
  p_fusion_percent integer,
  p_money_multiplier integer,
  p_duration_hours integer
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE
  v_admin_email text;
  v_username text;
  v_before jsonb;
  v_after jsonb;
  v_previous jsonb;
  v_old_expires timestamptz;
  v_expires timestamptz;
  v_now timestamptz := pg_catalog.clock_timestamp();
BEGIN
  SELECT pg_catalog.lower(u.email) INTO v_admin_email
    FROM auth.users u WHERE u.id = p_admin_user_id;
  IF v_admin_email IS DISTINCT FROM 'toby110403@gmail.com'
     OR pg_catalog.lower(coalesce(p_admin_email,'')) IS DISTINCT FROM 'toby110403@gmail.com' THEN
    RAISE EXCEPTION 'admin_only' USING errcode='42501';
  END IF;
  IF p_target_user_id IS NULL
     OR p_luck_percent IS NULL OR p_luck_percent NOT BETWEEN 0 AND 600
     OR p_speed_percent IS NULL OR p_speed_percent NOT BETWEEN 0 AND 600
     OR p_fusion_percent IS NULL OR p_fusion_percent NOT BETWEEN 0 AND 600
     OR p_money_multiplier IS NULL OR p_money_multiplier NOT BETWEEN 0 AND 600
     OR p_duration_hours IS NULL OR p_duration_hours NOT BETWEEN 0 AND 720 THEN
    RAISE EXCEPTION 'invalid_player_multipliers' USING errcode='22023';
  END IF;

  SELECT coalesce(pp.username, au.raw_user_meta_data->>'username', '玩家')
    INTO v_username
    FROM auth.users au LEFT JOIN public.player_profiles pp ON pp.user_id=au.id
   WHERE au.id=p_target_user_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'target_user_not_found' USING errcode='P0002'; END IF;

  SELECT jsonb_build_object('luck_percent',m.luck_percent,'speed_percent',m.speed_percent,
           'fusion_percent',m.fusion_percent,'money_multiplier',m.money_multiplier),
         m.previous_settings, m.expires_at
    INTO v_before, v_previous, v_old_expires
    FROM public.admin_player_multipliers m
   WHERE m.user_id=p_target_user_id FOR UPDATE;

  IF v_before IS NULL THEN
    v_before := jsonb_build_object('luck_percent',0,'speed_percent',0,'fusion_percent',0,'money_multiplier',0);
  ELSIF v_old_expires IS NOT NULL AND v_old_expires <= v_now THEN
    v_before := coalesce(v_previous, v_before);
  END IF;

  v_after := jsonb_build_object('luck_percent',p_luck_percent,'speed_percent',p_speed_percent,
    'fusion_percent',p_fusion_percent,'money_multiplier',p_money_multiplier);
  v_expires := CASE WHEN p_duration_hours=0 THEN NULL
    ELSE v_now + pg_catalog.make_interval(hours => p_duration_hours) END;
  IF p_duration_hours > 0 THEN
    IF v_old_expires > v_now THEN v_previous := coalesce(v_previous, v_before);
    ELSE v_previous := v_before;
    END IF;
  ELSE
    v_previous := NULL;
  END IF;

  INSERT INTO public.admin_player_multipliers(
    user_id,luck_percent,speed_percent,fusion_percent,money_multiplier,
    updated_by,updated_by_email,updated_at,expires_at,previous_settings
  ) VALUES (
    p_target_user_id,p_luck_percent,p_speed_percent,p_fusion_percent,p_money_multiplier,
    p_admin_user_id,v_admin_email,v_now,v_expires,v_previous
  )
  ON CONFLICT(user_id) DO UPDATE SET
    luck_percent=excluded.luck_percent,
    speed_percent=excluded.speed_percent,
    fusion_percent=excluded.fusion_percent,
    money_multiplier=excluded.money_multiplier,
    updated_by=excluded.updated_by,
    updated_by_email=excluded.updated_by_email,
    updated_at=excluded.updated_at,
    expires_at=excluded.expires_at,
    previous_settings=excluded.previous_settings;

  INSERT INTO public.admin_player_multiplier_audit(
    admin_user_id,admin_email,target_user_id,target_username,before_settings,after_settings,created_at
  ) VALUES (
    p_admin_user_id,v_admin_email,p_target_user_id,v_username,
    v_before,v_after || jsonb_build_object('expires_at',v_expires,'duration_hours',p_duration_hours),v_now
  );
  RETURN jsonb_build_object('success',true,'username',v_username,'settings',v_after,
    'expires_at',v_expires,'updated_at',v_now);
END;
$function$;

REVOKE ALL ON FUNCTION public.admin_set_player_multipliers_v2(uuid,text,uuid,integer,integer,integer,integer,integer)
  FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.admin_set_player_multipliers_v2(uuid,text,uuid,integer,integer,integer,integer,integer)
  TO service_role;

CREATE OR REPLACE FUNCTION public.admin_set_all_player_multipliers_v1(
  p_admin_user_id uuid,
  p_admin_email text,
  p_luck_percent integer,
  p_speed_percent integer,
  p_fusion_percent integer,
  p_money_multiplier integer,
  p_duration_hours integer
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE
  v_admin_email text;
  v_user record;
  v_before jsonb;
  v_after jsonb;
  v_previous jsonb;
  v_old_expires timestamptz;
  v_expires timestamptz;
  v_now timestamptz := pg_catalog.clock_timestamp();
  v_count integer := 0;
BEGIN
  SELECT pg_catalog.lower(u.email) INTO v_admin_email
    FROM auth.users u WHERE u.id=p_admin_user_id;
  IF v_admin_email IS DISTINCT FROM 'toby110403@gmail.com'
     OR pg_catalog.lower(coalesce(p_admin_email,'')) IS DISTINCT FROM 'toby110403@gmail.com' THEN
    RAISE EXCEPTION 'admin_only' USING errcode='42501';
  END IF;
  IF p_luck_percent IS NULL OR p_luck_percent NOT BETWEEN 0 AND 600
     OR p_speed_percent IS NULL OR p_speed_percent NOT BETWEEN 0 AND 600
     OR p_fusion_percent IS NULL OR p_fusion_percent NOT BETWEEN 0 AND 600
     OR p_money_multiplier IS NULL OR p_money_multiplier NOT BETWEEN 0 AND 600
     OR p_duration_hours IS NULL OR p_duration_hours NOT BETWEEN 0 AND 720 THEN
    RAISE EXCEPTION 'invalid_player_multipliers' USING errcode='22023';
  END IF;

  v_after := jsonb_build_object('luck_percent',p_luck_percent,'speed_percent',p_speed_percent,
    'fusion_percent',p_fusion_percent,'money_multiplier',p_money_multiplier);
  v_expires := CASE WHEN p_duration_hours=0 THEN NULL
    ELSE v_now + pg_catalog.make_interval(hours => p_duration_hours) END;

  FOR v_user IN
    SELECT au.id, coalesce(pp.username,au.raw_user_meta_data->>'username','玩家') AS username
      FROM auth.users au LEFT JOIN public.player_profiles pp ON pp.user_id=au.id
     ORDER BY au.created_at, au.id
  LOOP
    v_before := jsonb_build_object('luck_percent',0,'speed_percent',0,'fusion_percent',0,'money_multiplier',0);
    v_previous := NULL;
    v_old_expires := NULL;
    SELECT jsonb_build_object('luck_percent',m.luck_percent,'speed_percent',m.speed_percent,
             'fusion_percent',m.fusion_percent,'money_multiplier',m.money_multiplier),
           m.previous_settings,m.expires_at
      INTO v_before,v_previous,v_old_expires
      FROM public.admin_player_multipliers m
     WHERE m.user_id=v_user.id FOR UPDATE;

    IF v_before IS NULL THEN
      v_before := jsonb_build_object('luck_percent',0,'speed_percent',0,'fusion_percent',0,'money_multiplier',0);
    END IF;
    IF v_old_expires IS NOT NULL AND v_old_expires <= v_now THEN
      v_before := coalesce(v_previous,v_before);
    END IF;
    IF p_duration_hours > 0 THEN
      IF v_old_expires > v_now THEN v_previous := coalesce(v_previous,v_before);
      ELSE v_previous := v_before;
      END IF;
    ELSE
      v_previous := NULL;
    END IF;

    INSERT INTO public.admin_player_multipliers(
      user_id,luck_percent,speed_percent,fusion_percent,money_multiplier,
      updated_by,updated_by_email,updated_at,expires_at,previous_settings
    ) VALUES (
      v_user.id,p_luck_percent,p_speed_percent,p_fusion_percent,p_money_multiplier,
      p_admin_user_id,v_admin_email,v_now,v_expires,v_previous
    )
    ON CONFLICT(user_id) DO UPDATE SET
      luck_percent=excluded.luck_percent,
      speed_percent=excluded.speed_percent,
      fusion_percent=excluded.fusion_percent,
      money_multiplier=excluded.money_multiplier,
      updated_by=excluded.updated_by,
      updated_by_email=excluded.updated_by_email,
      updated_at=excluded.updated_at,
      expires_at=excluded.expires_at,
      previous_settings=excluded.previous_settings;

    INSERT INTO public.admin_player_multiplier_audit(
      admin_user_id,admin_email,target_user_id,target_username,before_settings,after_settings,created_at
    ) VALUES (
      p_admin_user_id,v_admin_email,v_user.id,v_user.username,v_before,
      v_after || jsonb_build_object('expires_at',v_expires,'duration_hours',p_duration_hours),v_now
    );
    v_count := v_count + 1;
  END LOOP;

  RETURN jsonb_build_object('success',true,'affected_count',v_count,'settings',v_after,
    'expires_at',v_expires,'updated_at',v_now);
END;
$function$;

REVOKE ALL ON FUNCTION public.admin_set_all_player_multipliers_v1(uuid,text,integer,integer,integer,integer,integer)
  FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.admin_set_all_player_multipliers_v1(uuid,text,integer,integer,integer,integer,integer)
  TO service_role;

CREATE OR REPLACE FUNCTION private.expire_admin_player_multipliers()
RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE
  v_row record;
  v_now timestamptz := pg_catalog.clock_timestamp();
  v_before jsonb;
  v_after jsonb;
  v_username text;
  v_count integer := 0;
BEGIN
  FOR v_row IN
    SELECT m.user_id,m.luck_percent,m.speed_percent,m.fusion_percent,m.money_multiplier,m.previous_settings
      FROM public.admin_player_multipliers m
     WHERE m.expires_at IS NOT NULL AND m.expires_at <= v_now
     FOR UPDATE SKIP LOCKED
  LOOP
    v_before := jsonb_build_object('luck_percent',v_row.luck_percent,'speed_percent',v_row.speed_percent,
      'fusion_percent',v_row.fusion_percent,'money_multiplier',v_row.money_multiplier);
    v_after := coalesce(v_row.previous_settings,
      jsonb_build_object('luck_percent',0,'speed_percent',0,'fusion_percent',0,'money_multiplier',0));
    SELECT coalesce(pp.username,au.raw_user_meta_data->>'username','玩家') INTO v_username
      FROM auth.users au LEFT JOIN public.player_profiles pp ON pp.user_id=au.id
     WHERE au.id=v_row.user_id;

    UPDATE public.admin_player_multipliers
       SET luck_percent=coalesce(nullif(v_after->>'luck_percent','')::integer,0),
           speed_percent=coalesce(nullif(v_after->>'speed_percent','')::integer,0),
           fusion_percent=coalesce(nullif(v_after->>'fusion_percent','')::integer,0),
           money_multiplier=coalesce(nullif(v_after->>'money_multiplier','')::integer,0),
           expires_at=NULL,previous_settings=NULL,updated_by=NULL,
           updated_by_email='系統自動到期',updated_at=v_now
     WHERE user_id=v_row.user_id;

    INSERT INTO public.admin_player_multiplier_audit(
      admin_user_id,admin_email,target_user_id,target_username,before_settings,after_settings,created_at
    ) VALUES (NULL,'系統自動到期',v_row.user_id,coalesce(v_username,'玩家'),
      v_before,v_after || jsonb_build_object('expired',true),v_now);
    v_count := v_count + 1;
  END LOOP;
  RETURN v_count;
END;
$function$;

REVOKE ALL ON FUNCTION private.expire_admin_player_multipliers() FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION private.expire_admin_player_multipliers() TO service_role;

DO $schedule$
DECLARE
  v_job_id bigint;
BEGIN
  SELECT jobid INTO v_job_id FROM cron.job WHERE jobname='expire-admin-player-multipliers';
  IF v_job_id IS NOT NULL THEN PERFORM cron.unschedule(v_job_id); END IF;
  PERFORM cron.schedule(
    'expire-admin-player-multipliers',
    '* * * * *',
    'SELECT private.expire_admin_player_multipliers();'
  );
END;
$schedule$;
