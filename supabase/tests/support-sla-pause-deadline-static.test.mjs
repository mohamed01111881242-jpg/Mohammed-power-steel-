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

const queueMigration = readFileSync(
  'supabase/migrations/20261230220000_support_queue_sla_status_rpc.sql',
  'utf8'
);
assert.ok(
  queueMigration.indexOf('drop function if exists public.support_get_queue_sla_status()')
    < queueMigration.indexOf('create function public.support_get_queue_sla_status()'),
  'SLA queue RPC must be dropped before changing its TABLE return row type'
);

const pauseMigration = readFileSync(
  'supabase/migrations/20261230230000_pause_resume_support_case_sla.sql',
  'utf8'
);
assert.match(pauseMigration,
  /add column if not exists sla_total_paused_seconds bigint not null default 0/i,
  'cumulative paused-time column must exist before its audit trigger references it');
assert.ok(
  pauseMigration.indexOf('add column if not exists sla_total_paused_seconds')
    < pauseMigration.indexOf('create trigger support_case_sla_state_audit'),
  'paused-time column must be added before the audit trigger is created'
);

console.log('Support SLA pause/resume deadline and migration-order safeguards OK.');
