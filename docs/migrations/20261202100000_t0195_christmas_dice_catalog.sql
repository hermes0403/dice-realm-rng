-- T-0195: add the six Christmas dice to the server-authoritative fusion catalog.
insert into private.pet_fusion_dice_catalog (dice_id, dice_name, denominator, weather_key)
values
  ('xmas1', '雪花骰子', 1237, null),
  ('xmas2', '聖誕鈴鐺骰子', 8763, null),
  ('xmas3', '糖果手杖骰子', 34817, null),
  ('xmas4', '聖誕樹骰子', 147293, null),
  ('xmas5', '馴鹿骰子', 983621, null),
  ('xmas6', '聖誕奇蹟骰子', 10384729, null)
on conflict (dice_id) do update
set dice_name = excluded.dice_name,
    denominator = excluded.denominator,
    weather_key = excluded.weather_key;
