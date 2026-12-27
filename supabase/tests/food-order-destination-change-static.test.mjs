import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const sql = readFileSync(new URL("../proposals/food-order-destination-change-proposal-2026-12-27.sql", import.meta.url), "utf8");
const lower = sql.toLowerCase();

for (const token of [
  "public.restaurant_order_destination_change_events",
  "unique(customer_user_id,idempotency_key)",
  "proposed_quote_id uuid not null unique",
  "before update or delete",
  "destination change events are append-only",
  "public.accept_my_food_order_destination_change",
  "auth.uid()",
  "for update",
  "public.restaurant_order_delivery_fee_snapshots",
  "public.restaurant_delivery_quotes",
  "v_increment := greatest(0,v_new_quote.delivery_fee_piasters-v_previous_fee)",
  "v_new_quote.expires_at<=now()",
  "v_new_quote.consumed_by_request_id is not null",
  "v_new_quote.customer_user_id is distinct from v_actor",
  "update public.delivery_handoff_details",
  "dropoff_latitude=v_new_quote.dropoff_latitude",
  "dropoff_longitude=v_new_quote.dropoff_longitude",
  "p_idempotency_key",
  "payload_hash",
  "grant execute on function public.accept_my_food_order_destination_change",
]) {
  assert.ok(lower.includes(token.toLowerCase()), `Missing destination-change safeguard: ${token}`);
}

assert.match(sql, /greatest\(0,\s*v_new_quote\.delivery_fee_piasters\s*-\s*v_previous_fee\)/i);
assert.match(sql, /if v_existing\.payload_hash is distinct from v_hash then/i);
assert.match(sql, /if v_rows<>1 then/i);
assert.match(sql, /lower\(coalesce\(v_request\.status,''\)\) in \('delivered','completed','cancelled','canceled'\)/i);
assert.doesNotMatch(sql, /update public\.restaurant_order_delivery_fee_snapshots/i,
  "The original immutable checkout quote snapshot must never be overwritten.");
assert.doesNotMatch(sql, /update public\.restaurant_order_payment_snapshots/i,
  "The original immutable payment snapshot must never be overwritten.");


for (const token of ["public.preview_my_food_order_destination_change","p_new_quote_id uuid","requires_customer_acceptance","proposed_distance_meters","incremental_fee_piasters","quote_expires_at","grant execute on function public.preview_my_food_order_destination_change","v_new_quote.pickup_latitude is distinct from v_previous_quote.pickup_latitude","v_new_quote.pickup_longitude is distinct from v_previous_quote.pickup_longitude"]) {
  assert.ok(lower.includes(token.toLowerCase()), `Missing customer quote-preview safeguard: ${token}`);
}
assert.match(sql, /create or replace function public\.preview_my_food_order_destination_change/i);
assert.match(sql, /perform a\.id[\s\S]*?for update of a/i);
assert.match(sql, /Delivery was completed before destination acceptance/i);
assert.ok(sql.indexOf("where customer_user_id=v_actor and idempotency_key=p_idempotency_key") < sql.indexOf("Destination can no longer be changed for this order"), "idempotent retries must replay before status guards");
assert.match(sql, /requires_customer_acceptance',true/i);
assert.match(sql, /greatest\(0,v_new_quote\.delivery_fee_piasters-v_previous_fee\)/i);

console.log("Customer-approved destination-change static contract passed.");
