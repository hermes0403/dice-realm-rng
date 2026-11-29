-- T-0172: Make the authenticated public wrapper execute the protected private member-removal RPC.
-- The private implementation keeps all role hierarchy and same-guild checks.
create or replace function public.guild_remove_member(p_user_id uuid)
returns jsonb
language sql
volatile
security definer
set search_path to ''
as $function$
  select private.guild_remove_member(p_user_id);
$function$;

revoke all on function public.guild_remove_member(uuid) from public, anon;
grant execute on function public.guild_remove_member(uuid) to authenticated;
