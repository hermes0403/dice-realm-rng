-- Return the committed game-save snapshot from weather converter transactions.
CREATE OR REPLACE FUNCTION public.convert_weather_with_glove(p_scope text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_uid uuid := auth.uid();
  v_save jsonb;
  v_state public.realm_weather_state%rowtype;
  v_now timestamptz;
  v_now_ms bigint;
  v_save_updated_at timestamptz;
  v_last_ms bigint;
  v_type text;
  v_name text;
  v_until timestamptz;
  v_scope text := lower(coalesce(p_scope, 'global'));
  v_has_converter boolean := false;
  v_is_equipped boolean := false;
  v_time_crystal_applied boolean := false;
BEGIN
  IF v_uid IS NULL THEN RAISE EXCEPTION '請先登入雲端帳號'; END IF;
  IF v_scope NOT IN ('global','personal') THEN RAISE EXCEPTION '無效的天氣影響範圍'; END IF;

  SELECT save_data INTO v_save
    FROM public.game_saves
   WHERE user_id = v_uid
   FOR UPDATE;
  IF v_save IS NULL THEN RAISE EXCEPTION '找不到雲端存檔，請先同步遊戲進度'; END IF;

  v_now := clock_timestamp();
  v_now_ms := floor(extract(epoch FROM v_now) * 1000)::bigint;

  v_has_converter :=
    coalesce((v_save->'items'->>'g7')::integer, 0) > 0
    OR coalesce((v_save->'gloves'->>'g7')::integer, 0) > 0;
  v_is_equipped :=
    coalesce(v_save->>'equippedItem', '') = 'g7'
    OR (coalesce(v_save->>'equipped', '') = 'g7'
        AND coalesce((v_save->'gloves'->>'g7')::integer, 0) > 0);
  IF NOT v_has_converter OR NOT v_is_equipped THEN
    RAISE EXCEPTION '必須先持有並啟用天氣轉換器';
  END IF;

  v_last_ms := greatest(0, coalesce((v_save->>'weatherConvertAt')::bigint,0));
  IF v_now_ms - v_last_ms < 3600000 THEN
    RAISE EXCEPTION '天氣轉換器仍在冷卻中（每小時一次）';
  END IF;

  IF v_scope = 'global' THEN
    SELECT * INTO v_state
      FROM public.realm_weather_state
     WHERE singleton = true
     FOR UPDATE;
    IF v_state.weather_type IN ('crystal','hell','shark') AND v_state.ends_at > v_now THEN
      RAISE EXCEPTION '水晶／地獄／鯊鯊天氣期間不可被其他天氣打斷';
    END IF;
    v_time_crystal_applied := coalesce(v_state.time_crystal_pending, false);
  END IF;

  v_type := (ARRAY['rain','snow','thunder'])[1 + floor(random()*3)::integer];
  v_until := v_now + interval '5 minutes';
  IF v_scope = 'global' AND v_time_crystal_applied THEN
    v_until := v_until + interval '1 minute';
  END IF;

  SELECT coalesce(nullif(left(username,20),''),'玩家')
    INTO v_name
    FROM public.player_profiles
   WHERE user_id = v_uid;
  IF v_name IS NULL THEN
    v_name := coalesce(nullif(left(v_save->>'name',20),''),'玩家');
  END IF;

  UPDATE public.game_saves
     SET save_data = jsonb_set(v_save,'{weatherConvertAt}',to_jsonb(v_now_ms),true),
         updated_at = v_now
   WHERE user_id = v_uid
   RETURNING save_data,updated_at INTO v_save,v_save_updated_at;

  IF v_scope = 'personal' THEN
    INSERT INTO public.player_weather_overrides(user_id,weather_type,ends_at,set_by,updated_at)
    VALUES(v_uid,v_type,v_until,v_name,v_now)
    ON CONFLICT(user_id) DO UPDATE
      SET weather_type=EXCLUDED.weather_type,
          ends_at=EXCLUDED.ends_at,
          set_by=EXCLUDED.set_by,
          updated_at=EXCLUDED.updated_at;
  ELSE
    UPDATE public.realm_weather_state
       SET weather_type = v_type,
           ends_at = v_until,
           summoned_by = v_name,
           updated_at = v_now,
           time_crystal_pending = CASE WHEN v_time_crystal_applied THEN false ELSE time_crystal_pending END,
           time_crystal_armed_at = CASE WHEN v_time_crystal_applied THEN null ELSE time_crystal_armed_at END
     WHERE singleton = true;
  END IF;

  RETURN jsonb_build_object(
    'weather_type', v_type,
    'ends_at', v_until,
    'summoned_by', v_name,
    'updated_at', v_now,
    'weather_convert_at', v_now_ms,
    'save_data', v_save,
    'save_updated_at', v_save_updated_at,
    'scope', v_scope,
    'time_crystal_applied', v_time_crystal_applied,
    'time_crystal_pending',
      CASE WHEN v_scope = 'global' AND v_time_crystal_applied THEN false
           WHEN v_scope = 'global' THEN coalesce(v_state.time_crystal_pending, false)
           ELSE null END
  );
END;
$function$;

REVOKE ALL ON FUNCTION public.convert_weather_with_glove(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.convert_weather_with_glove(text) TO authenticated, service_role;
