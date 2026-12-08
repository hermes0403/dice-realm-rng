-- T-0231: fusion idempotent retries must return the latest locked save snapshot.
-- This changes only the duplicate-request response; it never reruns or re-awards fusion.
do $migration$
declare
  v_definition text;
  v_old_select text := $old$  select save_data into v_save
    from public.game_saves
   where user_id=v_uid
   for update;$old$;
  v_new_select text := $new$  select save_data, updated_at into v_save, v_updated_at
    from public.game_saves
   where user_id=v_uid
   for update;$new$;
  v_old_retry text := $old$    return v_existing_result || jsonb_build_object('already_processed',true);$old$;
  v_new_retry text := $new$    return v_existing_result || jsonb_build_object('already_processed',true,'save_data',v_save,'updated_at',v_updated_at);$new$;
begin
  v_definition := pg_get_functiondef('private.perform_pet_fusion(text,text,uuid)'::regprocedure);
  if position(v_old_select in v_definition) = 0 then
    raise exception 'T-0231 expected game_saves select block was not found';
  end if;
  if position(v_old_retry in v_definition) = 0 then
    raise exception 'T-0231 expected idempotent retry return was not found';
  end if;
  v_definition := replace(v_definition, v_old_select, v_new_select);
  v_definition := replace(v_definition, v_old_retry, v_new_retry);
  execute v_definition;
end;
$migration$;
