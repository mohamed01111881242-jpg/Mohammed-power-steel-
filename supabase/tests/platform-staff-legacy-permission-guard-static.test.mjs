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

console.log('Delegated staff permission and append-only audit safeguards OK.');
