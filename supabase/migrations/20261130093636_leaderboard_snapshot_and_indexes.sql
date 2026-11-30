-- Leaderboard snapshot uses bounded payloads and stable server-side ranking.
create index if not exists player_profiles_roll_leaderboard_idx
  on public.player_profiles (total_rolls desc, user_id asc);

create index if not exists player_profiles_rare_leaderboard_idx
  on public.player_profiles (rarest_den desc, total_rolls desc, user_id asc)
  where rarest_den > 0;

create index if not exists player_profiles_income_leaderboard_idx
  on public.player_profiles (pet_income_per_second desc, total_rolls desc, user_id asc);

create or replace function public.get_player_leaderboard_snapshot()
returns jsonb
language sql
stable
security invoker
set search_path = public
as $$
  with me as (
    select user_id, total_rolls, rarest_den, pet_income_per_second
    from public.player_profiles
    where user_id = (select auth.uid())
  ),
  roll_top as (
    select user_id, username, total_rolls, unique_dice
    from public.player_profiles
    order by total_rolls desc, user_id asc
    limit 10
  ),
  rare_top as (
    select user_id, username, total_rolls, rarest_den
    from public.player_profiles
    where rarest_den > 0
    order by rarest_den desc, total_rolls desc, user_id asc
    limit 10
  ),
  income_top as (
    select user_id, username, total_rolls, pet_income_per_second
    from public.player_profiles
    order by pet_income_per_second desc, total_rolls desc, user_id asc
    limit 10
  ),
  my_ranks as (
    select
      (select count(*) + 1 from public.player_profiles p, me
       where p.total_rolls > me.total_rolls
          or (p.total_rolls = me.total_rolls and p.user_id < me.user_id)) as roll_rank,
      (select count(*) + 1 from public.player_profiles p, me
       where p.rarest_den > 0 and
         (p.rarest_den > me.rarest_den
          or (p.rarest_den = me.rarest_den and p.total_rolls > me.total_rolls)
          or (p.rarest_den = me.rarest_den and p.total_rolls = me.total_rolls and p.user_id < me.user_id))) as rare_rank,
      (select count(*) + 1 from public.player_profiles p, me
       where p.pet_income_per_second > me.pet_income_per_second
          or (p.pet_income_per_second = me.pet_income_per_second and p.total_rolls > me.total_rolls)
          or (p.pet_income_per_second = me.pet_income_per_second and p.total_rolls = me.total_rolls and p.user_id < me.user_id)) as income_rank
  )
  select jsonb_build_object(
    'roll', coalesce((select jsonb_agg(to_jsonb(roll_top) order by total_rolls desc, user_id asc) from roll_top), '[]'::jsonb),
    'rare', coalesce((select jsonb_agg(to_jsonb(rare_top) order by rarest_den desc, total_rolls desc, user_id asc) from rare_top), '[]'::jsonb),
    'income', coalesce((select jsonb_agg(to_jsonb(income_top) order by pet_income_per_second desc, total_rolls desc, user_id asc) from income_top), '[]'::jsonb),
    'my_rank', (select to_jsonb(my_ranks) from my_ranks)
  );
$$;

grant execute on function public.get_player_leaderboard_snapshot() to anon, authenticated;
