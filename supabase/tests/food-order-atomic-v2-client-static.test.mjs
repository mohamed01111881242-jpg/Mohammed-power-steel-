import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const html = readFileSync('restaurant-checkout.html', 'utf8');

assert.match(html, /const ATOMIC_FOOD_ORDER_RELEASE_ENABLED=false/,
  'atomic checkout must remain fail-closed until production rollout approval');
assert.match(html, /db\.rpc\('create_food_order_atomic_v2'/,
  'checkout must use the single atomic RPC');
assert.match(html, /maaref_food_order_idempotency_key/,
  'checkout must persist an idempotency key across ambiguous retries');
assert.match(html, /sessionStorage\.setItem\('maaref_food_order_idempotency_key'/,
  'checkout must persist the idempotency key before the request');
assert.match(html, /sessionStorage\.removeItem\('maaref_food_order_idempotency_key'/,
  'checkout may clear the idempotency key only after success');
const rpc = html.indexOf("db.rpc('create_food_order_atomic_v2'");
const finalized = html.indexOf('orderFinalized=true', rpc);
const keyRemove = html.indexOf("sessionStorage.removeItem('maaref_food_order_idempotency_key')");
assert.ok(rpc >= 0 && finalized > rpc && keyRemove > finalized,
  'idempotency key must only be cleared after the atomic RPC returns a committed order');
const catchAt = html.indexOf('}catch(err){', finalized);
const finallyAt = html.indexOf('finally{submitting=false', catchAt);
assert.ok(catchAt > finalized && finallyAt > catchAt,
  'checkout error/finally handling must exist');
assert.doesNotMatch(html.slice(catchAt, finallyAt),
  /removeItem\('maaref_food_order_idempotency_key'\)/,
  'ambiguous failures must retain the same idempotency key for safe retry');
assert.match(html, /if\(!ATOMIC_FOOD_ORDER_RELEASE_ENABLED\)/,
  'submit handler must stop before any network write while the release flag is false');
assert.match(html, /إتمام الطلب متوقف مؤقتًا لحماية طلبك/,
  'customer must see a clear disabled-state message');
assert.doesNotMatch(html, /db\.from\('service_requests'\)\.insert/,
  'legacy non-atomic parent order insert must be removed');
assert.doesNotMatch(html, /db\.from\('restaurant_order_items'\)\.insert/,
  'legacy non-atomic item insert must be removed');
assert.doesNotMatch(html, /db\.rpc\('save_food_order_handoff'/,
  'legacy separate handoff RPC must be removed');

const lifecycleMigration = readFileSync(
  'supabase/migrations/20261228300000_defer_restaurant_delivery_until_ready.sql', 'utf8');
const readyRpcMigration = readFileSync(
  'supabase/migrations/20261213151000_secure_restaurant_food_delivery_request.sql', 'utf8');
assert.match(lifecycleMigration,
  /DROP TRIGGER IF EXISTS create_delivery_request_after_food_order ON public\.service_requests/i,
  'legacy early child-creation trigger must be removed');
assert.match(readyRpcMigration, /request_type='food_order'[\s\S]*?status='in_progress' FOR UPDATE/i,
  'restaurant-ready RPC must lock an accepted in-progress parent order');
assert.match(readyRpcMigration, /INSERT INTO public\.delivery_request_pickup_locations/i,
  'ready RPC must persist the pickup location before commit');
assert.match(readyRpcMigration, /INSERT INTO public\.delivery_handoff_details/i,
  'ready RPC must copy customer handoff details onto the delivery leg');
assert.match(readyRpcMigration, /INSERT INTO public\.delivery_route_details/i,
  'ready RPC must persist the complete route on the delivery leg');
assert.match(readyRpcMigration, /parent_request_id=v_order\.id/i,
  'ready RPC must link the delivery leg to the food-order parent');


const readyRepair = readFileSync(
  'supabase/migrations/20261228310000_repair_restaurant_ready_delivery_handoff.sql', 'utf8');
assert.match(readyRepair, /select r\.id into v_delivery_request_id[\s\S]*?for update/i,
  'repair must lock and reuse a legacy child instead of creating a duplicate');
assert.doesNotMatch(readyRepair, /if v_delivery_request_id is not null then return v_delivery_request_id/i,
  'existing child must not bypass completion of dispatch-critical data');
assert.match(readyRepair, /on conflict\(delivery_request_id\) do update set[\s\S]*?pickup_gps_accuracy_m=excluded\.pickup_gps_accuracy_m/i,
  'pickup address, GPS accuracy and ready time must be repaired idempotently');
assert.match(readyRepair, /on conflict\(request_id\) do update set[\s\S]*?dropoff_city=excluded\.dropoff_city/i,
  'customer handoff details must be copied onto the delivery child');
assert.match(readyRepair, /on conflict\(delivery_request_id\) do update set[\s\S]*?dropoff_city=excluded\.dropoff_city/i,
  'route details must be upserted on retries');
assert.match(readyRepair, /insert into public\.restaurant_external_delivery_dispatch[\s\S]*?on conflict\(delivery_request_id,delivery_organization_id\) do nothing/i,
  'legacy child requests must be enqueued for active listed delivery partners exactly once');
assert.match(readyRepair, /p_pickup_accuracy_m is null or p_pickup_accuracy_m<0 or p_pickup_accuracy_m>100/i,
  'restaurant pickup GPS accuracy must remain at 100m or better');

console.log('atomic checkout and repaired restaurant-ready delivery lifecycle checks passed');
