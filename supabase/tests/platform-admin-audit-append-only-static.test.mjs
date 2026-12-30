import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const audit = readFileSync(
  'supabase/migrations/20261230170000_make_platform_admin_audit_log_append_only.sql',
  'utf8'
);
const assignment = readFileSync(
  'supabase/migrations/20261230180000_audit_support_case_assignment_changes.sql',
  'utf8'
);

assert.match(audit, /revoke\s+all\s+on\s+table\s+public\.platform_admin_audit_log\s+from\s+public,\s*anon,\s*authenticated/i,
  'direct API roles must not write to the platform audit log');
assert.match(audit, /grant\s+select\s+on\s+table\s+public\.platform_admin_audit_log\s+to\s+authenticated/i,
  'authenticated users may only receive the intended read grant');
assert.match(audit, /before\s+update\s+or\s+delete\s+on\s+public\.platform_admin_audit_log/i,
  'row updates and deletes must be rejected');
assert.match(audit, /before\s+truncate\s+on\s+public\.platform_admin_audit_log/i,
  'table truncation must be rejected');
assert.match(audit, /security\s+definer[\s\S]*?set\s+search_path\s*=\s*''/i,
  'the mutation guard must use a fixed empty search path');
assert.match(assignment, /after\s+insert\s+on\s+public\.support_case_assignment_history/i,
  'support assignment history must be mirrored into the platform audit trail');
assert.match(assignment, /insert\s+into\s+public\.platform_admin_audit_log/i,
  'assignment audit events must be written to the platform audit log');

console.log('Platform audit append-only and assignment mirror static safeguards OK.');
