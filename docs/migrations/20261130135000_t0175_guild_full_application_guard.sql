-- T-0175: reject guild applications when the four-member capacity is reached.
-- guild_members_total_cap already protects actual membership inserts. This
-- adds the same guard before creating a pending application, using the guild
-- row lock so the count cannot race with an open join or another approval.
create or replace function private.guild_apply(p_guild_id uuid, p_message text default '')
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_guild public.guilds%rowtype;
  v_member_count integer;
  v_app_id uuid;
  v_existing boolean := false;
begin
  if v_uid is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if char_length(coalesce(p_message, '')) > 120 then
    raise exception 'application_message_too_long' using errcode = '22023';
  end if;
  if exists (select 1 from public.guild_members where user_id = v_uid) then
    raise exception 'already_in_guild' using errcode = '23505';
  end if;

  select *
    into v_guild
    from public.guilds
   where id = p_guild_id and is_public
   for update;

  if not found then
    raise exception 'guild_not_found' using errcode = 'P0002';
  end if;

  select count(*)::integer
    into v_member_count
    from public.guild_members
   where guild_id = v_guild.id;

  if v_member_count >= 4 then
    raise exception 'guild_member_limit_reached' using errcode = '23514';
  end if;

  if v_guild.join_mode = 'open' then
    insert into public.guild_members(guild_id, user_id, role)
    values (v_guild.id, v_uid, 'member');
    return jsonb_build_object('ok', true, 'joined', true);
  end if;

  insert into public.guild_applications(guild_id, applicant_id, message)
  values (v_guild.id, v_uid, coalesce(p_message, ''))
  on conflict (guild_id, applicant_id) where status = 'pending'
  do nothing
  returning id into v_app_id;

  if v_app_id is null then
    v_existing := true;
    select id
      into v_app_id
      from public.guild_applications
     where guild_id = v_guild.id
       and applicant_id = v_uid
       and status = 'pending';
  end if;

  return jsonb_build_object('ok', true, 'application_id', v_app_id, 'already_applied', v_existing);
exception
  when unique_violation then
    raise exception 'already_in_guild' using errcode = '23505';
end;
$function$;

revoke all on function private.guild_apply(uuid, text) from public, anon;
grant execute on function private.guild_apply(uuid, text) to authenticated;
