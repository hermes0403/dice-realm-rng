-- T-0241: event egg purchases and hatching must mutate the authoritative save.
CREATE OR REPLACE FUNCTION public.purchase_event_egg()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_user_id uuid := auth.uid();
  v_save jsonb;
  v_gift_coins bigint;
  v_eggs integer;
  v_pets integer;
  v_grant_data jsonb;
  v_grant_total integer;
  v_grant_consumed integer;
  v_now timestamptz;
  v_updated_at timestamptz;
BEGIN
  IF v_user_id IS NULL THEN RAISE EXCEPTION '請先登入'; END IF;

  SELECT save_data INTO v_save
    FROM public.game_saves
   WHERE user_id = v_user_id
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION '找不到雲端存檔，請重新登入'; END IF;
  v_now := clock_timestamp();

  v_gift_coins := greatest(0, coalesce(nullif(v_save->>'giftCoins','')::bigint,0));
  SELECT dice_grants INTO v_grant_data
    FROM public.player_grants WHERE user_id=v_user_id FOR UPDATE;
  v_grant_total := greatest(0,coalesce(nullif(v_grant_data->>'event_egg','')::integer,0));
  v_grant_consumed := greatest(0,coalesce(nullif(v_save->'adminGrantApplied'->>'event_egg','')::integer,0));
  v_eggs := greatest(0,v_grant_total-v_grant_consumed)
          + greatest(0,coalesce(nullif(v_save->>'purchasedEventEggs','')::integer,0));
  v_pets := CASE WHEN jsonb_typeof(v_save->'pets')='array'
    THEN jsonb_array_length(v_save->'pets') ELSE 0 END;

  IF v_gift_coins < 10 THEN RAISE EXCEPTION '禮物幣不足，需要 10 枚'; END IF;
  IF v_pets + v_eggs >= 20 THEN RAISE EXCEPTION '寵物背包已滿，請先整理背包'; END IF;

  v_save := jsonb_set(v_save,'{giftCoins}',to_jsonb(v_gift_coins-10),true);
  v_save := jsonb_set(v_save,'{purchasedEventEggs}',
    to_jsonb(greatest(0,coalesce(nullif(v_save->>'purchasedEventEggs','')::integer,0))+1),true);

  UPDATE public.game_saves SET save_data=v_save,updated_at=v_now
   WHERE user_id=v_user_id
   RETURNING save_data,updated_at INTO v_save,v_updated_at;

  RETURN jsonb_build_object('ok',true,'save_data',v_save,'updated_at',v_updated_at);
END;
$function$;

REVOKE ALL ON FUNCTION public.purchase_event_egg() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.purchase_event_egg() TO authenticated, service_role;


CREATE OR REPLACE FUNCTION public.hatch_event_egg()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_user_id uuid := auth.uid();
  v_save jsonb;
  v_pets jsonb;
  v_pet_id text;
  v_pet jsonb;
  v_roll numeric;
  v_weight_roll numeric;
  v_weight_min bigint;
  v_weight_max bigint;
  v_kg bigint;
  v_variant text;
  v_purchased integer;
  v_granted integer;
  v_grant_data jsonb;
  v_grant_total integer;
  v_grant_consumed integer;
  v_event_eggs_remaining integer;
  v_grants jsonb;
  v_discovered jsonb;
  v_now timestamptz;
  v_updated_at timestamptz;
BEGIN
  IF v_user_id IS NULL THEN RAISE EXCEPTION '請先登入'; END IF;

  SELECT save_data INTO v_save
    FROM public.game_saves
   WHERE user_id=v_user_id
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION '找不到雲端存檔，請重新登入'; END IF;
  v_now := clock_timestamp();

  v_pets := CASE WHEN jsonb_typeof(v_save->'pets')='array' THEN v_save->'pets' ELSE '[]'::jsonb END;
  IF jsonb_array_length(v_pets)>=20 THEN RAISE EXCEPTION '寵物背包已滿（20/20），請先出售寵物再孵化'; END IF;

  SELECT dice_grants INTO v_grant_data
    FROM public.player_grants WHERE user_id=v_user_id FOR UPDATE;
  v_grant_total := greatest(0,coalesce(nullif(v_grant_data->>'event_egg','')::integer,0));
  v_grant_consumed := greatest(0,coalesce(nullif(v_save->'adminGrantApplied'->>'event_egg','')::integer,0));
  v_granted := greatest(0,v_grant_total-v_grant_consumed);
  v_purchased := greatest(0,coalesce(nullif(v_save->>'purchasedEventEggs','')::integer,0));
  IF v_purchased+v_granted<1 THEN RAISE EXCEPTION '目前沒有節日蛋'; END IF;

  IF v_purchased>0 THEN
    v_save := jsonb_set(v_save,'{purchasedEventEggs}',to_jsonb(v_purchased-1),true);
    v_event_eggs_remaining := v_granted;
  ELSE
    IF NOT (v_granted > 0) THEN RAISE EXCEPTION '目前沒有節日蛋'; END IF;
    v_grants := CASE WHEN jsonb_typeof(v_save->'adminGrantApplied')='object'
      THEN v_save->'adminGrantApplied' ELSE '{}'::jsonb END;
    v_grants := jsonb_set(v_grants,'{event_egg}',to_jsonb(v_grant_consumed+1),true);
    v_save := jsonb_set(v_save,'{adminGrantApplied}',v_grants,true);
    v_event_eggs_remaining := greatest(0,v_grant_total-v_grant_consumed-1);
  END IF;

  -- Match the existing six-pet event pool exactly; reward-only guild pets are excluded.
  v_roll := random()*100;
  v_pet_id := CASE
    WHEN v_roll < 45 THEN 'christmas_snowball_rabbit'
    WHEN v_roll < 75 THEN 'christmas_penguin'
    WHEN v_roll < 89.6 THEN 'christmas_snowman'
    WHEN v_roll < 98.1 THEN 'christmas_sleigh_reindeer'
    WHEN v_roll < 99.6 THEN 'christmas_candy_cane_elf'
    ELSE 'christmas_reindeer_king'
  END;

  v_weight_roll := random()*100;
  IF v_weight_roll < 70 THEN v_weight_min:=1; v_weight_max:=50;
  ELSIF v_weight_roll < 90 THEN v_weight_min:=51; v_weight_max:=99;
  ELSIF v_weight_roll < 98 THEN v_weight_min:=100; v_weight_max:=200;
  ELSIF v_weight_roll < 99.5 THEN v_weight_min:=201; v_weight_max:=500;
  ELSIF v_weight_roll < 99.75 THEN v_weight_min:=501; v_weight_max:=1000;
  ELSIF v_weight_roll < 99.87 THEN v_weight_min:=1001; v_weight_max:=2000;
  ELSIF v_weight_roll < 99.93 THEN v_weight_min:=2001; v_weight_max:=5000;
  ELSIF v_weight_roll < 99.955 THEN v_weight_min:=5001; v_weight_max:=10000;
  ELSIF v_weight_roll < 99.975 THEN v_weight_min:=10001; v_weight_max:=40000;
  ELSIF v_weight_roll < 99.985 THEN v_weight_min:=40001; v_weight_max:=100000;
  ELSIF v_weight_roll < 99.990 THEN v_weight_min:=100001; v_weight_max:=500000;
  ELSIF v_weight_roll < 99.993 THEN v_weight_min:=500001; v_weight_max:=3000000;
  ELSIF v_weight_roll < 99.995 THEN v_weight_min:=3000001; v_weight_max:=8000000;
  ELSIF v_weight_roll < 99.996 THEN v_weight_min:=8000001; v_weight_max:=10000000;
  ELSIF v_weight_roll < 99.999 THEN v_weight_min:=10000001; v_weight_max:=1000000000;
  ELSIF v_weight_roll < 99.9999 THEN v_weight_min:=1000000001; v_weight_max:=149597870699;
  ELSIF v_weight_roll < 99.999999 THEN v_weight_min:=149597870700; v_weight_max:=149597870700;
  ELSE v_weight_min:=1; v_weight_max:=50;
  END IF;
  v_kg := v_weight_min + floor(random()*(v_weight_max-v_weight_min+1))::bigint;

  v_roll := random()*100;
  v_variant := CASE WHEN v_roll < 0.1 THEN 'rainbow'
    WHEN v_roll < 1.1 THEN 'diamond'
    WHEN v_roll < 5 THEN 'golden' ELSE NULL END;

  v_pet := jsonb_build_object(
    'uid','pet-'||replace(gen_random_uuid()::text,'-',''),
    'id',v_pet_id,
    'sourceTier','event_egg',
    'source','event_egg',
    'variant',v_variant,
    'createdAt',v_now,
    'kg',v_kg
  );
  v_pets := v_pets || jsonb_build_array(v_pet);
  v_save := jsonb_set(v_save,'{pets}',v_pets,true);
  v_discovered := CASE WHEN jsonb_typeof(v_save->'petDiscovered')='object'
    THEN v_save->'petDiscovered' ELSE '{}'::jsonb END;
  v_save := jsonb_set(v_save,'{petDiscovered}',jsonb_set(v_discovered,ARRAY[v_pet_id],'true'::jsonb,true),true);

  UPDATE public.game_saves SET save_data=v_save,updated_at=v_now
   WHERE user_id=v_user_id
   RETURNING save_data,updated_at INTO v_save,v_updated_at;

  RETURN jsonb_build_object('ok',true,'pet',v_pet,'event_eggs_remaining',v_event_eggs_remaining,'save_data',v_save,'updated_at',v_updated_at);
END;
$function$;

REVOKE ALL ON FUNCTION public.hatch_event_egg() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.hatch_event_egg() TO authenticated, service_role;


-- T-0243: transaction timestamps must be captured after acquiring the save-row lock.
-- roll_dice also returns the latest save snapshot for idempotent duplicate requests.
DO $migration$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
BEGIN
  v_definition := pg_get_functiondef('public.roll_dice(uuid,text)'::regprocedure);

  v_old := $old$  select save_data into v_save from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;$old$;
  v_new := $new$  select save_data, updated_at into v_save, v_updated from public.game_saves where user_id=v_uid for update;
  if not found then raise exception 'cloud_save_not_found' using errcode='P0002'; end if;$new$;
  IF position(v_old in v_definition) = 0 THEN
    RAISE EXCEPTION 'T-0243 roll_dice save-lock block was not found';
  END IF;
  v_definition := replace(v_definition, v_old, v_new);

  v_old := $old$    return v_existing || jsonb_build_object('duplicate',true);$old$;
  v_new := $new$    return v_existing || jsonb_build_object('duplicate',true,'save_data',v_save,'updated_at',v_updated);$new$;
  IF position(v_old in v_definition) = 0 THEN
    RAISE EXCEPTION 'T-0243 roll_dice duplicate response was not found';
  END IF;
  v_definition := replace(v_definition, v_old, v_new);

  v_old := $old$  if p_device_id is null or length(p_device_id)<8 or length(p_device_id)>128 then$old$;
  v_new := $new$  -- Refresh transaction time only after the save row is locked and duplicate retries have returned.
  v_now := clock_timestamp();
  v_local_date := (v_now at time zone 'Asia/Taipei')::date;
  v_updated := v_now;

  if p_device_id is null or length(p_device_id)<8 or length(p_device_id)>128 then$new$;
  IF position(v_old in v_definition) = 0 THEN
    RAISE EXCEPTION 'T-0243 roll_dice post-lock timestamp point was not found';
  END IF;
  v_definition := replace(v_definition, v_old, v_new);
  EXECUTE v_definition;

  v_definition := pg_get_functiondef('public.sell_owned_dice(uuid,text,jsonb)'::regprocedure);
  v_old := $old$  if not found then
    raise exception 'cloud_save_not_found' using errcode = 'P0002';
  end if;

  -- Idempotent retries return the latest authoritative snapshot, not a stale
  -- snapshot from the original request.$old$;
  v_new := $new$  if not found then
    raise exception 'cloud_save_not_found' using errcode = 'P0002';
  end if;
  -- Refresh the timestamp after waiting for the authoritative save-row lock.
  v_now := clock_timestamp();

  -- Idempotent retries return the latest authoritative snapshot, not a stale
  -- snapshot from the original request.$new$;
  IF position(v_old in v_definition) = 0 THEN
    RAISE EXCEPTION 'T-0243 sell_owned_dice post-lock timestamp point was not found';
  END IF;
  v_definition := replace(v_definition, v_old, v_new);
  EXECUTE v_definition;
END;
$migration$;
