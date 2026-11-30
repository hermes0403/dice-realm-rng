import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';

const migration = await readFile(new URL('../docs/migrations/20261130135000_t0175_guild_full_application_guard.sql', import.meta.url), 'utf8');
const ui = await readFile(new URL('../ui/guild.js', import.meta.url), 'utf8');

test('公會滿四人時，伺服器在建立申請前鎖定公會並拒絕', () => {
  const lockIndex = migration.indexOf('for update');
  const countIndex = migration.indexOf('select count(*)::integer');
  const fullCheckIndex = migration.indexOf('if v_member_count >= 4');
  const applicationInsertIndex = migration.indexOf('insert into public.guild_applications');
  assert.ok(lockIndex >= 0, '申請流程必須鎖定公會資料列');
  assert.ok(countIndex > lockIndex, '人數必須在鎖定公會後查詢');
  assert.ok(fullCheckIndex > countIndex && fullCheckIndex < applicationInsertIndex, '滿員檢查必須在新增申請前執行');
  assert.match(migration, /raise exception 'guild_member_limit_reached'/);
  assert.match(migration, /security definer[\s\S]*set search_path to ''/i);
  assert.match(migration, /auth\.uid\(\)/);
});

test('搜尋結果顯示公會人數與滿員狀態，滿員按鈕仍可點擊查看提示', () => {
  const results = ui.slice(ui.indexOf('function renderFindResultsMarkup'), ui.indexOf('function renderFindOverlay'));
  assert.match(results, /memberCount \\+ ' \\/ 4 人/);
  assert.match(results, /memberCount \+ ' \/ 4 人'/);
  assert.match(results, /該公會已滿人/);
  assert.match(results, /data-guild-apply/);
  assert.doesNotMatch(results, /disabled/);
});

test('前端先檢查搜尋結果人數，並處理伺服器端滿員競態錯誤', () => {
  const apply = ui.slice(ui.indexOf('if (button.dataset.guildApply)'), ui.indexOf('if (button.dataset.guildReview)'));
  assert.match(apply, /targetGuild = searchResults\.find/);
  assert.match(apply, /Number\(targetGuild\?\.member_count\) >= 4/);
  assert.match(apply, /isGuildFullError\(error\)/);
  assert.match(apply, /toast\('該公會已滿人'\)/);
  assert.match(ui, /guild_member_limit_reached/);
});
