-- T-0229: use the same guild-before-profile lock order as roll_dice/save-sync.
-- touch_player_presence previously locked player_profiles before the guild progress
-- rows. roll_dice and sync_player_game_save_delta reach guild progress via the
-- game_saves trigger before writing player_profiles, creating a lock-order cycle.
create or replace function public.touch_player_presence()
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_user_id uuid := auth.uid();
  v_now timestamptz := clock_timestamp();
  v_rows integer := 0;
begin
  if v_user_id is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;

  -- Acquire guild/progress locks first, matching the game_saves trigger path.
  perform private.record_guild_presence(v_user_id, v_now);

  -- Update the profile last so concurrent roll/save transactions do not invert
  -- the profile <-> guild lock order.
  update public.player_profiles
     set last_seen = v_now,
         updated_at = v_now
   where user_id = v_user_id;
  get diagnostics v_rows = row_count;

  return jsonb_build_object('updated', v_rows > 0, 'last_seen', v_now);
end;
$function$;
