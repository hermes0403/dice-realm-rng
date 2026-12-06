import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';

const pets = await readFile(new URL('../data/pets.js', import.meta.url), 'utf8');
const competitionUi = await readFile(new URL('../ui/guild-competition.js', import.meta.url), 'utf8');
const assets = [
  ['guild_rarest_diamond_a', '../assets/pets/guild-rarest-diamond-a.svg'],
  ['guild_rarest_gold_a', '../assets/pets/guild-rarest-gold-a.svg'],
  ['guild_rarest_a', '../assets/pets/guild-rarest-a.svg']
];

test('公會稀有骰子競賽三種餘燼龍獎勵有固定 ID、秘密稀有度與獨立圖片', async () => {
  for (const [id, assetPath] of assets) {
    assert.match(pets, new RegExp("id:'" + id + "'"));
    assert.match(pets, new RegExp('"' + id + '":"\\\\./assets/pets/'));
    assert.match(competitionUi, new RegExp(id));
    const svg = await readFile(new URL(assetPath, import.meta.url), 'utf8');
    assert.match(svg, /<svg[\\s>]/);
    assert.match(svg, /<path/);
  }
  assert.match(pets, /name:'餘燼龍（鑽石變異）'.*rarity:'secret'/);
  assert.match(pets, /name:'餘燼龍（黃金變異）'.*rarity:'secret'/);
  assert.match(pets, /name:'餘燼龍'.*rarity:'secret'/);
  assert.match(pets, /guild_rarest_diamond_a:4800,guild_rarest_gold_a:4800,guild_rarest_a:4800/);
  assert.match(competitionUi, /餘燼龍（鑽石變異）/);
  assert.match(competitionUi, /餘燼龍（黃金變異）/);
  assert.match(competitionUi, /\['餘燼龍', 'guild_rarest_a'\]/);
  assert.doesNotMatch(competitionUi.slice(competitionUi.indexOf("if (competitionType === 'rarest_dice')"), competitionUi.indexOf('return REWARD_PACKAGES')), /lion_king|placeholder/);
});
