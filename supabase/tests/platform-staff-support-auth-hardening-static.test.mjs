import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const migration = readFileSync('supabase/migrations/20261230235940_harden_platform_staff_authorization.sql', 'utf8');
const lower = migration.toLowerCase();

assert.match(lower, /create or replace function public\.admin_set_platform_staff\(/);
assert.equal((migration.match(/set search_path = ''/g) || []).length, 1, 'staff mutation SECURITY DEFINER routine must use an empty search_path');
assert.doesNotMatch(lower, /lower\(u\.email\)\s*=/, 'owner lookup must not depend on a mutable email address');
assert.doesNotMatch(lower, /mohamed01111881242@gmail\.com/, 'no hard-coded owner email may remain');
assert.match(lower, /revoke all on function public\.admin_set_platform_staff\(uuid, text\[\], boolean\) from public, anon/);
assert.match(lower, /grant execute on function public\.admin_set_platform_staff\(uuid, text\[\], boolean\) to authenticated/);
assert.match(lower, /public\.platform_admin_audit_log/);
assert.match(lower, /private\.is_platform_admin\(\)/);

const rosterMigration = readFileSync('supabase/migrations/20261230235930_scope_support_roster_and_case_context.sql', 'utf8').toLowerCase();
assert.match(rosterMigration, /create or replace function public\.support_list_agents\(\)/);
assert.match(rosterMigration, /caller\.support_departments\s*&&\s*s\.support_departments/);
assert.match(rosterMigration, /private\.is_support_agent_for_department\(auth\.uid\(\),v_case\.department\)/);
assert.doesNotMatch(rosterMigration, /lower\(u\.email\)\s*=|mohamed01111881242@gmail\.com/);

const regression = readFileSync('supabase/tests/platform-staff-support-auth-hardening-checks.sql', 'utf8').toLowerCase();
assert.match(regression, /email-bound owner predicate/);
assert.match(regression, /empty search_path/);
assert.match(regression, /has_function_privilege/);

console.log('Platform staff/support authorization hardening static contract: PASS');

// Keep runtime catalog assertions aligned with PostgreSQL's empty search_path representation.
assert.match(regression, /search_path=""/);

const adminHtml = readFileSync('admin.html', 'utf8');
assert.match(adminHtml, /value="support\.read"/, 'admin staff UI must expose support.read');
assert.match(adminHtml, /value="support\.manage"/, 'admin staff UI must expose support.manage');
assert.match(adminHtml, /نطاق أقسامه/, 'admin staff UI must explain server-enforced support department scope');
assert.doesNotMatch(adminHtml, /الدعم والسلامة معطلة مؤقتًا/, 'support permissions must no longer be hidden from platform staff UI');

console.log('Platform admin delegated support UI contract: PASS');
