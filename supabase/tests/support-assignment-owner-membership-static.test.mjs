import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const files = [
  'supabase/migrations/20261230153000_revalidate_support_agent_permissions.sql',
  'supabase/migrations/20261230160000_enforce_support_department_scope.sql',
];

for (const file of files) {
  const sql = readFileSync(file, 'utf8');
  assert.match(sql, /from\\s+public\\.platform_admins\\s+a/i,
    `${file}: platform-owner assignment must use the authoritative platform_admins membership`);
  assert.doesNotMatch(sql, /mohamed01111881242@gmail\\.com/i,
    `${file}: authorization must not depend on a hard-coded owner email`);
}

console.log('Support assignment owner-membership safeguards OK.');
