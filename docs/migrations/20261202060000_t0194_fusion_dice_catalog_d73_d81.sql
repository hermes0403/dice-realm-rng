-- T-0194: keep the server fusion catalog aligned with the frontend's eternal dice.
-- These nine dice have no weather mutation key in data/eternal-update.js.
insert into private.pet_fusion_dice_catalog (dice_id, dice_name, denominator, weather_key)
values
  ('d73', '翠玉骰子', 350000, null),
  ('d74', '炎晶骰子', 850000, null),
  ('d75', '遠古遺物骰子', 12500000, null),
  ('d76', '帝王骰子', 31000000, null),
  ('d77', '鏡界骰子', 42000000, null),
  ('d78', '無聲骰子', 88000000, null),
  ('d79', '禁忌檔案骰子', 150000000, null),
  ('d80', '萬象骰子', 250000000, null),
  ('d81', '禁域骰子', 400000000, null)
on conflict (dice_id) do update
set dice_name = excluded.dice_name,
    denominator = excluded.denominator,
    weather_key = excluded.weather_key;
