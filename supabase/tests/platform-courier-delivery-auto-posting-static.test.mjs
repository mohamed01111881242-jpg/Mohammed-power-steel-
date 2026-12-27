import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const sql = readFileSync(new URL("../proposals/platform-courier-delivery-auto-posting-proposal.sql", import.meta.url), "utf8");
const lower = sql.toLowerCase();

for (const token of [
  "after update of status on public.platform_delivery_assignments",
  "new.status='delivered'",
  "private.post_platform_courier_delivery_entitlement",
  "public.platform_courier_delivery_financial_postings",
  "public.platform_courier_wallet_ledger",
  "source_assignment_id",
  "idempotency_key",
  "on conflict(assignment_id) do nothing",
  "v_maaref_piasters := round(v_gross_piasters * 0.15)",
  "v_courier_piasters := v_gross_piasters - v_maaref_piasters",
  "'completion-bonus'",
  "4.00",
  "blocked_missing_quote",
  "enable row level security",
  "revoke all on public.platform_courier_delivery_financial_postings from public,anon,authenticated",
]) {
  assert.ok(lower.includes(token.toLowerCase()), `Missing automatic posting safeguard: ${token}`);
}

assert.match(sql, /unique index if not exists platform_courier_wallet_ledger_idempotency_uidx/i);
assert.match(sql, /on conflict\(idempotency_key\) where idempotency_key is not null do nothing/i);
assert.doesNotMatch(sql, /public\.delivery_courier_assignments/i,
  "The platform-courier proposal must not alter the legacy company-courier settlement lane.");
assert.doesNotMatch(sql, /platform_courier_remittance_obligations/i,
  "Cash remittance debt must not be fabricated without an authoritative payment/collection snapshot.");

console.log("Platform courier delivery auto-posting static contract passed.");
