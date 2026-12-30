import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const migration = readFileSync(
  'supabase/migrations/20261230234000_preserve_new_support_sla_deadline_when_pausing.sql',
  'utf8'
);

assert.match(migration,
  /when\s+new\.sla_due_at\s+is\s+null[\s\S]*?extract\(epoch\s+from\s*\(new\.sla_due_at\s*-\s*now\(\)\)\)/i,
  'entering a waiting state must preserve the newly assigned SLA deadline');
assert.doesNotMatch(migration,
  /when\s+old\.sla_due_at\s+is\s+null[\s\S]*?extract\(epoch\s+from\s*\(old\.sla_due_at\s*-\s*now\(\)\)\)/i,
  'pause logic must not capture the stale pre-update deadline');
assert.match(migration,
  /old\.sla_remaining_seconds[\s\S]*?make_interval\(secs=>old\.sla_remaining_seconds\)/i,
  'resuming a waiting case must restore its exact remaining SLA duration');
assert.match(migration,
  /new\.sla_total_paused_seconds\s*:=\s*coalesce\(old\.sla_total_paused_seconds,0\)\s*\+\s*v_pause_seconds/i,
  'resuming must preserve cumulative paused-time analytics');

console.log('Support SLA pause/resume deadline regression safeguards OK.');
