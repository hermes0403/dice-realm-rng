-- Narrow coin-boost status reads to the current active records.
create index if not exists admin_actions_coin_boost_global_lookup_idx
  on public.admin_actions (created_at desc)
  where action_type = 'coin_boost' and details->>'scope' = 'all';

create index if not exists admin_actions_coin_boost_personal_lookup_idx
  on public.admin_actions ((details->>'target_user_id'), created_at desc)
  where action_type = 'coin_boost' and details->>'scope' = 'single';

create or replace function public.get_coin_boost_status(p_user_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'global', (
      select a.details
      from public.admin_actions a
      where a.action_type = 'coin_boost'
        and a.details->>'scope' = 'all'
        and a.created_at > pg_catalog.now() - interval '24 hours'
        and nullif(a.details->>'expires_at', '')::timestamptz > pg_catalog.now()
      order by a.created_at desc
      limit 1
    ),
    'personal', (
      select a.details
      from public.admin_actions a
      where a.action_type = 'coin_boost'
        and a.details->>'scope' = 'single'
        and a.details->>'target_user_id' = p_user_id::text
        and a.created_at > pg_catalog.now() - interval '24 hours'
        and nullif(a.details->>'expires_at', '')::timestamptz > pg_catalog.now()
      order by a.created_at desc
      limit 1
    )
  );
$$;

revoke all on function public.get_coin_boost_status(uuid) from public, anon, authenticated;
grant execute on function public.get_coin_boost_status(uuid) to service_role;
