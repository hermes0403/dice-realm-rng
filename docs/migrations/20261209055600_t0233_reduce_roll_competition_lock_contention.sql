-- T-0233: allow concurrent rare-dice competition roll submissions.
-- The active competition row is read-only during a roll. FOR UPDATE serialized
-- every player's roll behind one global row lock and contributed to roll RPC
-- statement timeouts. FOR SHARE keeps the event stable against concurrent close
-- or edit operations while allowing concurrent roll transactions.
CREATE OR REPLACE FUNCTION private.guild_competition_record_dice_roll(
  p_user_id uuid,
  p_roll_request_id uuid,
  p_dice_id text,
  p_heaven_potion_mode text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_event public.guild_competitions%rowtype;
  v_guild_id uuid;
  v_dice record;
  v_inserted boolean := false;
  v_best bigint;
BEGIN
  IF p_user_id IS NULL OR p_roll_request_id IS NULL OR p_dice_id IS NULL
     OR length(btrim(p_dice_id)) = 0 OR length(p_dice_id) > 80
     OR (p_heaven_potion_mode IS NOT NULL
         AND p_heaven_potion_mode NOT IN ('angel1', 'angel2', 'angel3')) THEN
    RAISE EXCEPTION 'invalid_guild_dice_roll' USING errcode = '22023';
  END IF;

  IF p_heaven_potion_mode IS NOT NULL THEN
    RETURN jsonb_build_object('recorded', false, 'reason', 'heaven_potion_active');
  END IF;

  SELECT dice_id, dice_name, denominator
    INTO v_dice
    FROM private.pet_fusion_dice_catalog
   WHERE dice_id = p_dice_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'unknown_dice_id' USING errcode = '22023';
  END IF;

  SELECT *
    INTO v_event
    FROM public.guild_competitions
   WHERE competition_type = 'rarest_dice'
     AND status = 'active'
     AND (starts_at IS NULL OR starts_at <= clock_timestamp())
     AND (ends_at IS NULL OR ends_at > clock_timestamp())
   ORDER BY created_at DESC, id DESC
   LIMIT 1
   FOR SHARE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('recorded', false, 'reason', 'no_active_rarest_dice_event');
  END IF;

  SELECT guild_id
    INTO v_guild_id
    FROM public.guild_members
   WHERE user_id = p_user_id;
  IF v_guild_id IS NULL THEN
    RETURN jsonb_build_object('recorded', false, 'reason', 'not_in_guild');
  END IF;

  INSERT INTO public.guild_competition_dice_ledger(
    event_id, guild_id, user_id, roll_request_id, dice_id, dice_name, denominator
  ) VALUES (
    v_event.id, v_guild_id, p_user_id, p_roll_request_id,
    v_dice.dice_id, v_dice.dice_name, v_dice.denominator
  )
  ON CONFLICT(event_id, user_id, roll_request_id) DO NOTHING;
  v_inserted := FOUND;

  IF NOT v_inserted THEN
    SELECT best_denominator
      INTO v_best
      FROM public.guild_competition_scores
     WHERE event_id = v_event.id AND user_id = p_user_id AND guild_id = v_guild_id;
    RETURN jsonb_build_object(
      'recorded', false, 'duplicate', true, 'best_denominator', coalesce(v_best, 0)
    );
  END IF;

  INSERT INTO public.guild_competition_scores(
    event_id, guild_id, user_id, best_score, best_kg, best_dice_id, best_dice_name,
    best_denominator, recorded_at, is_active_member, updated_at
  ) VALUES (
    v_event.id, v_guild_id, p_user_id, v_dice.denominator, 0, v_dice.dice_id,
    v_dice.dice_name, v_dice.denominator, clock_timestamp(), true, clock_timestamp()
  )
  ON CONFLICT(event_id, user_id) DO UPDATE
    SET guild_id = EXCLUDED.guild_id,
        best_score = EXCLUDED.best_score,
        best_dice_id = EXCLUDED.best_dice_id,
        best_dice_name = EXCLUDED.best_dice_name,
        best_denominator = EXCLUDED.best_denominator,
        recorded_at = EXCLUDED.recorded_at,
        is_active_member = true,
        updated_at = clock_timestamp()
    WHERE public.guild_competition_scores.is_active_member
      AND public.guild_competition_scores.guild_id = EXCLUDED.guild_id
      AND EXCLUDED.best_denominator > coalesce(public.guild_competition_scores.best_denominator, 0)
  RETURNING best_denominator INTO v_best;

  IF v_best IS NULL THEN
    SELECT best_denominator
      INTO v_best
      FROM public.guild_competition_scores
     WHERE event_id = v_event.id AND user_id = p_user_id AND guild_id = v_guild_id;
  END IF;

  RETURN jsonb_build_object(
    'recorded', true,
    'best_denominator', coalesce(v_best, 0),
    'submitted_denominator', v_dice.denominator
  );
END;
$function$;
