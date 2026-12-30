import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const migrationPath = 'supabase/migrations/20261230160000_enforce_support_department_scope.sql';
const sql = readFileSync(migrationPath, 'utf8');
const latestSlaPath = 'supabase/migrations/20261230233000_reapply_support_department_scope_to_sla_queue.sql';
const latestSlaSql = readFileSync(latestSlaPath, 'utf8');

function functionBody(name) {
  const start = sql.search(new RegExp('create\\s+or\\s+replace\\s+function\\s+public\\.' + name + '\\b', 'i'));
  assert.notEqual(start, -1, `${migrationPath}: expected function public.${name}`);
  const end = sql.indexOf('$function$;', start);
  assert.notEqual(end, -1, `${migrationPath}: unterminated function public.${name}`);
  return sql.slice(start, end);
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
  'support_get_queue_sla_status',
]) {
  const body = functionBody(name);
  assert.match(body, /private\.is_support_agent_for_department/i,
    `public.${name} must enforce current active department membership server-side`);
  assert.match(body, /support\.manage/i,
    `public.${name} must retain the explicit supervisor permission path`);
}

const slaStart = latestSlaSql.search(/create\\s+or\\s+replace\\s+function\\s+public\\.support_get_queue_sla_status\\b/i);
assert.notEqual(slaStart, -1, 'latest SLA queue migration must recreate the RPC');
const latestSlaBody = latestSlaSql.slice(slaStart, latestSlaSql.indexOf('$function$;', slaStart));
assert.match(latestSlaBody, /private\\.is_support_agent_for_department\\(auth\\.uid\\(\\),c\\.department\\)/i,
  'latest SLA queue RPC definition must enforce current department membership');

const transfer = functionBody('support_transfer_case');
assert.match(transfer, /is_support_agent_for_department\(p_new_assignee,v_department\)/i,
  'transfer targets must be active support agents in the ticket department');

console.log('Support department-scope regression safeguards OK.');
