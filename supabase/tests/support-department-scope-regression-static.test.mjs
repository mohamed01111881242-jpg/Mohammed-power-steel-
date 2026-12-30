import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const migrationPath = 'supabase/migrations/20261230160000_enforce_support_department_scope.sql';
const sql = readFileSync(migrationPath, 'utf8');
const latestSlaPath = 'supabase/migrations/20261230233000_reapply_support_department_scope_to_sla_queue.sql';
const latestSlaSql = readFileSync(latestSlaPath, 'utf8');

function functionBody(source, path, name) {
  const start = source.search(new RegExp('create\\s+or\\s+replace\\s+function\\s+public\\.' + name + '\\b', 'i'));
  assert.notEqual(start, -1, `${path}: expected function public.${name}`);
  const end = source.indexOf('$function$;', start);
  assert.notEqual(end, -1, `${path}: unterminated function public.${name}`);
  return source.slice(start, end);
}

const helperStart = sql.indexOf('create or replace function private.is_support_agent_for_department');
const helperEnd = sql.indexOf('$function$;', helperStart);
assert.notEqual(helperStart, -1, 'department authorization helper must exist');
assert.notEqual(helperEnd, -1, 'department authorization helper must be complete');
const helper = sql.slice(helperStart, helperEnd);
assert.match(helper, /s\.is_active/i, 'inactive staff must lose support access');
assert.match(helper, /support\.read/i, 'support access requires support.read');
assert.match(helper, /support_departments/i, 'support access must be department scoped');
assert.match(helper, /array\['all'\]/i, 'explicit all-departments scope must be supported');
assert.match(helper, /array\['general'\]/i, 'general department scope must be supported');

for (const name of [
  'support_list_queue',
  'support_get_case_messages',
  'support_get_assignment_history',
  'support_transfer_case',
  'support_reply_case',
]) {
  const body = functionBody(sql, migrationPath, name);
  assert.match(body, /private\.is_support_agent_for_department/i,
    `public.${name} must enforce current active department membership server-side`);
  assert.match(body, /support\.manage/i,
    `public.${name} must retain the explicit supervisor permission path`);
}

const latestSlaBody = functionBody(latestSlaSql, latestSlaPath, 'support_get_queue_sla_status');
assert.match(latestSlaBody, /private\.is_support_agent_for_department\(auth\.uid\(\),\s*c\.department\)/i,
  'latest SLA queue RPC must enforce current active department membership');
assert.match(latestSlaBody, /support\.manage/i,
  'latest SLA queue RPC must retain the explicit supervisor permission path');

const transfer = functionBody(sql, migrationPath, 'support_transfer_case');
assert.match(transfer, /is_support_agent_for_department\(p_new_assignee,v_department\)/i,
  'transfer targets must be active support agents in the ticket department');
assert.match(transfer, /elsif v_manager[\s\S]*?cardinality\(s\.support_departments\)=1[\s\S]*?support_departments\[1\]/i,
  'supervisors may hand off only to an active agent with one explicit target department');
assert.match(transfer, /department=coalesce\(v_target_department,v_department\)/i,
  'cross-department supervisor handoff must move the case department with its assignment');

console.log('Support department-scope regression safeguards OK.');


const rosterContextPath = 'supabase/migrations/20261230235930_scope_support_roster_and_case_context.sql';
const rosterContextSql = readFileSync(rosterContextPath, 'utf8');
const roster = functionBody(rosterContextSql, rosterContextPath, 'support_list_agents');

assert.match(roster, /'support\.manage'=any\(s\.permissions\)/i,
  'delegated support supervisors must retain their supervisor roster label');

assert.match(roster, /v_manager/i, 'support roster must distinguish supervisors from agents');
assert.match(roster, /caller\.support_departments\s*&&\s*s\.support_departments/i,
  'ordinary agents must only see roster members with overlapping departments');
assert.match(roster, /'all'=any\(caller\.support_departments\)/i,
  'all-department agents must retain full roster visibility');
assert.match(roster, /'general'=any\(caller\.support_departments\)/i,
  'general support agents must retain the configured cross-department visibility');
assert.match(roster, /where v_manager/i,
  'platform owner/supervisor roster entry must not be exposed to ordinary agents');
assert.match(roster, /not exists\s*\(\s*select 1 from public\.platform_admins owner_row/i,
  'platform owners already listed as staff must not appear twice in the roster');
assert.doesNotMatch(roster, /lower\(u\.email\)\s*=|mohamed01111881242@gmail\.com/i,
  'owner identity must not depend on a hard-coded email');

const caseContext = functionBody(rosterContextSql, rosterContextPath, 'support_get_case_context');
assert.match(caseContext, /private\.is_support_agent_for_department\(auth\.uid\(\),v_case\.department\)/i,
  'related case context must re-check the assigned agent current department and active status');
assert.match(caseContext, /v_case\.requester_user_id/i,
  'the requester must retain access to their own related case context');
assert.match(caseContext, /v_manager/i,
  'support supervisors must retain access to related case context');
assert.match(caseContext, /Support case not found or access denied/i,
  'missing and unauthorized case IDs must use the same response to prevent case enumeration');
assert.equal((caseContext.match(/Support case not found or access denied/gi) || []).length, 2,
  'both missing-case and unauthorized-case branches must use the same response');

const transferRuntimePath = 'supabase/tests/support-transfer-rpc-runtime.test.sql';
const transferRuntime = readFileSync(transferRuntimePath, 'utf8');
assert.doesNotMatch(transferRuntime,/^do \$ declare/m,
  'runtime SQL DO blocks must use a complete dollar quote delimiter');
assert.equal((transferRuntime.match(/\bdo \$\$/g) || []).length, 5,
  'runtime SQL harness must retain all five DO behavior blocks');
assert.doesNotMatch(transferRuntime, /^end \$;$/m,
  'runtime SQL DO blocks must close with the complete dollar quote delimiter');

console.log('Support roster and related case-context scope safeguards OK.');
