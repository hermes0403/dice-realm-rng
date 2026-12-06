-- T-0218: authoritative 30-zone pet fusion odds and per-tier seven-pet pools.
-- Zone selection uses the sum of the two dice denominators.
BEGIN;

CREATE TABLE IF NOT EXISTS private.pet_fusion_tier_pet_pool (
  tier integer NOT NULL CHECK (tier BETWEEN 1 AND 30),
  pet_id text NOT NULL REFERENCES private.pet_fusion_pet_catalog(pet_id) ON DELETE CASCADE,
  rarity text NOT NULL CHECK (rarity IN ('common','rare','legendary','mythic','secret','eternal')),
  selection_weight numeric NOT NULL CHECK (selection_weight > 0),
  PRIMARY KEY (tier, pet_id)
);

CREATE INDEX IF NOT EXISTS pet_fusion_tier_pet_pool_lookup_idx
  ON private.pet_fusion_tier_pet_pool (tier, rarity);

REVOKE ALL ON TABLE private.pet_fusion_tier_pet_pool FROM PUBLIC, anon, authenticated;

DELETE FROM private.pet_fusion_tier_pet_pool WHERE tier BETWEEN 1 AND 30;
INSERT INTO private.pet_fusion_tier_pet_pool (tier, pet_id, rarity, selection_weight)
VALUES
  (1, 'c1', 'common', 15),
  (1, 'c2', 'common', 15),
  (1, 'c3', 'common', 15),
  (1, 'r1', 'rare', 15),
  (1, 'r2', 'rare', 15),
  (1, 'l2', 'legendary', 15),
  (1, 'm1', 'mythic', 15),
  (2, 'c4', 'common', 14),
  (2, 'c5', 'common', 12),
  (2, 'c6', 'common', 11),
  (2, 'r3', 'rare', 14),
  (2, 'r5', 'rare', 12),
  (2, 'l3', 'legendary', 14),
  (2, 'm3', 'mythic', 14),
  (3, 'c7', 'common', 9),
  (3, 'c8', 'common', 5),
  (3, 'c1', 'common', 15),
  (3, 'r6', 'rare', 10),
  (3, 'r7', 'rare', 9),
  (3, 'l4', 'legendary', 13),
  (3, 'm4', 'mythic', 13),
  (4, 'r8', 'rare', 7),
  (4, 'r9', 'rare', 5),
  (4, 'l3', 'legendary', 14),
  (4, 'l4', 'legendary', 13),
  (4, 'l5', 'legendary', 12),
  (4, 'm8', 'mythic', 7),
  (4, 'm9', 'mythic', 5),
  (5, 'r1', 'rare', 15),
  (5, 'r2', 'rare', 15),
  (5, 'l6', 'legendary', 10),
  (5, 'l7', 'legendary', 9),
  (5, 'l8', 'legendary', 7),
  (5, 'm1', 'mythic', 15),
  (5, 'm3', 'mythic', 14),
  (6, 'r3', 'rare', 14),
  (6, 'r5', 'rare', 12),
  (6, 'l9', 'legendary', 5),
  (6, 'l2', 'legendary', 15),
  (6, 'l3', 'legendary', 14),
  (6, 'm4', 'mythic', 13),
  (6, 'm5', 'mythic', 12),
  (7, 'l6', 'legendary', 10),
  (7, 'l7', 'legendary', 9),
  (7, 'm4', 'mythic', 13),
  (7, 'm5', 'mythic', 12),
  (7, 'm6', 'mythic', 10),
  (7, 's1', 'secret', 25),
  (7, 's2', 'secret', 22),
  (8, 'l8', 'legendary', 7),
  (8, 'l9', 'legendary', 5),
  (8, 'm7', 'mythic', 9),
  (8, 'm8', 'mythic', 7),
  (8, 'm9', 'mythic', 5),
  (8, 's3', 'secret', 18),
  (8, 's4', 'secret', 15),
  (9, 'l2', 'legendary', 15),
  (9, 'l3', 'legendary', 14),
  (9, 'm1', 'mythic', 15),
  (9, 'm3', 'mythic', 14),
  (9, 'm4', 'mythic', 13),
  (9, 's5', 'secret', 12),
  (9, 's6', 'secret', 8),
  (10, 'r2', 'rare', 15),
  (10, 'l4', 'legendary', 13),
  (10, 'l5', 'legendary', 12),
  (10, 'm3', 'mythic', 14),
  (10, 's1', 'secret', 25),
  (10, 's2', 'secret', 22),
  (10, 'eternal_dawn_guardian', 'eternal', 100),
  (11, 'l6', 'legendary', 10),
  (11, 'l7', 'legendary', 9),
  (11, 'm6', 'mythic', 10),
  (11, 'm7', 'mythic', 9),
  (11, 's3', 'secret', 18),
  (11, 's4', 'secret', 15),
  (11, 'eternal_dawn_guardian', 'eternal', 100),
  (12, 'l8', 'legendary', 7),
  (12, 'l9', 'legendary', 5),
  (12, 'm8', 'mythic', 7),
  (12, 'm9', 'mythic', 5),
  (12, 's5', 'secret', 12),
  (12, 's6', 'secret', 8),
  (12, 'eternal_dawn_guardian', 'eternal', 100),
  (13, 'l2', 'legendary', 15),
  (13, 'l3', 'legendary', 14),
  (13, 'm1', 'mythic', 15),
  (13, 'm3', 'mythic', 14),
  (13, 's1', 'secret', 25),
  (13, 's2', 'secret', 22),
  (13, 'eternal_dawn_guardian', 'eternal', 100),
  (14, 'l4', 'legendary', 13),
  (14, 'l5', 'legendary', 12),
  (14, 'm4', 'mythic', 13),
  (14, 'm5', 'mythic', 12),
  (14, 's3', 'secret', 18),
  (14, 's4', 'secret', 15),
  (14, 'eternal_dawn_guardian', 'eternal', 100),
  (15, 'l6', 'legendary', 10),
  (15, 'l7', 'legendary', 9),
  (15, 'm6', 'mythic', 10),
  (15, 'm7', 'mythic', 9),
  (15, 's5', 'secret', 12),
  (15, 's6', 'secret', 8),
  (15, 'eternal_dawn_guardian', 'eternal', 100),
  (16, 'l8', 'legendary', 7),
  (16, 'l9', 'legendary', 5),
  (16, 'm8', 'mythic', 7),
  (16, 'm9', 'mythic', 5),
  (16, 's1', 'secret', 25),
  (16, 's2', 'secret', 22),
  (16, 'eternal_dawn_guardian', 'eternal', 100),
  (17, 'l2', 'legendary', 15),
  (17, 'l3', 'legendary', 14),
  (17, 'm1', 'mythic', 15),
  (17, 'm3', 'mythic', 14),
  (17, 's3', 'secret', 18),
  (17, 's4', 'secret', 15),
  (17, 'eternal_dawn_guardian', 'eternal', 100),
  (18, 'l4', 'legendary', 13),
  (18, 'l5', 'legendary', 12),
  (18, 'm4', 'mythic', 13),
  (18, 'm5', 'mythic', 12),
  (18, 's5', 'secret', 12),
  (18, 's6', 'secret', 8),
  (18, 'eternal_dawn_guardian', 'eternal', 100),
  (19, 'l6', 'legendary', 10),
  (19, 'l7', 'legendary', 9),
  (19, 'm6', 'mythic', 10),
  (19, 'm7', 'mythic', 9),
  (19, 's1', 'secret', 25),
  (19, 's2', 'secret', 22),
  (19, 'eternal_dawn_guardian', 'eternal', 100),
  (20, 'l5', 'legendary', 12),
  (20, 'm5', 'mythic', 12),
  (20, 's5', 'secret', 12),
  (20, 's6', 'secret', 8),
  (20, 's1', 'secret', 25),
  (20, 's2', 'secret', 22),
  (20, 'eternal_dawn_guardian', 'eternal', 100),
  (21, 'l6', 'legendary', 10),
  (21, 'm6', 'mythic', 10),
  (21, 's3', 'secret', 18),
  (21, 's4', 'secret', 15),
  (21, 's5', 'secret', 12),
  (21, 's6', 'secret', 8),
  (21, 'eternal_dawn_guardian', 'eternal', 100),
  (22, 'l7', 'legendary', 9),
  (22, 'm7', 'mythic', 9),
  (22, 's1', 'secret', 25),
  (22, 's2', 'secret', 22),
  (22, 's3', 'secret', 18),
  (22, 's4', 'secret', 15),
  (22, 'eternal_dawn_guardian', 'eternal', 100),
  (23, 'l8', 'legendary', 7),
  (23, 'm8', 'mythic', 7),
  (23, 's5', 'secret', 12),
  (23, 's6', 'secret', 8),
  (23, 's1', 'secret', 25),
  (23, 's2', 'secret', 22),
  (23, 'eternal_dawn_guardian', 'eternal', 100),
  (24, 'l9', 'legendary', 5),
  (24, 'm9', 'mythic', 5),
  (24, 's3', 'secret', 18),
  (24, 's4', 'secret', 15),
  (24, 's5', 'secret', 12),
  (24, 's6', 'secret', 8),
  (24, 'eternal_dawn_guardian', 'eternal', 100),
  (25, 'l2', 'legendary', 15),
  (25, 'm1', 'mythic', 15),
  (25, 's1', 'secret', 25),
  (25, 's2', 'secret', 22),
  (25, 's3', 'secret', 18),
  (25, 's4', 'secret', 15),
  (25, 'eternal_dawn_guardian', 'eternal', 100),
  (26, 'l3', 'legendary', 14),
  (26, 'm3', 'mythic', 14),
  (26, 's4', 'secret', 15),
  (26, 's5', 'secret', 12),
  (26, 's6', 'secret', 8),
  (26, 'eternal_dawn_guardian', 'eternal', 60),
  (26, 'eternal_starwish_deer', 'eternal', 40),
  (27, 'l4', 'legendary', 13),
  (27, 'm4', 'mythic', 13),
  (27, 's1', 'secret', 25),
  (27, 's2', 'secret', 22),
  (27, 's3', 'secret', 18),
  (27, 'eternal_dawn_guardian', 'eternal', 60),
  (27, 'eternal_starwish_deer', 'eternal', 40),
  (28, 'l5', 'legendary', 12),
  (28, 'm5', 'mythic', 12),
  (28, 's4', 'secret', 15),
  (28, 's5', 'secret', 12),
  (28, 's6', 'secret', 8),
  (28, 'eternal_dawn_guardian', 'eternal', 60),
  (28, 'eternal_starwish_deer', 'eternal', 40),
  (29, 'l6', 'legendary', 10),
  (29, 'm6', 'mythic', 10),
  (29, 's1', 'secret', 25),
  (29, 's2', 'secret', 22),
  (29, 's3', 'secret', 18),
  (29, 'eternal_dawn_guardian', 'eternal', 60),
  (29, 'eternal_starwish_deer', 'eternal', 40),
  (30, 'l7', 'legendary', 9),
  (30, 'm7', 'mythic', 9),
  (30, 's4', 'secret', 15),
  (30, 's5', 'secret', 12),
  (30, 's6', 'secret', 8),
  (30, 'eternal_dawn_guardian', 'eternal', 60),
  (30, 'eternal_starwish_deer', 'eternal', 40);

INSERT INTO public.pet_fusion_odds (tier, min_den, max_den, rates)
VALUES
  (1, 2, 1000, '{"common":77,"rare":20,"legendary":2.99,"mythic":0.01,"secret":0,"eternal":0}'::jsonb),
  (2, 1001, 3000, '{"common":65,"rare":25,"legendary":9.8,"mythic":0.2,"secret":0,"eternal":0}'::jsonb),
  (3, 3001, 5000, '{"common":55,"rare":28,"legendary":16,"mythic":1,"secret":0,"eternal":0}'::jsonb),
  (4, 5001, 10000, '{"common":40,"rare":35,"legendary":23,"mythic":2,"secret":0,"eternal":0}'::jsonb),
  (5, 10001, 20000, '{"common":25,"rare":35,"legendary":35,"mythic":5,"secret":0,"eternal":0}'::jsonb),
  (6, 20001, 40000, '{"common":15,"rare":25,"legendary":50,"mythic":10,"secret":0,"eternal":0}'::jsonb),
  (7, 40001, 60000, '{"common":5,"rare":20,"legendary":55,"mythic":19,"secret":1,"eternal":0}'::jsonb),
  (8, 60001, 100000, '{"common":0,"rare":15,"legendary":55,"mythic":27,"secret":3,"eternal":0}'::jsonb),
  (9, 100001, 150000, '{"common":0,"rare":10,"legendary":50,"mythic":35,"secret":5,"eternal":0}'::jsonb),
  (10, 150001, 200000, '{"common":0,"rare":5,"legendary":45,"mythic":42,"secret":7.9,"eternal":0.1}'::jsonb),
  (11, 200001, 350000, '{"common":0,"rare":0,"legendary":40,"mythic":48,"secret":11.8,"eternal":0.2}'::jsonb),
  (12, 350001, 550000, '{"common":0,"rare":0,"legendary":35,"mythic":50,"secret":14.7,"eternal":0.3}'::jsonb),
  (13, 550001, 800000, '{"common":0,"rare":0,"legendary":30,"mythic":52,"secret":17.5,"eternal":0.5}'::jsonb),
  (14, 800001, 1100000, '{"common":0,"rare":0,"legendary":25,"mythic":53,"secret":21,"eternal":1}'::jsonb),
  (15, 1100001, 2000000, '{"common":0,"rare":0,"legendary":20,"mythic":55,"secret":23.5,"eternal":1.5}'::jsonb),
  (16, 2000001, 5000000, '{"common":0,"rare":0,"legendary":18,"mythic":54,"secret":26,"eternal":2}'::jsonb),
  (17, 5000001, 10000000, '{"common":0,"rare":0,"legendary":15,"mythic":53,"secret":29,"eternal":3}'::jsonb),
  (18, 10000001, 15000000, '{"common":0,"rare":0,"legendary":13,"mythic":52,"secret":31,"eternal":4}'::jsonb),
  (19, 15000001, 25000000, '{"common":0,"rare":0,"legendary":12,"mythic":50,"secret":33,"eternal":5}'::jsonb),
  (20, 25000001, 40000000, '{"common":0,"rare":0,"legendary":4,"mythic":5,"secret":85,"eternal":6}'::jsonb),
  (21, 40000001, 60000000, '{"common":0,"rare":0,"legendary":3,"mythic":5,"secret":84,"eternal":8}'::jsonb),
  (22, 60000001, 80000000, '{"common":0,"rare":0,"legendary":2,"mythic":5,"secret":83,"eternal":10}'::jsonb),
  (23, 80000001, 100000000, '{"common":0,"rare":0,"legendary":2,"mythic":4,"secret":82,"eternal":12}'::jsonb),
  (24, 100000001, 120000000, '{"common":0,"rare":0,"legendary":1.5,"mythic":3.5,"secret":81,"eternal":14}'::jsonb),
  (25, 120000001, 150000000, '{"common":0,"rare":0,"legendary":1,"mythic":3,"secret":80,"eternal":16}'::jsonb),
  (26, 150000001, 200000000, '{"common":0,"rare":0,"legendary":0.8,"mythic":2.2,"secret":78,"eternal":19}'::jsonb),
  (27, 200000001, 300000000, '{"common":0,"rare":0,"legendary":0.5,"mythic":2,"secret":76.5,"eternal":21}'::jsonb),
  (28, 300000001, 500000000, '{"common":0,"rare":0,"legendary":0.5,"mythic":1.5,"secret":74,"eternal":24}'::jsonb),
  (29, 500000001, 750000000, '{"common":0,"rare":0,"legendary":0.3,"mythic":1.2,"secret":72.5,"eternal":26}'::jsonb),
  (30, 750000001, NULL, '{"common":0,"rare":0,"legendary":0.2,"mythic":1.8,"secret":68,"eternal":30}'::jsonb)
ON CONFLICT (tier) DO UPDATE
SET min_den = EXCLUDED.min_den,
    max_den = EXCLUDED.max_den,
    rates = EXCLUDED.rates,
    updated_at = now(),
    updated_by = 'system:T-0218';

DO $migration$
DECLARE
  v_definition text;
  v_start integer;
  v_end integer;
BEGIN
  SELECT pg_get_functiondef('private.perform_pet_fusion(text,text,uuid)'::regprocedure)
    INTO v_definition;

  v_start := position('  select q.tier into v_tier' IN v_definition);
  v_end := position('  if v_tier is null then' IN v_definition);
  IF v_start = 0 OR v_end <= v_start THEN
    RAISE EXCEPTION 'T-0218 could not locate fusion tier selection block';
  END IF;
  v_definition := substr(v_definition, 1, v_start - 1)
    || $tier_block$  select tier into v_tier
    from public.pet_fusion_odds
   where v_den_sum >= min_den
     and (max_den is null or v_den_sum <= max_den)
   order by tier
   limit 1;
$tier_block$
    || substr(v_definition, v_end);

  v_start := position('  if v_tier<=9 then' IN v_definition);
  v_end := position('  if v_rates is null' IN v_definition);
  IF v_start = 0 OR v_end <= v_start THEN
    RAISE EXCEPTION 'T-0218 could not locate fusion rarity-rate block';
  END IF;
  v_definition := substr(v_definition, 1, v_start - 1)
    || $rates_block$  select rates into v_rates
    from public.pet_fusion_odds
   where tier = v_tier;
$rates_block$
    || substr(v_definition, v_end);

  v_start := position('  select sum(selection_weight) into v_total_weight' IN v_definition);
  v_end := position('  if coalesce(v_total_weight,0)<=0 then' IN v_definition);
  IF v_start = 0 OR v_end <= v_start THEN
    RAISE EXCEPTION 'T-0218 could not locate fusion pool weight block';
  END IF;
  v_definition := substr(v_definition, 1, v_start - 1)
    || $pool_weight_block$  select sum(selection_weight) into v_total_weight
    from private.pet_fusion_tier_pet_pool
   where tier = v_tier
     and rarity = v_rarity;
$pool_weight_block$
    || substr(v_definition, v_end);

  v_start := position('  select pet_id,pet_name into v_pet_id,v_pet_name' IN v_definition);
  v_end := position('  if v_pet_id is null then' IN v_definition);
  IF v_start = 0 OR v_end <= v_start THEN
    RAISE EXCEPTION 'T-0218 could not locate fusion pet selection block';
  END IF;
  v_definition := substr(v_definition, 1, v_start - 1)
    || $pet_selection_block$  select pool.pet_id, catalog.pet_name
    into v_pet_id, v_pet_name
    from (
      select tier_pool.pet_id,
             sum(tier_pool.selection_weight) over (order by tier_pool.pet_id) as cumulative_weight
        from private.pet_fusion_tier_pet_pool tier_pool
       where tier_pool.tier = v_tier
         and tier_pool.rarity = v_rarity
    ) pool
    join private.pet_fusion_pet_catalog catalog on catalog.pet_id = pool.pet_id
   where pool.cumulative_weight > v_roll
   order by pool.cumulative_weight
   limit 1;
$pet_selection_block$
    || substr(v_definition, v_end);

  IF position('private.pet_fusion_tier_pet_pool' IN v_definition) = 0
     OR position('union all values' IN v_definition) > 0
     OR position('if v_tier<=9 then' IN v_definition) > 0 THEN
    RAISE EXCEPTION 'T-0218 fusion function rewrite verification failed';
  END IF;
  EXECUTE v_definition;

  SELECT pg_get_functiondef('public.admin_save_pet_fusion_tier(integer,bigint,bigint,jsonb)'::regprocedure)
    INTO v_definition;
  v_definition := replace(
    v_definition,
    'v_allowed text[]:=array[''common'',''rare'',''legendary'',''mythic'',''secret'']',
    'v_allowed text[]:=array[''common'',''rare'',''legendary'',''mythic'',''secret'',''eternal'']'
  );
  v_definition := replace(
    v_definition,
    'if p_tier is null or p_tier<1 or p_tier>100 or p_min_den is null or p_min_den<2 or (p_max_den is not null and p_max_den<p_min_den) or jsonb_typeof(p_rates)<>''object'' then raise exception ''區間設定格式錯誤''; end if;',
    'if p_tier is null or p_tier<1 or p_tier>100 or p_min_den is null or p_min_den<2 or (p_max_den is not null and p_max_den<p_min_den) or jsonb_typeof(p_rates)<>''object'' then raise exception ''區間設定格式錯誤''; end if; if not (p_rates ? ''eternal'') then p_rates:=p_rates||''{"eternal":0}''::jsonb; end if;'
  );
  v_definition := replace(v_definition, '五項機率總和', '六項機率總和');
  IF position('eternal' IN v_definition) = 0
     OR position('六項機率總和' IN v_definition) = 0 THEN
    RAISE EXCEPTION 'T-0218 admin odds RPC rewrite verification failed';
  END IF;
  EXECUTE v_definition;
END
$migration$;

COMMIT;
