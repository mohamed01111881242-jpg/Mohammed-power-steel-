import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const proposal = readFileSync(new URL("../proposals/platform-courier-completion-snapshot-proposal.sql", import.meta.url), "utf8");
const testSql = readFileSync(new URL("./platform-courier-completion-snapshot.sql", import.meta.url), "utf8");
const lower = proposal.toLowerCase();

for (const token of [
  "public.platform_delivery_assignments",
  "public.delivery_route_quotes",
  "public.platform_courier_delivery_completion_facts",
  "private.snapshot_platform_courier_route_quote",
  "private.capture_platform_courier_delivery_completion",
  "before insert on public.platform_delivery_assignments",
  "after update of status on public.platform_delivery_assignments",
  "new.status='delivered'",
  "on conflict do nothing",
  "enable row level security",
  "revoke all on public.platform_courier_delivery_completion_facts from public,anon,authenticated",
  "before update or delete on public.platform_courier_delivery_completion_facts",
]) assert.ok(lower.includes(token.toLowerCase()), `Missing completion snapshot safeguard: ${token}`);

assert.match(proposal, /route_quote_valid_at_assignment/);
assert.match(proposal, /quote_expired_at_assignment/);
assert.match(proposal, /missing_route_quote/);
assert.match(proposal, /awaiting_financial_ledger_validation/);
assert.doesNotMatch(proposal, /insert into public\.platform_courier_wallet_ledger/i,
  "The proposal must not credit the courier wallet before compensation policy approval");
assert.doesNotMatch(proposal, /create or replace function public\.update_platform_delivery_status/i,
  "Do not replace the existing handoff/status RPC");

const deliveryTransition = testSql.indexOf("set status='delivered',delivered_at=now()");
const completionAssertion = testSql.indexOf("select snapshot_status,gross_delivery_fee_egp,road_distance_km");
assert.ok(deliveryTransition >= 0 && completionAssertion > deliveryTransition,
  "Completion facts must be asserted only after the assignment enters delivered status");

for (const token of [
  "awaiting_financial_ledger_validation",
  "missing_route_quote",
  "quote_expired_at_assignment",
  "exactly one completion fact",
  "platform_courier_wallet_ledger",
  "immutab",
  "rollback",
]) assert.ok(testSql.toLowerCase().includes(token.toLowerCase()), `Missing disposable regression case: ${token}`);

console.log("Platform courier completion snapshot static contract passed.");
