-- T-0214 follow-up: correct the legacy progress ratio to use the cost of the guild's current level.
-- This preserves the stored level and the exact fraction of progress toward the next level.

do $correction$
declare
  v_old_costs bigint[] := array[100,250,500,850,1300,1400,1600,1800,2000,2200,2500,2600,2750,3000,3600,3900,4500,4800,5000];
  v_new_costs bigint[] := array[100,250,500,850,1300,1900,2700,3000,4000,5600,6500,7800,9500,12800,14800,15000,16000,17000,17500,18000,18300,18600,19000,20000,20500,21000];
  v_guild record;
  v_old_base bigint;
  v_new_base bigint;
  v_old_progress bigint;
  v_new_progress bigint;
  v_offset bigint;
begin
  for v_guild in select id, level::integer as level, xp_total from public.guilds loop
    if v_guild.level <= 1 then
      v_offset := 0;
    elsif v_guild.level <= array_length(v_old_costs, 1) then
      select coalesce(sum(x), 0) into v_old_base
        from unnest(v_old_costs[1:v_guild.level - 1]) as x;
      select coalesce(sum(x), 0) into v_new_base
        from unnest(v_new_costs[1:v_guild.level - 1]) as x;
      v_old_progress := greatest(0, least(v_old_costs[v_guild.level], v_guild.xp_total - v_old_base));
      v_new_progress := round(v_old_progress::numeric * v_new_costs[v_guild.level] / v_old_costs[v_guild.level])::bigint;
      v_offset := greatest(0, v_new_base + v_new_progress - v_guild.xp_total);
    elsif v_guild.level = 20 then
      select coalesce(sum(x), 0) into v_new_base
        from unnest(v_new_costs[1:19]) as x;
      v_offset := greatest(0, v_new_base - v_guild.xp_total);
    else
      v_offset := greatest(0, v_guild.level_xp_offset);
    end if;

    update public.guilds
       set level_xp_offset = v_offset
     where id = v_guild.id;
  end loop;
end;
$correction$;
