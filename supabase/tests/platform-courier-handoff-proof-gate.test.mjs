import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const guard = readFileSync(
  'supabase/migrations/20261229120000_require_platform_handoff_proof_before_delivery.sql',
  'utf8'
);
const handoff = readFileSync(
  'supabase/migrations/20261206010000_courier_private_handoff_proofs.sql',
  'utf8'
);
const baseline = readFileSync(
  'supabase/tests/fixtures/main-replay-bootstrap/20261203232105_add_platform_free_courier_dispatch.sql',
  'utf8'
);

// The older platform status RPC allows a direct delivered transition. The new
// table-level trigger must protect that route as well as any future RPC.
assert.match(baseline, /v_a\.status='heading_to_customer' and p_next_status='delivered'/i);
assert.match(guard, /before update of status on public\.platform_delivery_assignments/i);
assert.match(guard, /new\.status = 'delivered' and old\.status is distinct from new\.status/i);

// A valid completion requires the proof to belong to this exact assignment,
// delivery, and courier, and to include both private evidence fields.
assert.match(guard, /p\.assignment_source = 'platform'/i);
assert.match(guard, /p\.assignment_id = new\.id/i);
assert.match(guard, /p\.delivery_request_id = new\.delivery_request_id/i);
assert.match(guard, /p\.courier_user_id = new\.courier_user_id/i);
assert.match(guard, /p\.proof_photo_url is not null/i);
assert.match(guard, /p\.signature_text is not null/i);

// The customer code must be consumed for the same assignment before delivery.
assert.match(guard, /c\.used_at is not null/i);
assert.match(guard, /c\.assignment_id = new\.id/i);

// Existing handoff RPC inserts the proof, consumes the code, then updates the
// assignment. This order lets the guard and handoff execute atomically.
const proofInsert = handoff.indexOf('insert into public.delivery_handoff_proofs(');
const codeConsume = handoff.indexOf('update public.delivery_handoff_codes set used_at=now()');
const assignmentComplete = handoff.indexOf("update public.platform_delivery_assignments set status='delivered'");
assert.ok(proofInsert >= 0 && codeConsume > proofInsert && assignmentComplete > codeConsume,
  'handoff must persist proof and consume the one-time code before marking delivered');

// The guard must not create earnings or modify wallet balances.
assert.doesNotMatch(guard, /platform_courier_wallet_ledger|courier_wallet_ledger/i);

console.log('Platform courier handoff gate static regression passed.');
