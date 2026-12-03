const HALLOWEEN_DICE_IDS = new Set(["d33", "d34", "d35", "d36"]);
const CHRISTMAS_AUTO_SELL_IDS = new Set(["xmas1", "xmas2", "xmas3", "xmas4"]);
const WEATHER_OPTION_COLORS = Object.freeze({
  rain: "#3298ff",
  snow: "#ffffff",
  thunder: "#fff000",
  crystal: "#d56bff",
  hell: "#ff3434"
});

export const AUTO_SELL_DICE_IDS = Object.freeze([
  "d1", "d2", "d3", "d4", "d5", "d6", "d7", "d8", "d9", "d10", "d11",
  "d28", "d12", "d13", "d14", "d15", "d16", "d29",
  "xmas1", "xmas2", "xmas3", "xmas4"
]);
const AUTO_SELL_DICE_ID_SET = new Set(AUTO_SELL_DICE_IDS);

/** Filter both visible options and stale saved preferences through one allowlist. */
export function filterAutoSellDice(dice, selectedIds = []) {
  const safeIds = [...new Set(
    (Array.isArray(selectedIds) ? selectedIds : []).filter(id => AUTO_SELL_DICE_ID_SET.has(id))
  )];
  const options = (Array.isArray(dice) ? dice : [])
    .filter(item => AUTO_SELL_DICE_ID_SET.has(item.id))
    .slice()
    .sort((a, b) => Number(a.den) - Number(b.den));
  return { dice: options, selectedIds: safeIds };
}

/** The roll handler uses the same allowlist as the settings UI. */
export function isAutoSellDiceEligible(dice, selectedIds = []) {
  return Boolean(
    dice
    && AUTO_SELL_DICE_ID_SET.has(dice.id)
    && !HALLOWEEN_DICE_IDS.has(dice.id)
    && Array.isArray(selectedIds)
    && selectedIds.includes(dice.id)
  );
}

/** Christmas dice options use light red; weather and ordinary colors stay unchanged. */
export function autoSellOptionColor(item) {
  if (CHRISTMAS_AUTO_SELL_IDS.has(item?.id)) return "#ff9eaa";
  if (item?.weather) return WEATHER_OPTION_COLORS[item.weather] || "#4df27c";
  return "#4df27c";
}
