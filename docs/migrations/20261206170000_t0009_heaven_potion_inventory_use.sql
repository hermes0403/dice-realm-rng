-- T-0009 limited owner-authorized scope for T-0221:
-- server-authoritative Heaven Potion I/II/III inventory and activation.
-- General potion recipes and other potion families remain outside this migration.

create table if not exists private.player_heaven_potion_inventory (
  user_id uuid not null references auth.users(id) on delete cascade,
  potion_id text not null check (potion_id in ('angel1','angel2','angel3')),
  quantity integer not null default 0 check (quantity >= 0 and quantity <= 100000),
  updated_at timestamptz not null default clock_timestamp(),
  primary key (user_id,potion_id)
);
alter table private.player_heaven_potion_inventory enable row level security;
revoke all on table private.player_heaven_potion_inventory from public, anon, authenticated;

-- One-time import of the legacy save counts. Invalid, negative, fractional, or
-- unreasonably large client values are ignored rather than trusted as inventory.
insert into private.player_heaven_potion_inventory(user_id,potion_id,quantity)
select gs.user_id,
       item.key,
       case
         when item.value ~ '^[0-9]{1,6}$' then least(item.value::integer,100000)
         else 0
       end
  from public.game_saves gs
  cross join lateral jsonb_each_text(
    case
      when jsonb_typeof(gs.save_data #> '{potions,inventory}')='object'
        then gs.save_data #> '{potions,inventory}'
      else '{}'::jsonb
    end
  ) item
 where item.key in ('angel1','angel2','angel3')
on conflict(user_id,potion_id) do nothing;

-- The private effect row is the sole authority for remaining Heaven Potion rolls.
create table if not exists private.player_heaven_potion_effects (
  user_id uuid primary key references auth.users(id) on delete cascade,
  potion_id text not null check (potion_id in ('angel1','angel2','angel3')),
  remaining_rolls integer not null check (remaining_rolls between 1 and 10000),
  activated_at timestamptz not null default clock_timestamp(),
  updated_at timestamptz not null default clock_timestamp()
);
alter table private.player_heaven_potion_effects enable row level security;
revoke all on table private.player_heaven_potion_effects from public, anon, authenticated;

-- Only trusted server-side transactions may add inventory or activate charges.
create or replace function private.grant_player_heaven_potions(
  p_user_id uuid,
  p_potion_id text,
  p_amount integer
)
returns integer
language plpgsql
security definer
set search_path to ''
as $function$
declare v_quantity integer;
begin
  if p_user_id is null
     or p_potion_id not in ('angel1','angel2','angel3')
     or p_amount is null or p_amount < 1 or p_amount > 100000 then
    raise exception 'invalid_heaven_potion_grant' using errcode='22023';
  end if;

  insert into private.player_heaven_potion_inventory(user_id,potion_id,quantity)
  values(p_user_id,p_potion_id,p_amount)
  on conflict(user_id,potion_id) do update
    set quantity=private.player_heaven_potion_inventory.quantity + excluded.quantity,
        updated_at=clock_timestamp()
    where private.player_heaven_potion_inventory.quantity <= 100000 - excluded.quantity
  returning quantity into v_quantity;

  if not found then
    raise exception 'heaven_potion_inventory_limit' using errcode='22003';
  end if;
  return v_quantity;
end;
$function$;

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
declare v_remaining integer;
begin
  if p_user_id is null
     or p_potion_id not in ('angel1','angel2','angel3')
     or p_roll_charges is null or p_roll_charges < 1 or p_roll_charges > 10000 then
    raise exception 'invalid_heaven_potion_activation' using errcode='22023';
  end if;

  insert into private.player_heaven_potion_effects(
    user_id,potion_id,remaining_rolls,activated_at,updated_at
  ) values (
    p_user_id,p_potion_id,p_roll_charges,clock_timestamp(),clock_timestamp()
  )
  on conflict(user_id) do update
    set remaining_rolls=private.player_heaven_potion_effects.remaining_rolls + excluded.remaining_rolls,
        updated_at=clock_timestamp()
    where private.player_heaven_potion_effects.potion_id=excluded.potion_id
      and private.player_heaven_potion_effects.remaining_rolls <= 10000 - excluded.remaining_rolls
  returning remaining_rolls into v_remaining;

  if not found then
    raise exception 'heaven_potion_already_active_or_charge_limit' using errcode='55000';
  end if;
  return jsonb_build_object('ok',true,'potion_id',p_potion_id,'remaining_rolls',v_remaining);
end;
$function$;

-- Public entry point has no target-user or caller-supplied charge-count argument.
create or replace function public.use_heaven_potion(p_potion_id text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_quantity integer;
  v_active_id text;
  v_charges integer;
  v_activation jsonb;
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;
  if p_potion_id is null or p_potion_id not in ('angel1','angel2','angel3') then
    raise exception 'invalid_heaven_potion' using errcode='22023';
  end if;

  select quantity into v_quantity
    from private.player_heaven_potion_inventory
   where user_id=v_uid and potion_id=p_potion_id
   for update;
  if not found or coalesce(v_quantity,0)<1 then
    raise exception 'heaven_potion_not_owned' using errcode='22023';
  end if;

  select potion_id,remaining_rolls into v_active_id,v_charges
    from private.player_heaven_potion_effects
   where user_id=v_uid
   for update;
  if found and v_active_id<>p_potion_id then
    raise exception 'heaven_potion_already_active' using errcode='55000';
  end if;

  update private.player_heaven_potion_inventory
     set quantity=quantity-1,updated_at=clock_timestamp()
   where user_id=v_uid and potion_id=p_potion_id;

  v_activation := private.activate_player_heaven_potion_effect(v_uid,p_potion_id,1);

  return jsonb_build_object(
    'ok',true,
    'potion_id',p_potion_id,
    'inventory_count',v_quantity-1,
    'remaining_rolls',(v_activation->>'remaining_rolls')::integer
  );
end;
$function$;

create or replace function public.get_heaven_potion_state()
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_inventory jsonb;
  v_effect jsonb;
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='42501'; end if;

  select coalesce(jsonb_object_agg(potion_id,quantity),'{}'::jsonb)
    into v_inventory
    from private.player_heaven_potion_inventory
   where user_id=v_uid;

  select jsonb_build_object('potion_id',potion_id,'remaining_rolls',remaining_rolls)
    into v_effect
    from private.player_heaven_potion_effects
   where user_id=v_uid;

  return jsonb_build_object(
    'inventory',coalesce(v_inventory,'{}'::jsonb),
    'effect',v_effect
  );
end;
$function$;

revoke all on function private.grant_player_heaven_potions(uuid,text,integer) from public,anon,authenticated;
revoke all on function private.activate_player_heaven_potion_effect(uuid,text,integer) from public,anon,authenticated;
grant usage on schema private to service_role;
grant execute on function private.grant_player_heaven_potions(uuid,text,integer) to service_role;
grant execute on function private.activate_player_heaven_potion_effect(uuid,text,integer) to service_role;

revoke all on function public.use_heaven_potion(text) from public, anon, authenticated;
revoke all on function public.get_heaven_potion_state() from public, anon, authenticated;
grant execute on function public.use_heaven_potion(text) to authenticated;
grant execute on function public.get_heaven_potion_state() to authenticated;

comment on table private.player_heaven_potion_inventory is
  'Server-owned Heaven Potion I/II/III inventory. Client save JSON is only a one-time backfill source.';
comment on table private.player_heaven_potion_effects is
  'Server-owned Heaven Potion remaining roll charges; never trusted from client-editable game_saves.';
