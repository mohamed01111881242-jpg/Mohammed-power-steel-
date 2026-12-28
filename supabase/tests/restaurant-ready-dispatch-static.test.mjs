import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const migration = readFileSync(
  'supabase/migrations/20261229110000_restore_restaurant_ready_courier_dispatch.sql',
  'utf8'
);
const courier = readFileSync('courier.html', 'utf8');
const regression = readFileSync(
  'supabase/tests/restaurant-ready-delivery-lifecycle-regression.sql',
  'utf8'
);

assert.match(migration, /create or replace function public\.dispatch_next_platform_courier\(p_delivery_request_id uuid,p_allow_restaurant_lane boolean\)/i);
assert.match(migration, /ready_at<=now\(\)/i, 'restaurant courier offers must not be dispatched before the ready time');
assert.match(migration, /food_order_not_accepted/i, 'only the restaurant that accepted the food order may dispatch its delivery leg');
assert.match(migration, /expires_at>now\(\)/i, 'the existing offer must remain active until its 45-second deadline');
assert.match(migration, /response_seconds',45/i, 'courier offer deadline must remain 45 seconds');
assert.match(migration, /for update of p skip locked/i, 'courier selection must not lock or offer the same courier concurrently');
assert.match(migration, /for update[\s\S]*private\.dispatch_ready_restaurant_food_order/i, 'the delivery request must be serialized before advancing its dispatch');
assert.match(migration, /private\.refresh_restaurant_delivery_partner_sla/i, 'company partner SLA must begin after the free-courier lane has no available offer');
assert.match(migration, /status='rejected'[\s\S]*company_partner_queue_advanced/i, 'a company rejection must advance the company queue rather than restart a competing free-courier offer');
assert.match(migration, /response_deadline_at>now\(\)[\s\S]*No eligible company turn remains: re-check the free-courier pool/i, 'after the final eligible company turn, the dispatcher must be able to re-check the free-courier pool');
assert.match(migration, /respond_to_platform_delivery_offer[\s\S]*private\.dispatch_ready_restaurant_food_order/i, 'declined and expired restaurant courier offers must advance the restaurant queue immediately');
assert.match(migration, /create or replace function public\.dispatch_waiting_restaurant_food_orders\(\)/i);
assert.match(migration, /grant execute on function public\.dispatch_waiting_restaurant_food_orders\(\)[\s\S]*to authenticated,service_role/i);
assert.match(migration, /revoke all on function private\.dispatch_ready_restaurant_food_order\(uuid\)[\s\S]*from public,anon,authenticated/i);
assert.match(migration, /revoke all on function public\.dispatch_next_platform_courier\(uuid,boolean\)[\s\S]*from public,anon,authenticated/i);

assert.match(courier, /db\.rpc\('dispatch_waiting_restaurant_food_orders'\)/i,
  'courier availability and timeout recovery must call the restored worker');
assert.match(regression, /restaurant-ready dispatch worker RPC is missing/i);
assert.match(regression, /authenticated courier clients must be able to request dispatch advancement/i);
assert.match(regression, /internal restaurant-aware dispatcher overload must not be public/i);

console.log('Restaurant-ready courier dispatch contract passed: ready-time gate, serialized assignment, 45-second expiry, company SLA fallback, and role boundaries.');
