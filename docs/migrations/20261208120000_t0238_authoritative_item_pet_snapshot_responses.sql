-- T-0238: return the committed save version from server-owned item and pet actions.
-- This lets the client advance its monotonic cloud snapshot baseline immediately.

CREATE OR REPLACE FUNCTION public.purchase_glove(p_glove_id text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_user_id uuid := auth.uid();
  v_price bigint;
  v_save jsonb;
  v_coins bigint;
  v_gloves jsonb;
  v_potions jsonb;
  v_inventory jsonb;
  v_reward_id text := NULL;
  v_reward_amount integer := 0;
  v_updated_at timestamptz;
BEGIN
  IF v_user_id IS NULL THEN RAISE EXCEPTION '請先登入'; END IF;

  v_price := CASE p_glove_id
    WHEN 'g1' THEN 100000
    WHEN 'g2' THEN 2000000
    WHEN 'g3' THEN 15000000
    WHEN 'g4' THEN 60000000
    WHEN 'g5' THEN 250000000
    WHEN 'g6' THEN 1000000000
    WHEN 'g8' THEN 5000000000
    WHEN 'g9' THEN 18000000000
    ELSE NULL
  END;
  IF v_price IS NULL THEN RAISE EXCEPTION '無效的手套商品'; END IF;

  SELECT save_data INTO v_save
    FROM public.game_saves WHERE user_id = v_user_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION '找不到雲端存檔，請重新登入'; END IF;
  IF coalesce(nullif(v_save->'gloves'->>p_glove_id, '')::integer, 0) > 0 THEN
    RAISE EXCEPTION '這副手套已經購買';
  END IF;

  v_coins := coalesce(nullif(v_save->>'coins', '')::bigint, 0);
  IF v_coins < v_price THEN RAISE EXCEPTION '金幣不足，請重新整理後再試'; END IF;
  v_coins := v_coins - v_price;

  v_gloves := CASE WHEN pg_catalog.jsonb_typeof(v_save->'gloves') = 'object'
    THEN v_save->'gloves' ELSE '{}'::jsonb END;
  v_gloves := v_gloves || pg_catalog.jsonb_build_object(p_glove_id, 1);
  v_save := pg_catalog.jsonb_set(v_save, '{coins}', pg_catalog.to_jsonb(v_coins), true);
  v_save := pg_catalog.jsonb_set(v_save, '{gloves}', v_gloves, true);
  v_save := pg_catalog.jsonb_set(v_save, '{equipped}', pg_catalog.to_jsonb(p_glove_id), true);

  -- The two achievement gloves grant their potion rewards in the same
  -- server transaction so the protected potion inventory cannot be lost.
  IF p_glove_id = 'g5' THEN
    v_reward_id := 'speed1';
    v_reward_amount := 1;
  ELSIF p_glove_id = 'g6' THEN
    v_reward_id := 'speed2';
    v_reward_amount := 2;
  END IF;
  IF v_reward_id IS NOT NULL THEN
    v_potions := CASE WHEN pg_catalog.jsonb_typeof(v_save->'potions') = 'object'
      THEN v_save->'potions' ELSE '{}'::jsonb END;
    v_inventory := CASE WHEN pg_catalog.jsonb_typeof(v_potions->'inventory') = 'object'
      THEN v_potions->'inventory' ELSE '{}'::jsonb END;
    v_inventory := pg_catalog.jsonb_set(
      v_inventory, ARRAY[v_reward_id],
      pg_catalog.to_jsonb(coalesce(nullif(v_inventory->>v_reward_id, '')::integer, 0) + v_reward_amount),
      true
    );
    v_potions := pg_catalog.jsonb_set(v_potions, '{inventory}', v_inventory, true);
    v_save := pg_catalog.jsonb_set(v_save, '{potions}', v_potions, true);
  END IF;

  UPDATE public.game_saves
     SET save_data = v_save, updated_at = pg_catalog.clock_timestamp()
   WHERE user_id = v_user_id
   RETURNING save_data, updated_at INTO v_save, v_updated_at;

  UPDATE public.player_profiles
     SET coins = v_coins, updated_at = v_updated_at
   WHERE user_id = v_user_id;

  RETURN pg_catalog.jsonb_build_object(
    'ok', true, 'coins', v_coins, 'gloves', v_gloves,
    'equipped', v_save->>'equipped', 'reward_id', v_reward_id,
    'reward_amount', v_reward_amount, 'save_data', v_save, 'updated_at', v_updated_at
  );
END;
$function$;
REVOKE ALL ON FUNCTION public.purchase_glove(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.purchase_glove(text) TO authenticated, service_role;


CREATE OR REPLACE FUNCTION public.sell_owned_pets(p_pet_uids text[])
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_user_id uuid := auth.uid();
  v_save jsonb;
  v_pet jsonb;
  v_rarity text;
  v_base_total numeric := 0;
  v_multiplier numeric := 1;
  v_payout numeric := 0;
  v_new_coins numeric := 0;
  v_sold_uids text[] := array[]::text[];
  v_requested_count integer := 0;
  v_remaining_pets jsonb;
  v_remaining_equipped jsonb;
  v_now timestamptz := clock_timestamp();
  v_updated_at timestamptz;
BEGIN
  IF v_user_id IS NULL THEN RAISE EXCEPTION '請先登入帳號'; END IF;
  IF p_pet_uids IS NULL OR cardinality(p_pet_uids) < 1 OR cardinality(p_pet_uids) > 20
     OR EXISTS (SELECT 1 FROM unnest(p_pet_uids) AS requested(uid)
                WHERE requested.uid IS NULL OR char_length(requested.uid) < 1 OR char_length(requested.uid) > 128) THEN
    RAISE EXCEPTION '出售清單格式錯誤';
  END IF;
  IF cardinality(p_pet_uids) <> (
    SELECT count(DISTINCT requested.uid) FROM unnest(p_pet_uids) AS requested(uid)
  ) THEN
    RAISE EXCEPTION '出售清單包含重複寵物識別碼' USING errcode = '22023';
  END IF;

  SELECT gs.save_data, gs.updated_at INTO v_save, v_updated_at
    FROM public.game_saves gs WHERE gs.user_id = v_user_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION '找不到雲端存檔，請重新登入後再試'; END IF;

  SELECT count(*) INTO v_requested_count
    FROM unnest(p_pet_uids) AS requested(uid)
   WHERE (SELECT count(*)
            FROM jsonb_array_elements(CASE WHEN jsonb_typeof(v_save->'pets') = 'array'
              THEN v_save->'pets' ELSE '[]'::jsonb END) AS owned(pet)
           WHERE owned.pet->>'uid' = requested.uid) = 1;
  IF v_requested_count <> cardinality(p_pet_uids) THEN
    RAISE EXCEPTION 'pet_sale_inventory_out_of_sync' USING errcode = 'P0002';
  END IF;

  FOR v_pet IN
    SELECT item.pet
      FROM jsonb_array_elements(CASE WHEN jsonb_typeof(v_save->'pets') = 'array'
        THEN v_save->'pets' ELSE '[]'::jsonb END) AS item(pet)
     WHERE coalesce(item.pet->>'uid', '') = ANY(p_pet_uids)
  LOOP
    IF NOT (coalesce(v_pet->>'uid', '') = ANY(v_sold_uids))
       AND NOT EXISTS (SELECT 1 FROM public.pet_sale_tombstones t
                        WHERE t.user_id = v_user_id AND t.pet_uid = v_pet->>'uid') THEN
      v_rarity := CASE
        WHEN v_pet->>'id' = 'christmas_snowball_rabbit' THEN 'common'
        WHEN v_pet->>'id' = 'christmas_penguin' THEN 'common'
        WHEN v_pet->>'id' = 'christmas_candy_cane_elf' THEN 'mythic'
        WHEN v_pet->>'id' = 'christmas_sleigh_reindeer' THEN 'legendary'
        WHEN v_pet->>'id' = 'christmas_snowman' THEN 'rare'
        WHEN v_pet->>'id' = 'christmas_reindeer_king' THEN 'secret'
        WHEN v_pet->>'id' = 'dumpling_mythic' THEN 'mythic'
        WHEN left(coalesce(v_pet->>'id', ''), 1) = 'c' THEN 'common'
        WHEN left(coalesce(v_pet->>'id', ''), 1) = 'r' THEN 'rare'
        WHEN left(coalesce(v_pet->>'id', ''), 1) = 'l' THEN 'legendary'
        WHEN left(coalesce(v_pet->>'id', ''), 1) = 'm' THEN 'mythic'
        WHEN left(coalesce(v_pet->>'id', ''), 1) = 's' THEN 'secret'
        ELSE 'common'
      END;
      v_base_total := v_base_total + CASE v_rarity
        WHEN 'common' THEN 100 WHEN 'rare' THEN 1000 WHEN 'legendary' THEN 10000
        WHEN 'mythic' THEN 50000 WHEN 'secret' THEN 100000 ELSE 100 END;
      v_sold_uids := array_append(v_sold_uids, v_pet->>'uid');
    END IF;
  END LOOP;

  IF cardinality(v_sold_uids) = 0 THEN
    RETURN jsonb_build_object(
      'success', true, 'sold_count', 0, 'coins_added', 0,
      'coins', coalesce((v_save->>'coins')::numeric, 0),
      'pets', CASE WHEN jsonb_typeof(v_save->'pets') = 'array' THEN v_save->'pets' ELSE '[]'::jsonb END,
      'equipped_pet_uids', CASE WHEN jsonb_typeof(v_save->'equippedPetUids') = 'array' THEN v_save->'equippedPetUids' ELSE '[]'::jsonb END,
      'save_data', v_save, 'updated_at', v_updated_at
    );
  END IF;

  SELECT greatest(
    1,
    coalesce((SELECT (a.details->>'multiplier')::numeric FROM public.admin_actions a
      WHERE a.action_type='coin_boost' AND a.details->>'scope'='all'
        AND (a.details->>'starts_at')::timestamptz <= v_now
        AND (a.details->>'expires_at')::timestamptz > v_now
      ORDER BY a.created_at DESC LIMIT 1), 1),
    coalesce((SELECT (a.details->>'multiplier')::numeric FROM public.admin_actions a
      WHERE a.action_type='coin_boost' AND a.details->>'scope'='single'
        AND a.details->>'target_user_id'=v_user_id::text
        AND (a.details->>'starts_at')::timestamptz <= v_now
        AND (a.details->>'expires_at')::timestamptz > v_now
      ORDER BY a.created_at DESC LIMIT 1), 1)
  ) INTO v_multiplier;

  v_payout := floor(v_base_total * v_multiplier);
  v_new_coins := floor(coalesce((v_save->>'coins')::numeric, 0) + v_payout);

  INSERT INTO public.pet_sale_tombstones(user_id, pet_uid, sold_at)
  SELECT v_user_id, sold_uid, v_now FROM unnest(v_sold_uids) AS sold(sold_uid)
  ON CONFLICT (user_id, pet_uid) DO NOTHING;

  SELECT coalesce(jsonb_agg(x.pet ORDER BY x.ordinality), '[]'::jsonb) INTO v_remaining_pets
    FROM jsonb_array_elements(CASE WHEN jsonb_typeof(v_save->'pets') = 'array'
      THEN v_save->'pets' ELSE '[]'::jsonb END) WITH ORDINALITY AS x(pet, ordinality)
   WHERE NOT (coalesce(x.pet->>'uid', '') = ANY(v_sold_uids));

  SELECT coalesce(jsonb_agg(to_jsonb(x.uid) ORDER BY x.ordinality), '[]'::jsonb) INTO v_remaining_equipped
    FROM jsonb_array_elements_text(CASE WHEN jsonb_typeof(v_save->'equippedPetUids') = 'array'
      THEN v_save->'equippedPetUids' ELSE '[]'::jsonb END) WITH ORDINALITY AS x(uid, ordinality)
   WHERE NOT (x.uid = ANY(v_sold_uids));

  UPDATE public.game_saves
     SET save_data = jsonb_set(
       jsonb_set(jsonb_set(v_save, '{pets}', v_remaining_pets, true),
         '{equippedPetUids}', v_remaining_equipped, true),
       '{coins}', to_jsonb(v_new_coins), true),
       updated_at = v_now
   WHERE user_id = v_user_id
   RETURNING save_data, updated_at INTO v_save, v_updated_at;

  UPDATE public.player_profiles
     SET coins = least(v_new_coins, 9223372036854775807)::bigint, updated_at = v_updated_at
   WHERE user_id = v_user_id;

  RETURN jsonb_build_object(
    'success', true, 'sold_count', cardinality(v_sold_uids),
    'coins_added', v_payout, 'coins', v_new_coins,
    'pets', v_remaining_pets, 'equipped_pet_uids', v_remaining_equipped,
    'save_data', v_save, 'updated_at', v_updated_at
  );
END;
$function$;

REVOKE ALL ON FUNCTION public.sell_owned_pets(text[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.sell_owned_pets(text[]) TO authenticated;


CREATE OR REPLACE FUNCTION public.craft_weather_converter()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_user_id uuid := auth.uid();
  v_save jsonb;
  v_bag jsonb;
  v_items jsonb;
  v_quest jsonb;
  v_updated_at timestamptz;
  v_now timestamptz := clock_timestamp();
  v_die_id text;
BEGIN
  IF v_user_id IS NULL THEN RAISE EXCEPTION '請先登入雲端帳號'; END IF;
  SELECT save_data INTO v_save FROM public.game_saves WHERE user_id=v_user_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION '找不到雲端存檔'; END IF;
  IF coalesce((v_save->'items'->>'g7')::integer,0) > 0 THEN
    RAISE EXCEPTION '天氣轉換器已經合成';
  END IF;

  v_bag := coalesce(v_save->'bag','{}'::jsonb);
  FOREACH v_die_id IN ARRAY ARRAY['d39','d42','d47','d51','d55'] LOOP
    IF coalesce((v_bag->>v_die_id)::integer,0) < 1 THEN
      RAISE EXCEPTION '天氣轉換器合成材料不足';
    END IF;
    v_bag := jsonb_set(v_bag, ARRAY[v_die_id],
      to_jsonb(greatest(0,(v_bag->>v_die_id)::integer-1)), true);
    IF coalesce((v_bag->>v_die_id)::integer,0) <= 0 THEN
      v_bag := v_bag - v_die_id;
    END IF;
  END LOOP;

  v_items := jsonb_set(coalesce(v_save->'items','{}'::jsonb),'{g7}','1'::jsonb,true);
  v_quest := coalesce(v_save->'quest','{}'::jsonb);
  v_quest := jsonb_set(v_quest,'{craft}',
    to_jsonb(greatest(0,coalesce((v_quest->>'craft')::integer,0))+1),true);
  v_save := jsonb_set(v_save,'{bag}',v_bag,true);
  v_save := jsonb_set(v_save,'{items}',v_items,true);
  v_save := jsonb_set(v_save,'{quest}',v_quest,true);

  UPDATE public.game_saves SET save_data=v_save,updated_at=v_now
   WHERE user_id=v_user_id RETURNING save_data,updated_at INTO v_save,v_updated_at;
  RETURN jsonb_build_object('ok',true,'save_data',v_save,'updated_at',v_updated_at);
END;
$function$;

REVOKE ALL ON FUNCTION public.craft_weather_converter() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.craft_weather_converter() TO authenticated, service_role;


CREATE OR REPLACE FUNCTION public.equip_player_item(p_item_id text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_user_id uuid := auth.uid();
  v_save jsonb;
  v_updated_at timestamptz;
BEGIN
  IF v_user_id IS NULL THEN RAISE EXCEPTION '請先登入雲端帳號'; END IF;
  IF p_item_id <> 'g7' THEN RAISE EXCEPTION '無效的道具'; END IF;
  SELECT save_data INTO v_save FROM public.game_saves WHERE user_id=v_user_id FOR UPDATE;
  IF NOT FOUND OR coalesce((v_save->'items'->>p_item_id)::integer,0) < 1 THEN
    RAISE EXCEPTION '尚未擁有此道具';
  END IF;
  v_save := jsonb_set(v_save,'{equippedItem}',to_jsonb(p_item_id),true);
  UPDATE public.game_saves SET save_data=v_save,updated_at=clock_timestamp()
   WHERE user_id=v_user_id RETURNING save_data,updated_at INTO v_save,v_updated_at;
  RETURN jsonb_build_object('ok',true,'save_data',v_save,'updated_at',v_updated_at);
END;
$function$;

REVOKE ALL ON FUNCTION public.equip_player_item(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.equip_player_item(text) TO authenticated, service_role;


CREATE OR REPLACE FUNCTION public.set_owned_pet_locked(p_pet_uid text, p_locked boolean)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_user_id uuid := auth.uid();
  v_save jsonb;
  v_pets jsonb;
  v_updated_at timestamptz;
  v_matches integer;
BEGIN
  IF v_user_id IS NULL THEN RAISE EXCEPTION '請先登入帳號'; END IF;
  IF p_pet_uid IS NULL OR length(p_pet_uid) < 1 OR length(p_pet_uid) > 128 THEN
    RAISE EXCEPTION '寵物識別資料錯誤' USING errcode='22023';
  END IF;
  SELECT save_data INTO v_save FROM public.game_saves WHERE user_id=v_user_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION '找不到雲端存檔'; END IF;

  SELECT count(*) INTO v_matches
    FROM jsonb_array_elements(CASE WHEN jsonb_typeof(v_save->'pets')='array'
      THEN v_save->'pets' ELSE '[]'::jsonb END) AS owned(pet)
   WHERE owned.pet->>'uid'=p_pet_uid;
  IF v_matches <> 1 THEN RAISE EXCEPTION 'pet_not_owned' USING errcode='P0002'; END IF;

  SELECT coalesce(jsonb_agg(
    CASE WHEN pet->>'uid'=p_pet_uid
      THEN CASE WHEN p_locked THEN jsonb_set(pet,'{locked}','true'::jsonb,true)
                ELSE pet - 'locked' END
      ELSE pet END
    ORDER BY ordinality
  ),'[]'::jsonb) INTO v_pets
  FROM jsonb_array_elements(CASE WHEN jsonb_typeof(v_save->'pets')='array'
    THEN v_save->'pets' ELSE '[]'::jsonb END) WITH ORDINALITY AS x(pet,ordinality);

  v_save := jsonb_set(v_save,'{pets}',v_pets,true);
  UPDATE public.game_saves SET save_data=v_save,updated_at=clock_timestamp()
   WHERE user_id=v_user_id RETURNING save_data,updated_at INTO v_save,v_updated_at;
  RETURN jsonb_build_object('ok',true,'save_data',v_save,'updated_at',v_updated_at);
END;
$function$;

REVOKE ALL ON FUNCTION public.set_owned_pet_locked(text,boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.set_owned_pet_locked(text,boolean) TO authenticated, service_role;
