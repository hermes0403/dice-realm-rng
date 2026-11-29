-- T-0170: broadcast a minimal invalidation signal when competition scores change.
-- The payload intentionally contains only the event id; clients re-fetch their own
-- authorized overview through guild_competition_get_overview().
create or replace function private.guild_competition_broadcast_score_change()
returns trigger
language plpgsql
security definer
set search_path to ''
as $function$
begin
  if tg_op = 'DELETE' then
    perform realtime.send(
      jsonb_build_object('event_id', old.event_id),
      'guild_score_changed',
      'guild-competition-scores',
      false
    );
    return old;
  end if;

  perform realtime.send(
    jsonb_build_object('event_id', new.event_id),
    'guild_score_changed',
    'guild-competition-scores',
    false
  );
  return new;
end;
$function$;

revoke all on function private.guild_competition_broadcast_score_change() from public, anon, authenticated;

drop trigger if exists guild_competition_score_realtime on public.guild_competition_scores;
create trigger guild_competition_score_realtime
after insert or update or delete on public.guild_competition_scores
for each row execute function private.guild_competition_broadcast_score_change();
