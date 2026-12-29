import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

// Source-level safety audit for the existing Maaref free-courier delivery path.
// This is deliberately not a claim that courier earnings are currently posted.
const dispatch = readFileSync(
  'supabase/tests/fixtures/main-replay-bootstrap/20261203232105_add_platform_free_courier_dispatch.sql',
  'utf8'
);
const compensation = readFileSync(
  'supabase/migrations/20261229420000_platform_courier_compensation_policy_and_wallet_idempotency.sql',
  'utf8'
);

const rpcStart = dispatch.indexOf('create or replace function public.update_platform_delivery_status(');
assert.ok(rpcStart >= 0, 'canonical platform courier status RPC must exist');
const rpcEnd = dispatch.indexOf('\ncreate or replace function ', rpcStart + 20);
assert.ok(rpcEnd > rpcStart, 'status RPC must have a bounded definition');
const rpc = dispatch.slice(rpcStart, rpcEnd);

assert.match(rpc, /from public\.platform_delivery_assignments where id=p_assignment_id for update/i,
  'completion must lock the assigned delivery row');
assert.match(rpc, /v_a\.courier_user_id<>v_user/i,
  'only the assigned courier may advance the delivery');
assert.match(rpc, /v_a\.status='heading_to_customer' and p_next_status='delivered'/i,
  'delivery completion must remain the final legal transition');
assert.match(rpc, /delivered_at=case when p_next_status='delivered' then now\(\)/i,
  'completion timestamp must be server generated');
assert.match(rpc, /insert into public\.platform_delivery_events/i,
  'every accepted status transition must be audited');
assert.match(rpc, /private\.queue_maaref_notification/i,
  'completion must preserve the existing customer notification');
assert.doesNotMatch(rpc, /insert\s+into\s+public\.platform_courier_wallet_ledger/i,
  'do not add a non-idempotent wallet write to this RPC before an atomic ledger design exists');

const ledgerStart = dispatch.indexOf('create table if not exists public.platform_courier_wallet_ledger');
assert.ok(ledgerStart >= 0, 'canonical platform courier wallet ledger schema must exist');
const ledgerEnd = dispatch.indexOf('\n);', ledgerStart);
assert.ok(ledgerEnd > ledgerStart, 'wallet ledger table definition must be bounded');
const ledger = dispatch.slice(ledgerStart, ledgerEnd + 3);

assert.match(ledger, /delivery_request_id uuid references public\.service_requests/i,
  'ledger rows must retain their delivery reference');
assert.match(ledger, /entry_type text not null check/i,
  'ledger entry types must remain constrained');
assert.doesNotMatch(ledger, /unique\s*\([^)]*delivery_request_id/i,
  'current schema has no per-delivery unique guard: this remains an explicit blocker');
assert.doesNotMatch(ledger, /idempotency_key/i,
  'current schema has no ledger idempotency key: this remains an explicit blocker');

assert.match(compensation, /source_key text/i);
assert.match(compensation, /platform_courier_wallet_ledger_source_key_uidx/i);
assert.match(compensation, /after insert on public\.restaurant_order_collection_events/i,
  'wallet credit waits for confirmed collection of the full combined customer amount');
assert.match(compensation, /new\.amount_egp is distinct from v_snapshot\.customer_collection_total_egp/i);
assert.match(compensation, /on conflict\(source_key\) do nothing/i);
assert.match(compensation, /maaref_admin_activate_platform_courier_compensation_policy/i);
assert.match(compensation, /where is_active for share/i);
console.log('Courier delivery/wallet safety audit passed. Wallet posting is source-key idempotent and policy-backed.');
