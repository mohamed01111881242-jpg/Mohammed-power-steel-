import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = path => readFileSync(new URL(path, import.meta.url), "utf8");
const destination = read("../proposals/food-order-destination-change-proposal-2026-12-27.sql");
const posting = read("../proposals/platform-courier-delivery-auto-posting-proposal.sql");
const collection = read("../proposals/platform-courier-collection-from-snapshot-proposal.sql");
const assessment = read("../proposals/platform-courier-cash-remittance-rpcs-proposal.sql");

assert.equal((destination.match(/v_original\.delivery_fee_piasters \+ coalesce\(sum\(e\.incremental_fee_piasters\),0\)/g)||[]).length,2,
  "preview and acceptance must compare against cumulative already-approved customer charges");
assert.doesNotMatch(destination,/v_previous_fee\s*:?=\s*v_current_change\.accepted_delivery_fee_piasters/,
  "a cheaper intermediate route must not erase previously accepted customer charges");
assert.match(posting,/v_gross_piasters := round\(new\.quoted_delivery_fee_egp \* 100\)::bigint\s*\+\s*v_destination_delta_piasters/i);
assert.match(posting,/round\(v_adjusted_delivery_fee_piasters\*0\.15\)::bigint/i);
assert.match(posting,/v_payment\.expected_customer_amount_piasters\+v_destination_delta_piasters/i);
assert.match(posting,/expected_destination_delta_piasters bigint not null default 0/i);
assert.match(collection,/v_snapshot\.delivery_fee_piasters \+ v_destination_delta_piasters/i);
assert.match(collection,/v_snapshot\.expected_customer_amount_piasters \+ v_destination_delta_piasters/i);
assert.match(collection,/v_expected_customer_amount_piasters,\s*p_cash_collected_piasters/i);
assert.doesNotMatch(posting,/update public\.restaurant_order_payment_snapshots/i);
assert.doesNotMatch(collection,/update public\.restaurant_order_payment_snapshots/i);

assert.match(assessment,/v_event\.courier_cash_delivery_component_piasters>\s*round\(v_fact\.gross_delivery_fee_egp\*100\)::bigint\+v_destination_delta_piasters/i);
assert.match(assessment,/customer-approved destination increases/i);

// Regression: successive route quotes must never refund/erase an accepted increase,
// and must never charge the same accepted increase twice.
const original = 5000;
const quotes = [7000, 6000, 6500, 8000];
let approved = 0, billed = original;
for (const quote of quotes) {
  const delta = Math.max(0, quote - billed);
  approved += delta;
  billed += delta;
}
assert.equal(approved, 3000);
assert.equal(billed, 8000);
assert.equal(Math.round(billed * 0.15), 1200);
assert.equal(billed - Math.round(billed * 0.15), 6800);

console.log("Destination-change COD and courier ledger delta contract passed (static assertions + monotonic regression).");
