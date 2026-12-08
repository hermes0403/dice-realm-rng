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
          updated_at = EXCLUDED.updated_at;
    v_shop_date := v_today;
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
  v_now timestamptz := clock_timestamp();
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
