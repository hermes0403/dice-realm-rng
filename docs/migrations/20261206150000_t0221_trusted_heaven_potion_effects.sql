-- T-0221 / limited T-0009 scope:
-- Store Heaven Potion roll charges outside the client-editable game_saves JSON.
-- Only trusted SECURITY DEFINER roll/use transactions may activate or consume these charges.

create table if not exists private.player_heaven_potion_effects (
  user_id uuid primary key references auth.users(id) on delete cascade,
  potion_id text not null check (potion_id in ('angel1','angel2','angel3')),
  remaining_rolls integer not null check (remaining_rolls between 1 and 10000),
  activated_at timestamptz not null default clock_timestamp(),
  updated_at timestamptz not null default clock_timestamp()
);

alter table private.player_heaven_potion_effects enable row level security;
revoke all on table private.player_heaven_potion_effects from public, anon, authenticated;

-- Called only after a trusted server-side use transaction has verified and
-- deducted one potion from authoritative inventory. No client may supply charges.
create or replace function private.activate_player_heaven_potion_effect(
  p_user_id uuid,
  p_potion_id text,
  p_roll_charges integer
)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
begin
  if p_user_id is null
     or p_potion_id is null
     or p_potion_id not in ('angel1','angel2','angel3')
     or p_roll_charges is null
     or p_roll_charges < 1
     or p_roll_charges > 10000 then
    raise exception 'invalid_heaven_potion_activation' using errcode='22023';
  end if;

  insert into private.player_heaven_potion_effects(
    user_id,potion_id,remaining_rolls,activated_at,updated_at
  ) values (
    p_user_id,p_potion_id,p_roll_charges,clock_timestamp(),clock_timestamp()
  )
  on conflict(user_id) do update
    set potion_id=excluded.potion_id,
        remaining_rolls=excluded.remaining_rolls,
        activated_at=clock_timestamp(),
        updated_at=clock_timestamp();

  return jsonb_build_object(
    'ok',true,'potion_id',p_potion_id,'remaining_rolls',p_roll_charges
  );
end;
$function$;

-- Called exactly once by the trusted roll transaction per committed roll.
-- Row locking makes concurrent rolls consume distinct charges.
create or replace function private.consume_player_heaven_potion_roll(p_user_id uuid)
returns text
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_potion_id text;
  v_remaining integer;
begin
  if p_user_id is null then
    raise exception 'heaven_potion_user_required' using errcode='22023';
  end if;

  select potion_id,remaining_rolls
    into v_potion_id,v_remaining
    from private.player_heaven_potion_effects
   where user_id=p_user_id
   for update;

  if not found then return null; end if;

  if v_remaining <= 1 then
    delete from private.player_heaven_potion_effects where user_id=p_user_id;
  else
    update private.player_heaven_potion_effects
       set remaining_rolls=v_remaining-1,
           updated_at=clock_timestamp()
     where user_id=p_user_id;
  end if;

  return v_potion_id;
end;
$function$;

revoke all on function private.activate_player_heaven_potion_effect(uuid,text,integer) from public,anon,authenticated;
revoke all on function private.consume_player_heaven_potion_roll(uuid) from public,anon,authenticated;
grant usage on schema private to service_role;
grant execute on function private.activate_player_heaven_potion_effect(uuid,text,integer) to service_role;
grant execute on function private.consume_player_heaven_potion_roll(uuid) to service_role;

comment on table private.player_heaven_potion_effects is
  'Trusted Heaven Potion I/II/III remaining roll charges; never read from client-editable game_saves.';
