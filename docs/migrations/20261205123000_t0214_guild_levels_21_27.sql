-- T-0214: extend guild progression through Lv.27, preserve existing rewards and grant mythic pets server-side.
-- Existing guild reward events, mail and player assets are never retroactively changed.

alter table public.player_grants
  add column if not exists angel3_total bigint not null default 0 check (angel3_total >= 0),
  add column if not exists pet_grants jsonb not null default '[]'::jsonb check (jsonb_typeof(pet_grants) = 'array');

alter table public.guilds
  add column if not exists level_xp_offset bigint not null default 0 check (level_xp_offset >= 0);

do $migration$
declare
  v_definition text;
  v_guild record;
  v_old_cost_array bigint[] := array[100,250,500,850,1300,1400,1600,1800,2000,2200,2500,2600,2750,3000,3600,3900,4500,4800,5000];
  v_new_cost_array bigint[] := array[100,250,500,850,1300,1900,2700,3000,4000,5600,6500,7800,9500,12800,14800,15000,16000,17000,17500,18000,18300,18600,19000,20000,20500,21000];
  v_old_base bigint;
  v_new_base bigint;
  v_old_progress bigint;
  v_new_progress bigint;
  v_offset bigint;
  v_old_costs text := '100,250,500,850,1300,1400,1600,1800,2000,2200,2500,2600,2750,3000,3600,3900,4500,4800,5000';
  v_new_costs text := '100,250,500,850,1300,1900,2700,3000,4000,5600,6500,7800,9500,12800,14800,15000,16000,17000,17500,18000,18300,18600,19000,20000,20500,21000';
begin
  -- Preserve each existing guild's current level and proportional progress while adopting the new thresholds.
  for v_guild in select id, level::integer as level, xp_total from public.guilds loop
    if v_guild.level > 1 and v_guild.level <= array_length(v_old_cost_array, 1) + 1 then
      select coalesce(sum(x), 0) into v_old_base from unnest(v_old_cost_array[1:v_guild.level - 1]) as x;
      select coalesce(sum(x), 0) into v_new_base from unnest(v_new_cost_array[1:v_guild.level - 1]) as x;
      v_old_progress := greatest(0, least(v_old_cost_array[v_guild.level - 1], v_guild.xp_total - v_old_base));
      v_new_progress := round(v_old_progress::numeric * v_new_cost_array[v_guild.level - 1] / v_old_cost_array[v_guild.level - 1])::bigint;
      v_offset := greatest(0, v_new_base + v_new_progress - v_guild.xp_total);
      update public.guilds set level_xp_offset = v_offset where id = v_guild.id;
    end if;
  end loop;

  v_definition := pg_get_functiondef('private.guild_level_for_xp(bigint)'::regprocedure);
  if position(v_old_costs in v_definition) = 0 then
    raise exception 'guild_level_for_xp_costs_unexpected';
  end if;
  v_definition := replace(v_definition, v_old_costs, v_new_costs);
  execute v_definition;

  v_definition := pg_get_functiondef('private.guild_get_daily_tasks()'::regprocedure);
  if position(v_old_costs in v_definition) = 0 then
    raise exception 'guild_get_daily_tasks_costs_unexpected';
  end if;
  v_definition := replace(v_definition, v_old_costs, v_new_costs);
  v_definition := replace(v_definition, 'if v_level < 20 then', 'if v_level < 27 then');
  v_definition := replace(v_definition, '  v_xp_total bigint;', E'  v_xp_total bigint;\n  v_level_xp_offset bigint := 0;');
  v_definition := replace(v_definition, 'select name, xp_total into v_guild_name, v_xp_total', 'select name, xp_total, level_xp_offset into v_guild_name, v_xp_total, v_level_xp_offset');
  v_definition := replace(v_definition, 'v_level := private.guild_level_for_xp(v_xp_total);', 'v_level := private.guild_level_for_xp(v_xp_total + v_level_xp_offset);');
  v_definition := replace(v_definition, 'v_xp_in_level := greatest(0, v_xp_total);', 'v_xp_in_level := greatest(0, v_xp_total + v_level_xp_offset);');
  execute v_definition;

  v_definition := pg_get_functiondef('private.add_guild_xp(uuid,bigint)'::regprocedure);
  v_definition := replace(v_definition,
    'when 17 then v_reward_key := ''angel1''; v_reward_type := ''potion''; v_reward_text := ''天堂藥水 I ×1'';',
    'when 17 then v_reward_key := ''angel1''; v_reward_type := ''potion''; v_reward_text := ''天堂藥水 I ×1'';');
  v_definition := replace(v_definition,
    'when 18 then v_reward_key := ''angel1''; v_reward_type := ''potion''; v_reward_text := ''天堂藥水 I ×2''; v_reward_amount := 2;',
    'when 18 then v_reward_key := ''angel1''; v_reward_type := ''potion''; v_reward_text := ''天堂藥水 I ×2''; v_reward_amount := 2;');
  v_definition := replace(v_definition,
    'when 19 then v_reward_key := ''guild_background''; v_reward_type := ''cosmetic''; v_reward_text := ''專屬公會背景'';',
    'when 19 then v_reward_key := ''guild_background''; v_reward_type := ''cosmetic''; v_reward_text := ''紫金色調、極光幻境背景'';');
  v_definition := replace(v_definition,
    'when 20 then v_reward_key := ''angel2''; v_reward_type := ''potion''; v_reward_text := ''天堂藥水 II ×1'';',
    'when 20 then v_reward_key := ''angel2''; v_reward_type := ''potion''; v_reward_text := ''天堂藥水 II ×1'';
      when 21 then v_reward_key := ''luck2''; v_reward_type := ''potion''; v_reward_text := ''幸運藥水 II ×10''; v_reward_amount := 10;
      when 22 then v_reward_key := ''angel1''; v_reward_type := ''potion''; v_reward_text := ''天堂藥水 I ×1'';
      when 23 then v_reward_key := ''random_mythic_pet''; v_reward_type := ''pet''; v_reward_text := ''隨機神話寵物（排除聖誕節及公會限定寵物）'';
      when 24 then v_reward_key := ''money2''; v_reward_type := ''potion''; v_reward_text := ''金錢藥水 II ×8''; v_reward_amount := 8;
      when 25 then v_reward_key := ''angel3''; v_reward_type := ''potion''; v_reward_text := ''天堂藥水 III ×1'';');
  v_definition := replace(v_definition,
    '      else raise exception ''guild_level_reward_missing'';',
    '      when 26 then v_reward_key := ''name_color_ember''; v_reward_type := ''cosmetic''; v_reward_text := ''紅曜金文字'';
      when 27 then v_reward_key := ''guild_background_crimson''; v_reward_type := ''cosmetic''; v_reward_text := ''深空星環背景'';
      else raise exception ''guild_level_reward_missing'';');
  if position('when 27 then' in v_definition) = 0 then
    raise exception 'guild_reward_schedule_patch_failed';
  end if;
  v_definition := replace(v_definition, 'v_new_level := private.guild_level_for_xp(v_new_xp);', 'v_new_level := private.guild_level_for_xp(v_new_xp + coalesce(v_guild.level_xp_offset, 0));');
  v_definition := replace(v_definition,
    'angel2_total = angel2_total + case when v_reward_key = ''angel2'' then v_reward_amount else 0 end,',
    E'angel2_total = angel2_total + case when v_reward_key = ''angel2'' then v_reward_amount else 0 end,\n               angel3_total = angel3_total + case when v_reward_key = ''angel3'' then v_reward_amount else 0 end,');
  v_definition := replace(v_definition, '  v_body text;', '  v_body text;
  v_pet_id text;
  v_pet jsonb;
  v_weight_roll numeric;
  v_weight_lo bigint;
  v_weight_hi bigint;
  v_weight_kg bigint;');
  v_definition := replace(v_definition, '    v_reward_amount := 1;', '    v_reward_amount := 1;
    v_mail_id := null;');
  v_definition := replace(v_definition,
    '          when ''bonus'' then ''公會 XP 加成已啟用。''
          else ''此為公會共享解鎖，所有成員均可使用。''',
    '          when ''bonus'' then ''公會 XP 加成已啟用。''
          when ''pet'' then ''隨機神話寵物已加入領取佇列，背包有空位後會自動放入。''
          else ''此為公會共享解鎖，所有成員均可使用。''');
  v_definition := replace(v_definition,
    '      if found and v_reward_type = ''potion'' then',
    '      if v_mail_id is not null and v_reward_type = ''pet'' then
        select mythic.pet_id into v_pet_id
          from unnest(array[''m1'',''m3'',''m4'',''m5'',''m6'',''m7'',''m8'',''m9'']) as mythic(pet_id)
         order by random()
         limit 1;
        v_weight_roll := random() * 100;
        if v_weight_roll < 70 then v_weight_lo := 1; v_weight_hi := 50;
        elsif v_weight_roll < 90 then v_weight_lo := 51; v_weight_hi := 99;
        elsif v_weight_roll < 98 then v_weight_lo := 100; v_weight_hi := 200;
        elsif v_weight_roll < 99.5 then v_weight_lo := 201; v_weight_hi := 500;
        elsif v_weight_roll < 99.75 then v_weight_lo := 501; v_weight_hi := 1000;
        elsif v_weight_roll < 99.87 then v_weight_lo := 1001; v_weight_hi := 2000;
        elsif v_weight_roll < 99.93 then v_weight_lo := 2001; v_weight_hi := 5000;
        elsif v_weight_roll < 99.955 then v_weight_lo := 5001; v_weight_hi := 10000;
        elsif v_weight_roll < 99.975 then v_weight_lo := 10001; v_weight_hi := 40000;
        elsif v_weight_roll < 99.985 then v_weight_lo := 40001; v_weight_hi := 100000;
        elsif v_weight_roll < 99.990 then v_weight_lo := 100001; v_weight_hi := 500000;
        elsif v_weight_roll < 99.993 then v_weight_lo := 500001; v_weight_hi := 3000000;
        elsif v_weight_roll < 99.995 then v_weight_lo := 3000001; v_weight_hi := 8000000;
        elsif v_weight_roll < 99.996 then v_weight_lo := 8000001; v_weight_hi := 10000000;
        elsif v_weight_roll < 99.999 then v_weight_lo := 10000001; v_weight_hi := 1000000000;
        elsif v_weight_roll < 99.9999 then v_weight_lo := 1000000001; v_weight_hi := 149597870699;
        elsif v_weight_roll < 99.999999 then v_weight_lo := 149597870700; v_weight_hi := 149597870700;
        else v_weight_lo := 1; v_weight_hi := 50;
        end if;
        if v_weight_lo = 149597870700 then
          v_weight_kg := v_weight_lo;
        else
          v_weight_kg := floor(v_weight_lo + random() * (v_weight_hi - v_weight_lo + 1))::bigint;
        end if;
        v_pet := jsonb_build_object(
          ''id'', v_pet_id, ''kg'', v_weight_kg, ''sourceTier'', 9,
          ''uid'', ''pet-guild-'' || gen_random_uuid()::text,
          ''createdAt'', clock_timestamp()
        );
        insert into public.player_grants (user_id)
        values (v_member.user_id)
        on conflict (user_id) do nothing;
        update public.player_grants
           set pet_grants = coalesce(pet_grants, ''[]''::jsonb) || jsonb_build_array(v_pet),
               updated_at = now()
         where user_id = v_member.user_id;
      end if;

      if found and v_reward_type = ''potion'' then');
  execute v_definition;

  alter table public.guilds drop constraint if exists guilds_level_range_check;
  alter table public.guilds add constraint guilds_level_range_check check (level between 1 and 27);

  alter table public.guilds drop constraint if exists guilds_name_color_check;
  alter table public.guilds add constraint guilds_name_color_check
    check (name_color in ('default','nebula','ice','ember'));
  alter table public.guilds drop constraint if exists guilds_background_theme_check;
  alter table public.guilds add constraint guilds_background_theme_check
    check (background_theme in ('default','aurora','crimson'));

  v_definition := pg_get_functiondef('private.guild_update_cosmetics(text,text,text)'::regprocedure);
  v_definition := replace(v_definition, 'v_name_color not in (''default'',''nebula'',''ice'')',
    'v_name_color not in (''default'',''nebula'',''ice'',''ember'')');
  v_definition := replace(v_definition, 'v_background_theme not in (''default'',''aurora'')',
    'v_background_theme not in (''default'',''aurora'',''crimson'')');
  v_definition := replace(v_definition,
    '  if v_badge_effect <> ''none'' and not exists (',
    '  if v_name_color = ''ember'' and not exists (
    select 1 from public.guild_level_reward_events e
    where e.guild_id = v_guild_id and e.reward_key = ''name_color_ember'' and e.reward_type = ''cosmetic''
  ) then raise exception ''guild_name_color_ember_locked'' using errcode = ''42501''; end if;

  if v_badge_effect <> ''none'' and not exists (');
  v_definition := replace(v_definition,
    '  update public.guilds
     set name_color = v_name_color,',
    '  if v_background_theme = ''crimson'' and not exists (
    select 1 from public.guild_level_reward_events e
    where e.guild_id = v_guild_id and e.reward_key = ''guild_background_crimson'' and e.reward_type = ''cosmetic''
  ) then raise exception ''guild_background_crimson_locked'' using errcode = ''42501''; end if;

  update public.guilds
     set name_color = v_name_color,');
  execute v_definition;

  -- Keep the existing event-pet sale RPC aligned with the approved event pet rarities.
  v_definition := pg_get_functiondef('public.sell_owned_pets(text[])'::regprocedure);
  v_definition := replace(v_definition,
    'when v_pet ->> ''id'' = ''christmas_candy_cane_elf'' then ''rare''',
    'when v_pet ->> ''id'' = ''christmas_candy_cane_elf'' then ''mythic''');
  v_definition := replace(v_definition,
    'when v_pet ->> ''id'' = ''christmas_snowman'' then ''mythic''',
    'when v_pet ->> ''id'' = ''christmas_snowman'' then ''rare''');
  execute v_definition;
end;
$migration$;

comment on constraint guilds_level_range_check on public.guilds is
  'Guild progression supports levels 1 through 27.';
