import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';

const read = path => readFile(new URL('../' + path, import.meta.url), 'utf8');

test('all server snapshot adoption call sites await asynchronous reconciliation', async () => {
  const [cloud, dice, shop, pets, script, potions, gloves] = await Promise.all([
    read('services/cloud-save.js'),
    read('systems/dice.js'),
    read('systems/daily-shop.js'),
    read('systems/pets.js'),
    read('script.js'),
    read('ui/potions.js'),
    read('ui/gloves.js')
  ]);

  assert.match(cloud, /async function adoptServerRoll/);
  assert.match(cloud, /async function adoptServerSale/);
  assert.match(dice, /await adoptServerRoll\(data\.save_data, data\.updated_at\)/);
  assert.match(shop, /await adoptServerRoll\(data\.save_data, data\.updated_at\)/);
  assert.match(pets, /await adoptServerRoll\(data\.save_data, data\.updated_at\)/);
  assert.match(script, /await cloudSaveService\?\.adoptServerRoll\(sale\.save_data, sale\.updated_at\)/);
  assert.equal((potions.match(/await adoptServerRoll\(/g) || []).length, 3);
  assert.equal((gloves.match(/await adoptServerRoll\(/g) || []).length, 3);
});
