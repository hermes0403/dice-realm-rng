export const NEW_DICE = [
  { id: 'd68', name: '星界殘片', den: 24888888, icon: '✧', color: '#9bdcff', desc: '星界邊緣剝落的碎片，仍保留著古老星光。', effect: '星界殘片' },
  { id: 'd69', name: '深空裂隙', den: 8050000, icon: '⟡', color: '#b8a5ff', desc: '深空裂隙短暫顯現，吞沒周圍的微光。', effect: '深空裂隙' },
  { id: 'd70', name: '永劫核心', den: 110050000, icon: '◉', color: '#ff9bd5', desc: '跨越永劫仍持續運轉的核心。', effect: '永劫核心' },
  { id: 'd71', name: '量子悖論', den: 8255000, icon: '⌘', color: '#9bceff', desc: '同時存在於多種可能中的量子骰子。', effect: '量子悖論' },
  { id: 'd72', name: '原初之眼', den: 974000, icon: '◉', color: '#ffd58f', desc: '凝視骰界最初的光，窺見尚未發生的結果。', effect: '原初之眼' },
  { id: 'd73', name: '翠玉骰子', den: 350000, icon: '◆', color: '#52d6a1', desc: '翠綠玉石凝成的骰子，內部流動著清澈光澤。', effect: '翠玉' },
  { id: 'd74', name: '炎晶骰子', den: 850000, icon: '✦', color: '#ff704d', desc: '熾熱炎晶在骰面深處緩緩燃燒。', effect: '炎晶' },
  { id: 'd75', name: '遠古遺物骰子', den: 12500000, icon: '◈', color: '#bd9668', desc: '來自失落紀元的古老遺物，刻痕仍保存著遠古力量。', effect: '遠古遺物' },
  { id: 'd76', name: '帝王骰子', den: 31000000, icon: '♛', color: '#f0c75e', desc: '象徵骰界王權的珍稀骰子，金色紋章環繞骰面。', effect: '帝王' },
  { id: 'd77', name: '鏡界骰子', den: 42000000, icon: '◇', color: '#83dfff', desc: '映照出另一個骰界的鏡面，真假邊界難以分辨。', effect: '鏡界' },
  { id: 'd78', name: '無聲骰子', den: 88000000, icon: '⚄', color: '#d9dce2', desc: '黑白交錯的無聲骰子，不發出光芒，骰面偶爾短暫消失。', effect: '無聲' },
  { id: 'd79', name: '禁忌檔案骰子', den: 150000000, icon: '◉', color: '#d8b35f', desc: '被封印的神秘檔案，金色眼睛凝視著骰界之外。', effect: '禁忌檔案' },
  { id: 'd80', name: '萬象骰子', den: 250000000, icon: '✺', color: '#d0a0ff', desc: '萬千現象交織成的骰子，蘊含無數可能。', effect: '萬象' },
  { id: 'd81', name: '禁域骰子', den: 400000000, icon: '⬢', color: '#9272ff', desc: '來自不可觸及禁域的骰子，封存著超越常理的力量。', effect: '禁域' }
];

export const ETERNAL_PET_WEIGHTS = [60, 40];
export const ETERNAL_PET_INCOME = { eternal_dawn_guardian: 50000, eternal_starwish_deer: 62500 };

export const ETERNAL_PETS = [
  { id: 'eternal_dawn_guardian', name: '曙光守望者', icon: '🪽', rarity: 'eternal', skill: '裝備後運氣 +35%、擲骰速度 +35%。' },
  { id: 'eternal_starwish_deer', name: '星願靈鹿', icon: '🦌', rarity: 'eternal', skill: '裝備後每 24 小時可隨機獲得天堂藥水 I（40%）或幸運藥水 III（60%）。' }
];

export const ETERNAL_TIER_CONFIG = {
  10: { min_den: 1100001, max_den: 5000001 },
  11: { min_den: 5000002, max_den: 10000000 },
  12: { min_den: 10000001, max_den: 25000000 },
  13: { min_den: 25000001, max_den: 40000000 },
  14: { min_den: 40000001, max_den: 60000000 },
  15: { min_den: 60000001, max_den: 80000000 },
  16: { min_den: 80000001, max_den: 100000000 },
  17: { min_den: 100000001, max_den: 119999999 },
  18: { min_den: 120000000, max_den: 140000000 },
  19: { min_den: 140000001, max_den: 159999999 },
  20: { min_den: 160000000, max_den: 179999999 },
  21: { min_den: 180000000, max_den: 199999999 },
  22: { min_den: 200000000, max_den: null }
};

export const ETERNAL_TIER_RATES = {
  10: { common: 0, rare: 0, legendary: 70, mythic: 27.95, secret: 2, eternal: 0.05 },
  11: { common: 0, rare: 0, legendary: 63, mythic: 30.9, secret: 6, eternal: 0.1 },
  12: { common: 0, rare: 0, legendary: 52, mythic: 32, secret: 15, eternal: 1 },
  13: { common: 0, rare: 0, legendary: 20, mythic: 38, secret: 37, eternal: 5 },
  14: { common: 0, rare: 0, legendary: 0, mythic: 40, secret: 53, eternal: 7 },
  15: { common: 0, rare: 0, legendary: 0, mythic: 8, secret: 80, eternal: 12 },
  16: { common: 0, rare: 0, legendary: 0, mythic: 1, secret: 50, eternal: 49 },
  17: { common: 0, rare: 0, legendary: 0, mythic: 0, secret: 35, eternal: 65 },
  18: { common: 0, rare: 0, legendary: 0, mythic: 0, secret: 20, eternal: 80 },
  19: { common: 0, rare: 0, legendary: 0, mythic: 0, secret: 10, eternal: 90 },
  20: { common: 0, rare: 0, legendary: 0, mythic: 0, secret: 3, eternal: 97 },
  21: { common: 0, rare: 0, legendary: 0, mythic: 0, secret: 0.5, eternal: 99.5 },
  22: { common: 0, rare: 0, legendary: 0, mythic: 0, secret: 0, eternal: 100 }
};
