-- T-0197: Keep server-authoritative pet fusion tiers aligned with the Eternal client catalog.
-- Only the hard-coded Eternal tier ranges and rarity rates are changed.

do $migration$
declare
  v_definition text;
  v_old_ranges text := $old$
        (17,100000001::bigint,119999999::bigint),
        (18,120000000::bigint,null::bigint)
$old$;
  v_new_ranges text := $new$
        (17,100000001::bigint,119999999::bigint),
        (18,120000000::bigint,140000000::bigint),
        (19,140000001::bigint,159999999::bigint),
        (20,160000000::bigint,179999999::bigint),
        (21,180000000::bigint,199999999::bigint),
        (22,200000000::bigint,null::bigint)
$new$;
  v_old_rates text := $old$
      when 17 then '{"common":0,"rare":0,"legendary":0,"mythic":0,"secret":5,"eternal":95}'::jsonb
      else '{"common":0,"rare":0,"legendary":0,"mythic":0,"secret":0,"eternal":100}'::jsonb
$old$;
  v_new_rates text := $new$
      when 17 then '{"common":0,"rare":0,"legendary":0,"mythic":0,"secret":35,"eternal":65}'::jsonb
      when 18 then '{"common":0,"rare":0,"legendary":0,"mythic":0,"secret":20,"eternal":80}'::jsonb
      when 19 then '{"common":0,"rare":0,"legendary":0,"mythic":0,"secret":10,"eternal":90}'::jsonb
      when 20 then '{"common":0,"rare":0,"legendary":0,"mythic":0,"secret":3,"eternal":97}'::jsonb
      when 21 then '{"common":0,"rare":0,"legendary":0,"mythic":0,"secret":0.5,"eternal":99.5}'::jsonb
      else '{"common":0,"rare":0,"legendary":0,"mythic":0,"secret":0,"eternal":100}'::jsonb
$new$;
begin
  select pg_get_functiondef('private.perform_pet_fusion(text,text,uuid)'::regprocedure)
    into v_definition;

  if position(v_new_ranges in v_definition) > 0
     and position(v_new_rates in v_definition) > 0 then
    raise notice 'T-0197 Eternal fusion tiers are already applied.';
    return;
  end if;

  if position(v_old_ranges in v_definition) = 0 then
    raise exception 'T-0197 expected old Eternal tier ranges were not found; function was not changed.';
  end if;
  if position(v_old_rates in v_definition) = 0 then
    raise exception 'T-0197 expected old Eternal rarity rates were not found; function was not changed.';
  end if;

  v_definition := replace(v_definition, v_old_ranges, v_new_ranges);
  v_definition := replace(v_definition, v_old_rates, v_new_rates);

  if position(v_new_ranges in v_definition) = 0
     or position(v_new_rates in v_definition) = 0 then
    raise exception 'T-0197 replacement verification failed; function was not changed.';
  end if;

  execute v_definition;
end;
$migration$;
