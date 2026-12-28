import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const migration = readFileSync(
  'supabase/migrations/20261229100000_restore_restaurant_food_order_delivery_status.sql',
  'utf8'
);
const restaurantUi = readFileSync('restaurant.html', 'utf8');
const lifecycle = readFileSync(
  'supabase/tests/restaurant-ready-delivery-lifecycle-regression.sql',
  'utf8'
);

assert.match(
  migration,
  /create or replace function public\.get_restaurant_food_order_delivery_status\(\s*p_food_order_request_id uuid\s*\)/i
);
assert.match(migration, /security definer/i);
assert.match(migration, /set search_path = ''/i);
assert.match(migration, /private\.has_org_role\([\s\S]*array\['owner','admin','manager'\]/i,
  'restaurant delivery status must be restricted to restaurant managers');
assert.match(migration, /o\.status = 'accepted'/i,
  'the food order must be accepted by the selected restaurant');
assert.match(migration, /public\.list_restaurant_external_delivery_status/i,
  'the response must include the restaurant partner queue');
assert.match(migration, /public\.platform_delivery_assignments/i,
  'the response must include the Maaref-direct courier assignment');
assert.match(migration, /public\.delivery_courier_assignments/i,
  'the response must include delivery-company courier assignments');
assert.match(migration, /'company_partners'/i);
assert.match(migration, /'dispatch_attempts'/i);
assert.match(migration, /revoke all on function public\.get_restaurant_food_order_delivery_status\(uuid\)[\s\S]*from public, anon/i);
assert.match(migration, /grant execute on function public\.get_restaurant_food_order_delivery_status\(uuid\)[\s\S]*to authenticated/i);

assert.doesNotMatch(migration, /contact_phone|dropoff_address|dropoff_latitude|pickup_address|pickup_latitude/i,
  'restaurant status must never return customer contact or handoff coordinates');

assert.match(restaurantUi, /db\.rpc\('get_restaurant_food_order_delivery_status'/i,
  'the restaurant UI must call the restored RPC');
assert.match(restaurantUi, /ds\.company_partners/i,
  'the restaurant UI must render company-partner status');
assert.match(restaurantUi, /ds\.dispatch_attempts/i,
  'the restaurant UI must render dispatch attempt count');

assert.match(lifecycle, /expected waiting_company_partner/i);
assert.match(lifecycle, /unauthorized user unexpectedly read restaurant delivery status/i);
assert.match(lifecycle, /restaurant status leaked private handoff data/i);

console.log('Restaurant delivery status RPC contract passed: manager-scoped, accepted-order-only, partner/courier-aware, and free of customer handoff data.');
