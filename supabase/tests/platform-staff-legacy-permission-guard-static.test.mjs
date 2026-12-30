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


const directoryPath = 'supabase/migrations/20261230234100_restrict_platform_user_directory_to_owner.sql';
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


const ownerGuardCases = [
  ['supabase/migrations/20261203010000_admin_organization_moderation_and_audit.sql', 'admin_set_organization_moderation'],
  ['supabase/migrations/20261201270000_delivery_finance_ledger_review.sql', 'review_platform_delivery_fee'],
  ['supabase/migrations/20261201270000_delivery_finance_ledger_review.sql', 'list_pending_platform_delivery_fees'],
  ['supabase/migrations/20261206002125_admin_courier_automatic_performance_scoring.sql', 'admin_get_courier_performance_score'],
  ['supabase/migrations/20261206002207_admin_courier_live_operations_map.sql', 'admin_list_courier_live_map_points'],
  ['supabase/migrations/20261206002303_admin_courier_repeated_delay_and_rejection_alerts.sql', 'admin_list_courier_reliability_alerts'],
  ['supabase/migrations/20261204114500_admin_courier_control_center_tracking.sql', 'admin_get_courier_control_detail'],
];
for (const [sourcePath, functionName] of ownerGuardCases) {
  const source = readFileSync(sourcePath, 'utf8');
  const start = source.toLowerCase().indexOf(`create or replace function public.${functionName}`);
  assert.notEqual(start, -1, `expected owner-guarded RPC ${functionName} must exist`);
  const nextFunction = source.toLowerCase().indexOf('create or replace function ', start + 1);
  const body = source.slice(start, nextFunction === -1 ? source.length : nextFunction);
  assert.ok(body.includes('private.is_platform_admin()'),
    `${functionName} must remain restricted to platform owner membership`);
  assert.ok(!body.includes('admin_check_platform_permission'),
    `${functionName} must not become accessible through legacy staff permission keys`);
}


const reportSql = readFileSync('supabase/migrations/20261202072000_maaref_courier_reports.sql', 'utf8');
const reportStart = reportSql.toLowerCase().indexOf('create or replace function public.get_maaref_dashboard_report');
assert.notEqual(reportStart, -1, 'role-scoped dashboard report RPC must exist');
const reportBody = reportSql.slice(reportStart);
assert.ok(reportBody.includes('private.is_platform_admin()'),
  'platform report scope must explicitly check platform owner membership');
assert.ok(reportBody.includes('private.is_org_member(p_organization_id)'),
  'organization report scope must explicitly check organization membership');
assert.ok(!reportBody.includes('admin_check_platform_permission'),
  'dashboard report must not consume legacy platform staff permission keys');

const schedulePath = 'supabase/migrations/20261230236000_restrict_courier_schedule_visibility_to_owner.sql';
const scheduleSql = readFileSync(schedulePath, 'utf8');
for (const functionName of [
  'is_courier_scheduled_now',
  'is_platform_courier_scheduled_now',
]) {
  const functionStart = scheduleSql.toLowerCase().indexOf(`create or replace function public.${functionName}`);
  assert.notEqual(functionStart, -1, `owner-guarded ${functionName} implementation must exist`);
  const functionEnd = scheduleSql.indexOf('$function$;', functionStart);
  assert.notEqual(functionEnd, -1, `${functionName} implementation must be complete`);
  const functionBody = scheduleSql.slice(functionStart, functionEnd);
  assert.ok(functionBody.includes('private.is_platform_admin()'),
    `${functionName} global override must require platform owner membership`);
  assert.ok(!functionBody.includes("admin_check_platform_permission('delivery.manage')"),
    `legacy delivery.manage must not grant global schedule visibility through ${functionName}`);
}

const edgeFunctionPaths = [
  'supabase/functions/ai-negotiator/index.ts',
  'supabase/functions/delivery-route-quote/index.ts',
  'supabase/functions/maaref-notification-dispatcher/index.ts',
  'supabase/functions/platform-assistant/index.ts',
  'supabase/functions/qafla-ai-draft-reply/index.ts',
  'supabase/functions/qafla-ai-governor/index.ts',
  'supabase/functions/qafla-execute-approved-action/index.ts',
  'supabase/functions/qafla-inbox-webhook/index.ts',
  'supabase/functions/qafla-send-message/index.ts',
  'supabase/functions/whatsapp-webhook/index.ts',
];
for (const edgePath of edgeFunctionPaths) {
  const edgeSource = readFileSync(edgePath, 'utf8');
  assert.ok(!/admin_check_platform_permission|has_platform_permission\s*\(/i.test(edgeSource),
    `Edge Function ${edgePath} must not bypass platform RPC authorization using legacy staff permissions`);
}

console.log('Delegated staff, audit, user directory, finance, courier, report, and Edge Function legacy-permission guards OK.');
