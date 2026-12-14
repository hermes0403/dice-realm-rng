-- T-0248: keep cloud-save deltas flowing while a pet trade protects pet equipment.
-- The trade trigger remains enabled. During an active trade, retain the server's
-- equippedPetUids and apply all other safe save fields without triggering a 55P03.
-- This is an additive replacement of one exact block in the existing RPC; auth,
-- grants, SECURITY DEFINER, search_path, optimistic concurrency and profile writes
-- remain unchanged.

DO $migration$
DECLARE
  v_definition text;
  v_decl_old text := $decl_old$
  v_safe_patch jsonb;
$decl_old$;
  v_decl_new text := $decl_new$
  v_safe_patch jsonb;
  v_trade_active boolean := false;
$decl_new$;
  v_old_block text := $old$
  select save_data,updated_at into v_current_save,v_current_updated_at
    from public.game_saves where user_id=v_user_id for update;
$old$;
  v_new_block text := $new$
  select save_data,updated_at into v_current_save,v_current_updated_at
    from public.game_saves where user_id=v_user_id for update;

  -- Report deferred equipment explicitly so the client can restore the
  -- authoritative value instead of marking a rejected local change as synced.
  if exists (
    select 1
      from public.pet_trade_sessions s
     where s.status='active'
       and s.expires_at > clock_timestamp()
       and (s.participant_a=v_user_id or s.participant_b=v_user_id)
  ) then
    v_trade_active := true;
    v_safe_patch := v_safe_patch - 'equippedPetUids';
  end if;
$new$;
BEGIN
  v_definition := pg_get_functiondef(
    'public.sync_player_game_save_delta(timestamptz,jsonb,jsonb)'::regprocedure
  );

  -- Safe to re-run if this exact guard is already installed.
  IF position('v_safe_patch := v_safe_patch - ''equippedPetUids''' in v_definition) > 0 THEN
    RETURN;
  END IF;

  IF position(v_decl_old in v_definition) = 0
     OR position(v_old_block in v_definition) = 0
     OR position('return jsonb_build_object(''ok'',true,''conflict'',false,''updated_at'',v_current_updated_at,''total_rolls'',v_effective_rolls);' in v_definition) = 0 THEN
    RAISE EXCEPTION 'T-0248 expected sync_player_game_save_delta blocks were not found; no changes applied';
  END IF;

  v_definition := replace(v_definition, v_decl_old, v_decl_new);
  v_definition := replace(v_definition, v_old_block, v_new_block);
  v_definition := replace(v_definition,
    'return jsonb_build_object(''ok'',true,''conflict'',false,''updated_at'',v_current_updated_at,''total_rolls'',v_effective_rolls);',
    'return jsonb_build_object(''ok'',true,''conflict'',false,''updated_at'',v_current_updated_at,''total_rolls'',v_effective_rolls,''pet_equipment_deferred'',v_trade_active,''equipped_pet_uids'',coalesce(v_saved_data->''equippedPetUids'',''[]''::jsonb));');
  EXECUTE v_definition;
END;
$migration$;
