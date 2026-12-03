import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import {
  ETERNAL_TIER_CONFIG,
  ETERNAL_TIER_RATES
} from '../data/eternal-update.js';

const expected = [
  { tier: 17, min: 100000001, max: 119999999, secret: 35, eternal: 65 },
  { tier: 18, min: 120000000, max: 140000000, secret: 20, eternal: 80 },
  { tier: 19, min: 140000001, max: 159999999, secret: 10, eternal: 90 },
  { tier: 20, min: 160000000, max: 179999999, secret: 3, eternal: 97 },
  { tier: 21, min: 180000000, max: 199999999, secret: 0.5, eternal: 99.5 },
  { tier: 22, min: 200000000, max: null, secret: 0, eternal: 100 }
];

test('Eternal fusion tiers 17-22 use the requested ranges and rarity rates', () => {
  for (const row of expected) {
    assert.deepEqual(ETERNAL_TIER_CONFIG[row.tier], {
      min_den: row.min,
      max_den: row.max
    });
    assert.deepEqual(ETERNAL_TIER_RATES[row.tier], {
      common: 0,
      rare: 0,
      legendary: 0,
      mythic: 0,
      secret: row.secret,
      eternal: row.eternal
    });
    const total = Object.values(ETERNAL_TIER_RATES[row.tier])
      .reduce((sum, value) => sum + Number(value), 0);
    assert.equal(total, 100, `tier ${row.tier} must total 100%`);
  }
});

test('Eternal fusion tier ranges are contiguous from tier 17 through tier 22', () => {
  for (let index = 1; index < expected.length; index++) {
    assert.equal(
      expected[index].min,
      expected[index - 1].max + 1,
      `tier ${expected[index].tier} must begin immediately after the previous tier`
    );
  }
  assert.equal(expected.at(-1).max, null, 'tier 22 must cover 200,000,000 and above');
});

test('Supabase migration updates the server-authoritative fusion function to the same tiers', () => {
  const migration = readFileSync(
    new URL('../docs/migrations/20261203090000_t0197_eternal_pet_fusion_tiers_17_22.sql', import.meta.url),
    'utf8'
  );
  assert.match(migration, /private\.perform_pet_fusion\(text,text,uuid\)/);
  for (const row of expected) {
    const max = row.max == null ? 'null::bigint' : `${row.max}::bigint`;
    assert.ok(
      migration.includes(`(${row.tier},${row.min}::bigint,${max})`),
      `migration must include tier ${row.tier} range`
    );
    assert.ok(
      migration.includes(`"secret":${row.secret},"eternal":${row.eternal}`),
      `migration must include tier ${row.tier} rarity rates`
    );
  }
});
