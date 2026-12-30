import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const staffPath = 'supabase/migrations/20261230140000_enable_delegated_support_staff_permissions.sql';
const auditPath = 'supabase/migrations/20261230170000_make_platform_admin_audit_log_append_only.sql';
const staffSql = readFileSync(staffPath, 'utf8');
const auditSql = readFileSync(auditPath, 'utf8');

const assignmentStart = staffSql.indexOf('create or replace function public.admin_set_platform_staff');
assert.notEqual(assignmentStart, -1, 'guarded staff assignment RPC must exist');
const assignmentEnd = staffSql.indexOf('$function$;', assignmentStart);
assert.notEqual(assignmentEnd, -1, 'staff assignment RPC must be complete');
const assignment = staffSql.slice(assignmentStart, assignmentEnd);

assert.match(assignment, /private\.is_platform_admin\(\)/i,
  'only the platform owner may assign staff permissions');
assert.match(assignment, /platform_admins[\s\S]{0,160}p_user_id/i,
  'the platform owner must not be managed as delegated staff');
assert.match(assignment, /v_allowed[\s\S]{0,180}support\.read[\s\S]{0,100}support\.manage/i,
  'the assignment RPC must keep its explicit support-only permission allowlist');
assert.match(assignment, /not\s*\(\s*v_permissions\s*<@\s*v_allowed\s*\)/i,
  'unsupported legacy permissions must be rejected on new assignments');
assert.match(assignment, /platform_admin_audit_log/i,
  'staff permission changes must be audited');

assert.match(auditSql, /revoke all on table public\.platform_admin_audit_log from public, anon, authenticated/i,
  'direct client writes to the platform audit log must be revoked');
assert.match(auditSql, /grant select on table public\.platform_admin_audit_log to authenticated/i,
  'authenticated clients may read the audit log only');
assert.match(auditSql, /before update or delete on public\.platform_admin_audit_log/i,
  'audit rows must reject updates and deletes');
assert.match(auditSql, /before truncate on public\.platform_admin_audit_log/i,
  'audit log truncation must be rejected');


const directoryPath = 'supabase/migrations/20261230234000_restrict_platform_user_directory_to_owner.sql';
const directorySql = readFileSync(directoryPath, 'utf8');
const directoryStart = directorySql.toLowerCase().indexOf('create or replace function public.admin_list_platform_users');
assert.notEqual(directoryStart, -1, 'owner-only platform user directory RPC must exist');
const directoryEnd = directorySql.indexOf('$function$;', directoryStart);
assert.notEqual(directoryEnd, -1, 'platform user directory RPC must be complete');
const directory = directorySql.slice(directoryStart, directoryEnd);
assert.ok(directory.includes('private.is_platform_admin()'),
  'platform user directory must require platform owner membership');
assert.ok(!directory.includes("has_platform_permission('users.read')"),
  'legacy users.read must not grant access to the platform-wide user directory');
assert.ok(directory.includes("using errcode='42501'"),
  'unauthorized directory access must fail with insufficient privilege');


const courierAdminPath = 'supabase/migrations/20261230235000_restrict_courier_shift_admin_rpcs_to_owner.sql';
const courierAdminSql = readFileSync(courierAdminPath, 'utf8');
for (const functionName of [
  'admin_review_courier_shift_request',
  'admin_list_courier_shift_requests',
]) {
  const functionStart = courierAdminSql.toLowerCase().indexOf(`create or replace function private.${functionName}`);
  assert.notEqual(functionStart, -1, `owner-only ${functionName} implementation must exist`);
  const functionEnd = courierAdminSql.indexOf('$function$;', functionStart);
  assert.notEqual(functionEnd, -1, `${functionName} implementation must be complete`);
  const functionBody = courierAdminSql.slice(functionStart, functionEnd);
  assert.ok(functionBody.includes('private.is_platform_admin()'),
    `${functionName} must require platform owner membership`);
  assert.ok(!functionBody.includes('admin_check_platform_permission'),
    `legacy delegated permissions must not authorize ${functionName}`);
}

console.log('Delegated staff, append-only audit, owner-only user directory, and courier shift admin safeguards OK.');
