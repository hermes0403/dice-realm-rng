-- Keep the database save-patch allowlist aligned with services/cloud-save.js savePayload().
-- Event-egg currency fields were added client-side but omitted from the server allowlist,
-- causing every cloud-save flush to fail and the fusion preflight to abort before RPC.
do $migration$
declare
  v_definition text;
  v_old text := '''halloweenUnlocked'', ''dailyShop''';
  v_new text := '''halloweenUnlocked'', ''dailyShop'', ''giftCoins'', ''purchasedEventEggs''';
begin
  v_definition := pg_get_functiondef(
    'public.sync_player_game_save_delta(timestamptz,jsonb,jsonb)'::regprocedure
  );
  if position('''giftCoins''' in v_definition) > 0
     and position('''purchasedEventEggs''' in v_definition) > 0 then
    return;
  end if;
  if position(v_old in v_definition) = 0 then
    raise exception 'Could not locate expected save-patch allowlist; aborting without changing the function';
  end if;
  v_definition := replace(v_definition, v_old, v_new);
  execute v_definition;
end;
$migration$;
