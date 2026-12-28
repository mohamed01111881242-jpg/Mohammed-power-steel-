import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

// The existing platform_courier path is the established Maaref restaurant-direct
// courier lane. Do not repurpose it as the new Marsoul independent-courier product.
const courierUi = readFileSync('courier.html', 'utf8');
const restaurantUi = readFileSync('restaurant.html', 'utf8');
const restaurantReady = readFileSync(
  'supabase/migrations/20261228310000_repair_restaurant_ready_delivery_handoff.sql', 'utf8'
);
const restaurantTracking = readFileSync(
  'supabase/migrations/20261216120625_customer_food_order_delivery_tracking.sql', 'utf8'
);
const companyDispatch = readFileSync(
  'supabase/migrations/20261201210000_delivery_courier_dispatch.sql', 'utf8'
);
const platformDispatch = readFileSync(
  'supabase/tests/fixtures/main-replay-bootstrap/20261203232105_add_platform_free_courier_dispatch.sql', 'utf8'
);

// Restaurant-direct courier entry remains tied to the restaurant food-order lifecycle.
assert.match(courierUi, /register_platform_courier/);
assert.match(courierUi, /dispatch_waiting_restaurant_food_orders/);
assert.match(courierUi, /get_my_platform_courier_profile/);
assert.match(courierUi, /التسجيل كمندوب معارف مباشر/);
assert.match(courierUi, /مندوب معارف مباشر/);
assert.doesNotMatch(courierUi, /التسجيل كمندوب حر|مندوب حر من معارف/,
  'the restaurant-direct Maaref courier must not be presented under the new Marsoul free-courier label');
assert.match(restaurantUi, /create_restaurant_food_order_delivery_request/);
assert.match(restaurantUi, /get_restaurant_food_order_delivery_status/);

// The restaurant-ready RPC creates/reuses a child delivery request and snapshots
// pickup, customer handoff, and route data without turning the food order itself
// into a generic Marsoul request.
assert.match(restaurantReady, /request_type\s*=\s*'food_order'/i);
assert.match(restaurantReady, /request_type,\s*title,\s*details,\s*city,\s*status,\s*is_public,\s*parent_request_id/i);
assert.match(restaurantReady, /'delivery'[\s\S]{0,500}v_order\.id/i);
assert.match(restaurantReady, /public\.restaurant_external_delivery_dispatch/i);

// Customer progress reads platform/direct assignments and company assignments
// through separate relations; keep both branches explicit.
assert.match(restaurantTracking, /public\.platform_delivery_assignments/i);
assert.match(restaurantTracking, /public\.delivery_courier_assignments/i);
assert.match(companyDispatch, /create table if not exists public\.delivery_courier_assignments/i);
assert.match(platformDispatch, /create table if not exists public\.platform_delivery_assignments/i);

// Company-affiliated dispatch and platform/direct dispatch have separate assignment
// tables and distinct server-side status RPCs.
assert.match(companyDispatch, /public\.update_delivery_assignment_status/i);
assert.match(platformDispatch, /public\.update_platform_delivery_status/i);
assert.match(platformDispatch, /'restaurant_lane'/i,
  'restaurant requests already routed to delivery-company partners must not be re-dispatched through the platform lane');

// This is a boundary regression guard, not a claim that Marsoul is implemented.
// Marsoul must receive its own service/assignment identities rather than aliasing
// platform_courier_profiles or delivery_courier_assignments.
console.log('Restaurant-direct courier boundary checks passed; company assignments remain separate. Marsoul implementation remains a distinct delivery workstream.');
