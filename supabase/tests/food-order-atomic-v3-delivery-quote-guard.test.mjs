import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const sql = readFileSync(new URL("../proposals/food-order-atomic-v3-delivery-quote-proposal-2026-12-27.sql", import.meta.url), "utf8");
const checkout = readFileSync(new URL("../../restaurant-checkout.html", import.meta.url), "utf8");

assert.match(sql, /create or replace function public\.create_food_order_atomic_v3/);
assert.match(sql, /p_delivery_quote_id uuid/);
assert.match(sql, /customer_user_id is distinct from v_actor/);
assert.match(sql, /restaurant_organization_id is distinct from p_restaurant_organization_id/);
assert.match(sql, /dropoff_latitude is distinct from p_dropoff_latitude/);
assert.match(sql, /dropoff_longitude is distinct from p_dropoff_longitude/);
assert.match(sql, /expires_at<=now\(\)/);
assert.match(sql, /consumed_by_request_id is not null/);
assert.match(sql, /location_version is distinct from v_quote.pickup_location_version/);
assert.match(sql, /policy_version is distinct from v_quote\.policy_version/);
assert.match(sql, /for update/);
assert.match(sql, /for share/);
assert.match(sql, /get diagnostics v_quote_rows = row_count/);
assert.match(sql, /quote_id uuid not null unique/);
assert.match(sql, /restaurant_order_delivery_fee_snapshots/);
assert.match(sql, /revoke all on function public\.create_food_order_atomic_v2[\s\S]*from public,anon,authenticated/);
assert.match(checkout, /ATOMIC_FOOD_ORDER_RELEASE_ENABLED=false/);
assert.match(checkout, /create_food_order_atomic_v3/);
assert.match(checkout, /p_delivery_quote_id:deliveryQuote\\.quote_id/);
assert.match(checkout, /ATOMIC_FOOD_ORDER_RELEASE_ENABLED=false/);
console.log("Atomic v3 trusted quote guard passed; checkout calls the quote-bound RPC but remains fail-closed behind the release flag.");
