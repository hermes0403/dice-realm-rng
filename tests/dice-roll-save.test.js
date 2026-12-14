import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';

const diceSource = await readFile(new URL('../systems/dice.js', import.meta.url), 'utf8');
const cloudSource = await readFile(new URL('../services/cloud-save.js', import.meta.url), 'utf8');
const styleSource = await readFile(new URL('../style.css', import.meta.url), 'utf8');
const mainRenderSource = await readFile(new URL('../ui/main-render.js', import.meta.url), 'utf8');
const indexHtmlSource = await readFile(new URL('../index.html', import.meta.url), 'utf8');
const scriptSource = await readFile(new URL('../script.js', import.meta.url), 'utf8');
const equipmentSource = await readFile(new URL('../data/equipment.js', import.meta.url), 'utf8');
const diceCatalogSource = await readFile(new URL('../data/dice.js', import.meta.url), 'utf8');
const petSystemSource = await readFile(new URL('../systems/pets.js', import.meta.url), 'utf8');
const petSkillSource = await readFile(new URL('../systems/pet-skills.js', import.meta.url), 'utf8');
const migrationSource = await readFile(new URL('../docs/migrations/20261206200000_t0006_server_authoritative_roll.sql', import.meta.url), 'utf8');
const multiplierMigrationSource = await readFile(new URL('../supabase/migrations/20261209162300_t0246_admin_player_multipliers.sql', import.meta.url), 'utf8');

test('roll counter is saved immediately through the shared save service', () => {
  const increment = diceSource.indexOf('state.rolls = Math.max(0, Number(state.rolls) || 0) + 1;');
  const saveAfterIncrement = diceSource.indexOf('save();', increment);
  const nextStatement = diceSource.indexOf('const face =', increment);
  assert.notEqual(increment, -1, 'roll counter increment exists');
  assert.ok(saveAfterIncrement > increment && saveAfterIncrement < nextStatement,
    'shared save() runs immediately after increment and before animation setup');
  assert.ok(!diceSource.slice(increment, nextStatement).includes('localStorage.setItem'),
    'roll counter does not bypass scoped save handling');
});

test('completed roll result is saved before async announcement and reveal work', () => {
  const result = diceSource.indexOf("documentRef.getElementById('resultSub').textContent =");
  const resultSave = diceSource.indexOf('save();', result);
  const announcement = diceSource.indexOf('broadcastRareRoll(dice,', result);
  assert.notEqual(result, -1, 'result UI update exists');
  assert.ok(resultSave > result && resultSave < announcement,
    'completed inventory/counter state is saved before async announcement');
});

test('cloud bootstrap only merges same-tab mutations made after the request began', () => {
  const request = cloudSource.indexOf("await supabaseClient.from('game_saves')");
  const localMutationCheck = cloudSource.indexOf('const localChangedDuringLoad = localSaveAfterCloud !== localSaveAtLoadStart', request);
  const writerCheck = cloudSource.indexOf('latestLocalSnapshot?._cloudWriterId === localWriterId', localMutationCheck);
  const temporaryBase = cloudSource.indexOf('(sameTabMutationDuringLoad ? localSaveBeforeCloud : null)', writerCheck);
  const merge = cloudSource.indexOf('mergeCloudSavePayload(basePayload, localSnapshotForMerge, cloudPayload)', temporaryBase);
  assert.notEqual(request, -1, 'cloud save request exists');
  assert.ok(localMutationCheck > request, 'local mutation is checked after the cloud request');
  assert.ok(writerCheck > localMutationCheck, 'only this tab’s own save is treated as an in-flight mutation');
  assert.ok(temporaryBase > writerCheck, 'the pre-request local snapshot is used as a temporary common base');
  assert.ok(merge > temporaryBase, 'only the in-flight local delta is merged into cloud state');
  assert.ok(!cloudSource.includes('localIsNewerThanCloud'),
    'the old whole-snapshot timestamp/roll-count heuristic is removed');
});

test('rare dice reveal uses five distinct cinematic tiers and preserves the 1/4096 moment', () => {
  assert.match(diceSource, /den === 4096 \? 'comet'/, '1/4096 uses its own comet reveal');
  assert.match(diceSource, /den < 100000 \? 'rare'/, '10,000–99,999 uses the rare tier');
  assert.match(diceSource, /den < 1000000 \? 'anomaly'/, '100,000–999,999 uses the anomaly tier');
  assert.match(diceSource, /den < 10000000 \? 'mythic'/, '1,000,000–9,999,999 uses the mythic tier');
  assert.match(diceSource, /: 'cosmic';/, '10,000,000+ uses the cosmic tier');
  assert.match(diceSource, /tier === 'comet' \? 720 : 750/, 'comet reveal has a staged entrance');
  assert.match(diceSource, /tier === 'anomaly' \? 2600/, 'anomaly keeps its long reveal');
  assert.match(diceSource, /tier === 'mythic' \? 3400/, 'mythic keeps its long reveal');
  assert.match(diceSource, /tier === 'cosmic' \? 4200/, 'cosmic keeps its longest reveal');
  assert.match(diceSource, /else if \(dice\.den === 4096\) await playRarityReveal\(dice\)/,
    '1/4096 no longer uses the compact 720ms Halloween reveal');
});

test('all reveal tiers have unique visual treatment and reduced-motion fallback', () => {
  for (const tier of ['comet', 'rare', 'anomaly', 'mythic', 'cosmic']) {
    assert.ok(styleSource.includes('.rarity-overlay.tier-' + tier), tier + ' visual theme exists');
  }
  assert.ok(styleSource.includes('.rarity-overlay.glitch-reveal'), 'glitch dice keep their dedicated visual identity');
  assert.ok(styleSource.includes('prefers-reduced-motion:reduce'), 'reduced-motion fallback remains available');
  assert.ok(styleSource.includes('@keyframes cosmicArrival'), 'cosmic tier has a dedicated arrival sequence');
});

test('rare reveal sound is generated locally without network or database requests', () => {
  assert.ok(diceSource.includes('function playRevealSound(tier, glitch = false)'), 'local sound generator exists');
  assert.ok(diceSource.includes('new AudioContextClass()'), 'sound uses browser audio only');
  assert.ok(!diceSource.includes('fetch('), 'reveal sound does not fetch external audio');
});

test('roll completion uses incremental rendering instead of rebuilding every game panel', () => {
  assert.match(diceSource, /renderAfterRoll\(\);/);
  assert.match(mainRenderSource, /function renderAfterRoll\(\)[\s\S]*?const activePage = documentRef\.querySelector\('\.page\.active'\)\?\.id;/);
  for (const page of ['inventory', 'codex', 'workshop', 'quests', 'profile', 'pets']) {
    assert.ok(mainRenderSource.includes("activePage === 'page-" + page + "'"), 'visible page refresh missing: ' + page);
  }
  assert.match(mainRenderSource, /return \{ render, renderAfterRoll \};/);
});

test('roll animation and processing use the same speed-based delay and a composited face animation', () => {
  assert.match(diceSource, /function rollDelayMs\(value = speed\(\)\)/);
  assert.match(diceSource, /const rollDuration = rollDelayMs\(rollSpeed\)/);
  assert.match(diceSource, /\}, rollDuration, 'dice-roll-processing'\)/);
  assert.match(diceSource, /rollDelayMs\(\), 'auto-roll'\)/);
  assert.match(styleSource, /\.dice\.rolling\{[^}]*animation:roll var\(--dice-roll-duration/s);
  assert.match(styleSource, /\.dice\.rolling\{[^}]*will-change:transform[^}]*filter:none/s);
});

test('luck inputs and tenth-roll bonus stay aligned between the UI and authoritative server', () => {
  assert.match(scriptSource, /function luck\(\)\{return Math\.min\(600,currentGlove\(\)\.luck\+potionLuck\(\)\+petBonusTotals\(\)\.luck\+Number\(activeGlobalBoost\(\)\.luck_percent\|\|0\)\+\(\(Number\(S\.petSkillLuckCharges\)\|\|0\)>0\?\(Number\(S\.petSkillLuckBonus\)\|\|100\):0\)\+Number\(getPlayerMultipliers\(\)\.luck_percent\|\|0\)\)\}/);
  assert.match(multiplierMigrationSource, /v_luck := least\(600,v_glove_luck\+v_luck_potion_bonus\+v_pet_luck\+v_global_luck\+v_charge_bonus\+v_admin_luck\)/);
  assert.match(multiplierMigrationSource, /v_effective_luck := least\(600,v_luck\+case when v_tenth then 100 else 0 end\)/);
  assert.match(migrationSource, /v_high_luck := v_luck>100/);
  assert.match(diceSource, /const effective = Math\.max\(0, Math\.min\(600, currentLuck \+ \(tenthRoll \? 100 : 0\)\)\)/);
  assert.match(diceSource, /boostLuck > 100/);
  for (const [id, value] of [['g1',10],['g2',15],['g3',20],['g4',22],['g5',26],['g6',33],['g8',35],['g9',38]]) {
    assert.ok(diceCatalogSource.includes("id:'" + id + "'") && diceCatalogSource.includes("luck:" + value), 'glove luck missing ' + id);
    assert.ok(migrationSource.includes("when '" + id + "' then " + value), 'server glove luck mismatch ' + id);
  }
  for (const [id, value] of [['luck1',10],['luck2',20],['luck3',33]]) {
    assert.ok(equipmentSource.includes("id:'" + id + "'") && equipmentSource.includes("luck:" + value), 'potion luck missing ' + id);
    assert.ok(migrationSource.includes("when '" + id + "' then " + value), 'server potion luck mismatch ' + id);
  }
  assert.match(petSystemSource, /common: \{ luck: 1, speed: 0 \}[\s\S]*?eternal: \{ luck: 35, speed: 35 \}/);
  assert.match(migrationSource, /when 'common' then 1 when 'rare' then 1 when 'legendary' then 2[\s\S]*?when 'mythic' then 3 when 'secret' then 7 when 'eternal' then 35/);
  assert.match(petSkillSource, /if \(weight <= 200\) return 1\.2;[\s\S]*?if \(weight <= 3000000\) return 4;[\s\S]*?return 4\.5;/);
  assert.match(migrationSource, /when p_kg<=200 then 1\.2[\s\S]*?when p_kg<=3000000 then 4[\s\S]*?else 4\.5/);
});

test('tenth-roll luck messaging accurately describes the additive +100 percentage-point bonus', () => {
  assert.match(diceSource, /第 10 抽觸發額外運氣 \+100%！/);
  assert.doesNotMatch(diceSource, /雙倍運氣|本抽運氣 ×2/);
  assert.doesNotMatch(mainRenderSource, /下一抽雙倍運氣/);
  assert.match(mainRenderSource, /下一抽運氣 \+100%！/);
  assert.match(indexHtmlSource, /<span>第 10 抽 \+100%<\/span>/);
  assert.match(multiplierMigrationSource, /v_effective_luck := least\(600,v_luck\+case when v_tenth then 100 else 0 end\)/);
});


test('cloud roll RPC starts before the visual delay and overlaps the roll animation', () => {
  const doRollStart = diceSource.indexOf('function doRoll()');
  const cloudStart = diceSource.indexOf("pendingCloudRollRequest = Promise.resolve(supabaseClient.rpc('roll_dice'", doRollStart);
  const visualTimer = diceSource.indexOf("}, rollDuration, 'dice-roll-processing')", doRollStart);
  const processCall = diceSource.indexOf('processCloudRoll(currentRollSequence, cloudRollRequest)', cloudStart);
  assert.ok(cloudStart > doRollStart && cloudStart < visualTimer,
    'authoritative RPC starts immediately before the visual timer');
  assert.ok(processCall > cloudStart && processCall < visualTimer,
    'the timer callback awaits the RPC that was already started before the timer');
  assert.match(diceSource, /async function processCloudRoll\(currentRollSequence, cloudRollRequest\)/);
  assert.match(diceSource, /const settled = await cloudRollRequest/);
  assert.match(diceSource, /Math\.max\(100, 650 \/ \(1 \+ rollSpeed \/ 100\)\)/);
  assert.match(diceSource, /rollButton\.style\.setProperty\('--roll-duration', rollDuration \+ 'ms'\)/);
  assert.match(diceSource, /\}, 250, 'dice-roll-settle'\)/,
    'local-only rolls retain their existing render settle timing');
});
