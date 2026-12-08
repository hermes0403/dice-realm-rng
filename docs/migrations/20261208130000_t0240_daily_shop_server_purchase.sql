-- T-0240: make daily shop stock and purchases server-authoritative.
CREATE TABLE IF NOT EXISTS private.player_daily_shop_state (
  user_id uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  shop_date date NOT NULL,
  items jsonb NOT NULL,
  stock jsonb NOT NULL,
  purchased jsonb NOT NULL DEFAULT '{}'::jsonb,
  updated_at timestamptz NOT NULL DEFAULT clock_timestamp()
);

ALTER TABLE private.player_daily_shop_state ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE private.player_daily_shop_state FROM PUBLIC, anon, authenticated;

-- Preserve each player's current Taipei-day shop stock and purchases during rollout.
INSERT INTO private.player_daily_shop_state(user_id, shop_date, items, stock, purchased, updated_at)
SELECT
  gs.user_id,
  (gs.save_data->'dailyShop'->>'date')::date,
  gs.save_data->'dailyShop'->'items',
  gs.save_data->'dailyShop'->'stock',
  CASE
    WHEN jsonb_typeof(gs.save_data->'dailyShop'->'purchased') = 'object'
      THEN gs.save_data->'dailyShop'->'purchased'
    WHEN jsonb_typeof(gs.save_data->'dailyShop'->'purchased') = 'array'
      THEN (
        SELECT coalesce(jsonb_object_agg(p.item_id, 1), '{}'::jsonb)
          FROM jsonb_array_elements_text(gs.save_data->'dailyShop'->'purchased') AS p(item_id)
      )
    ELSE '{}'::jsonb
  END,
  coalesce(gs.updated_at, clock_timestamp())
FROM public.game_saves gs
WHERE gs.save_data->'dailyShop'->>'date' =
        to_char((clock_timestamp() AT TIME ZONE 'Asia/Taipei')::date, 'YYYY-MM-DD')
  AND jsonb_typeof(gs.save_data->'dailyShop'->'items') = 'array'
  AND jsonb_typeof(gs.save_data->'dailyShop'->'stock') = 'object'
ON CONFLICT (user_id) DO NOTHING;

CREATE OR REPLACE FUNCTION public.get_player_daily_shop()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_user_id uuid := auth.uid();
  v_today date := (clock_timestamp() AT TIME ZONE 'Asia/Taipei')::date;
  v_items jsonb;
  v_stock jsonb;
  v_purchased jsonb;
  v_shop_date date;
  v_updated_at timestamptz;
  v_product record;
  v_count integer;
  v_item_id text;
BEGIN
  IF v_user_id IS NULL THEN RAISE EXCEPTION '請先登入'; END IF;

  SELECT shop_date, items, stock, purchased, updated_at
    INTO v_shop_date, v_items, v_stock, v_purchased, v_updated_at
    FROM private.player_daily_shop_state
   WHERE user_id = v_user_id
   FOR UPDATE;

  IF NOT FOUND OR v_shop_date <> v_today THEN
    v_items := '[]'::jsonb;
    v_stock := '{}'::jsonb;

    FOR v_product IN
      SELECT * FROM (VALUES
        ('luck1',40,1,3,1),('speed1',30,1,3,2),('money1',25,1,2,3),
        ('luck2',20,1,3,4),('speed2',20,1,2,5),('money2',15,1,1,6),
        ('luck3',15,1,1,7),('d10',15,1,2,8),('d12',15,1,2,9),
        ('d13',10,1,2,10),('angel1',1,1,1,11),('d14',5,1,1,12)
      ) AS products(id, chance, min_stock, max_stock, sort_order)
      ORDER BY sort_order
    LOOP
      IF random() * 100 < v_product.chance THEN
        v_items := v_items || jsonb_build_array(v_product.id);
        v_stock := jsonb_set(v_stock, ARRAY[v_product.id],
          to_jsonb(v_product.min_stock + floor(random() * (v_product.max_stock - v_product.min_stock + 1))::integer), true);
      END IF;
      EXIT WHEN jsonb_array_length(v_items) >= 6;
    END LOOP;

    IF jsonb_array_length(v_items) < 2 THEN
      FOR v_product IN
        SELECT * FROM (VALUES
          ('luck1',1,3,1),('speed1',1,3,2),('money1',1,2,3),
          ('luck2',1,3,4),('speed2',1,2,5),('money2',1,1,6),
          ('luck3',1,1,7),('d10',1,2,8),('d12',1,2,9),
          ('d13',1,2,10),('angel1',1,1,11),('d14',1,1,12)
        ) AS products(id, min_stock, max_stock, sort_order)
        ORDER BY sort_order
      LOOP
        IF NOT (v_items @> jsonb_build_array(v_product.id)) THEN
          v_items := v_items || jsonb_build_array(v_product.id);
          v_stock := jsonb_set(v_stock, ARRAY[v_product.id],
            to_jsonb(v_product.min_stock + floor(random() * (v_product.max_stock - v_product.min_stock + 1))::integer), true);
        END IF;
        EXIT WHEN jsonb_array_length(v_items) >= 2;
      END LOOP;
    END IF;

    v_purchased := '{}'::jsonb;
    v_updated_at := clock_timestamp();
    INSERT INTO private.player_daily_shop_state(user_id, shop_date, items, stock, purchased, updated_at)
    VALUES (v_user_id, v_today, v_items, v_stock, v_purchased, v_updated_at)
    ON CONFLICT (user_id) DO UPDATE
      SET shop_date = EXCLUDED.shop_date,
          items = EXCLUDED.items,
          stock = EXCLUDED.stock,
          purchased = EXCLUDED.purchased,
          updated_at = EXCLUDED.updated_at
      WHERE private.player_daily_shop_state.shop_date <> EXCLUDED.shop_date;

    SELECT shop_date, items, stock, purchased, updated_at
      INTO v_shop_date, v_items, v_stock, v_purchased, v_updated_at
      FROM private.player_daily_shop_state
     WHERE user_id = v_user_id;

  END IF;

  RETURN jsonb_build_object(
    'ok', true,
    'shop', jsonb_build_object(
      'date', to_char(v_shop_date, 'YYYY-MM-DD'),
      'items', v_items,
      'stock', v_stock,
      'purchased', coalesce(v_purchased, '{}'::jsonb),
      'updated_at', v_updated_at
    )
  );
END;
$function$;

REVOKE ALL ON FUNCTION public.get_player_daily_shop() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_player_daily_shop() TO authenticated, service_role;


CREATE OR REPLACE FUNCTION public.purchase_daily_shop_item(p_product_id text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_user_id uuid := auth.uid();
  v_today date := (clock_timestamp() AT TIME ZONE 'Asia/Taipei')::date;
  v_now timestamptz;
  v_save jsonb;
  v_shop_date date;
  v_items jsonb;
  v_stock jsonb;
  v_purchased jsonb;
  v_shop_updated_at timestamptz;
  v_price bigint;
  v_type text;
  v_item_id text;
  v_max_stock integer;
  v_total_stock integer;
  v_bought integer;
  v_coins bigint;
  v_bag jsonb;
  v_potions jsonb;
  v_inventory jsonb;
  v_first jsonb;
  v_used numeric;
  v_capacity integer;
  v_updated_at timestamptz;
BEGIN
  IF v_user_id IS NULL THEN RAISE EXCEPTION '請先登入'; END IF;

  SELECT save_data INTO v_save
    FROM public.game_saves WHERE user_id = v_user_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION '找不到雲端存檔，請重新登入'; END IF;

  PERFORM public.get_player_daily_shop();
  SELECT shop_date, items, stock, purchased, updated_at
    INTO v_shop_date, v_items, v_stock, v_purchased, v_shop_updated_at
    FROM private.player_daily_shop_state
   WHERE user_id = v_user_id
   FOR UPDATE;
  IF NOT FOUND OR v_shop_date <> v_today THEN RAISE EXCEPTION '今日商店尚未準備完成，請重新整理'; END IF;
  -- Take the timestamp only after both authoritative rows are locked.
  v_now := clock_timestamp();

  v_price := CASE p_product_id
    WHEN 'luck1' THEN 100000
    WHEN 'speed1' THEN 100000
    WHEN 'money1' THEN 500000
    WHEN 'luck2' THEN 1000000
    WHEN 'speed2' THEN 2000000
    WHEN 'money2' THEN 2500000
    WHEN 'luck3' THEN 6000000
    WHEN 'd10' THEN 5000000
    WHEN 'd12' THEN 18000000
    WHEN 'd13' THEN 35000000
    WHEN 'angel1' THEN 50000000
    WHEN 'd14' THEN 50000000
    ELSE NULL
  END;
  IF v_price IS NULL THEN RAISE EXCEPTION '無效的每日商店商品'; END IF;

  v_type := CASE WHEN p_product_id IN ('d10','d12','d13','d14') THEN 'dice' ELSE 'potion' END;
  v_item_id := p_product_id;
  v_max_stock := CASE p_product_id
    WHEN 'luck1' THEN 3 WHEN 'speed1' THEN 3 WHEN 'money1' THEN 2
    WHEN 'luck2' THEN 3 WHEN 'speed2' THEN 2 WHEN 'money2' THEN 1
    WHEN 'luck3' THEN 1 WHEN 'd10' THEN 2 WHEN 'd12' THEN 2
    WHEN 'd13' THEN 2 WHEN 'angel1' THEN 1 WHEN 'd14' THEN 1
    ELSE 0
  END;

  IF NOT (v_items @> jsonb_build_array(p_product_id)) THEN
    RAISE EXCEPTION '這項商品不在今日商店中';
  END IF;
  v_total_stock := coalesce(nullif(v_stock->>p_product_id, '')::integer, 0);
  IF v_total_stock < 1 OR v_total_stock > v_max_stock THEN
    RAISE EXCEPTION '今日商品庫存資料無效，請重新整理';
  END IF;
  v_bought := coalesce(nullif(v_purchased->>p_product_id, '')::integer, 0);
  IF v_bought >= v_total_stock THEN RAISE EXCEPTION '這項商品今日庫存已售完'; END IF;

  v_coins := coalesce(nullif(v_save->>'coins', '')::bigint, 0);
  IF v_coins < v_price THEN RAISE EXCEPTION '金錢不足，無法購買'; END IF;

  IF v_type = 'dice' THEN
    v_capacity := greatest(1, coalesce(nullif(v_save->>'bagCapacity', '')::integer, 35));
    SELECT coalesce(sum(greatest(0, value::numeric)), 0) INTO v_used
      FROM jsonb_each_text(CASE WHEN jsonb_typeof(v_save->'bag') = 'object'
        THEN v_save->'bag' ELSE '{}'::jsonb END);
    IF v_used >= v_capacity THEN RAISE EXCEPTION '背包已滿，請先擴充容量或整理骰子'; END IF;
    v_bag := CASE WHEN jsonb_typeof(v_save->'bag') = 'object' THEN v_save->'bag' ELSE '{}'::jsonb END;
    v_bag := jsonb_set(v_bag, ARRAY[v_item_id],
      to_jsonb(coalesce(nullif(v_bag->>v_item_id, '')::integer, 0) + 1), true);
    v_first := CASE WHEN jsonb_typeof(v_save->'first') = 'object' THEN v_save->'first' ELSE '{}'::jsonb END;
    IF NOT (v_first ? v_item_id) THEN
      v_first := jsonb_set(v_first, ARRAY[v_item_id], to_jsonb(v_now), true);
    END IF;
    v_save := jsonb_set(v_save, '{bag}', v_bag, true);
    v_save := jsonb_set(v_save, '{first}', v_first, true);
  ELSE
    v_potions := CASE WHEN jsonb_typeof(v_save->'potions') = 'object' THEN v_save->'potions' ELSE '{}'::jsonb END;
    v_inventory := CASE WHEN jsonb_typeof(v_potions->'inventory') = 'object' THEN v_potions->'inventory' ELSE '{}'::jsonb END;
    v_inventory := jsonb_set(v_inventory, ARRAY[v_item_id],
      to_jsonb(coalesce(nullif(v_inventory->>v_item_id, '')::integer, 0) + 1), true);
    v_potions := jsonb_set(v_potions, '{inventory}', v_inventory, true);
    v_save := jsonb_set(v_save, '{potions}', v_potions, true);
  END IF;

  v_coins := v_coins - v_price;
  v_save := jsonb_set(v_save, '{coins}', to_jsonb(v_coins), true);
  v_purchased := jsonb_set(coalesce(v_purchased, '{}'::jsonb), ARRAY[p_product_id], to_jsonb(v_bought + 1), true);

  UPDATE private.player_daily_shop_state
     SET purchased = v_purchased, updated_at = v_now
   WHERE user_id = v_user_id;

  UPDATE public.game_saves
     SET save_data = v_save, updated_at = v_now
   WHERE user_id = v_user_id
   RETURNING save_data, updated_at INTO v_save, v_updated_at;

  UPDATE public.player_profiles
     SET coins = v_coins, updated_at = v_updated_at
   WHERE user_id = v_user_id;

  RETURN jsonb_build_object(
    'ok', true,
    'product_id', p_product_id,
    'save_data', v_save,
    'updated_at', v_updated_at,
    'shop', jsonb_build_object(
      'date', to_char(v_shop_date, 'YYYY-MM-DD'),
      'items', v_items,
      'stock', v_stock,
      'purchased', v_purchased,
      'updated_at', v_now
    )
  );
END;
$function$;

REVOKE ALL ON FUNCTION public.purchase_daily_shop_item(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.purchase_daily_shop_item(text) TO authenticated, service_role;


-- Keep action versions monotonic under concurrent same-player transactions.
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
  v_now timestamptz;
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
  v_now := clock_timestamp();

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
  v_now timestamptz;
  v_die_id text;
BEGIN
  IF v_user_id IS NULL THEN RAISE EXCEPTION '請先登入雲端帳號'; END IF;
  SELECT save_data INTO v_save FROM public.game_saves WHERE user_id=v_user_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION '找不到雲端存檔'; END IF;
  v_now := clock_timestamp();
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
