import assert from 'node:assert/strict';
import { readFileSync, readdirSync } from 'node:fs';

const sql = readFileSync('supabase/migrations/20261230161000_restaurant_standalone_courier_price_negotiation.sql', 'utf8');
const ratingsSql = readFileSync('supabase/migrations/20261206023001_courier_delivery_ratings.sql', 'utf8');
const migrationFile = '20261230161000_restaurant_standalone_courier_price_negotiation.sql';
const migrationVersion = migrationFile.split('_')[0];
const matchingVersions = readdirSync('supabase/migrations').filter(name => name.startsWith(`${migrationVersion}_`));
assert.deepEqual(matchingVersions, [migrationFile],
  'The standalone courier migration version must be unique across the repository');
const historicalMigrationNames = [
  '20261206023001_courier_delivery_ratings.sql',
  '20261206030001_courier_demand_insights.sql'
];
for (const name of historicalMigrationNames) {
  const version = name.split('_')[0];
  const matches = readdirSync('supabase/migrations').filter(file => file.startsWith(`${version}_`));
  assert.deepEqual(matches, [name], `Migration version ${version} must be unique across the repository`);
}
const restaurant = readFileSync('restaurant.html', 'utf8');
const courier = readFileSync('courier.html', 'utf8');
assert.match(sql, /create table if not exists public\.restaurant_courier_area_tariffs/);
assert.ok(ratingsSql.includes('grant select on public.courier_delivery_ratings to authenticated'),
  'The invoker rating-summary RPC needs SELECT access constrained by RLS');
assert.ok(ratingsSql.includes('courier_ratings_customer_self_read'),
  'Customer-visible rating summaries must be protected by a self-read RLS policy');
assert.ok(ratingsSql.includes('create or replace function public.get_my_courier_rating_summary()')
  && ratingsSql.includes('language sql stable set search_path=\'\''),
  'The rating-summary RPC must remain SECURITY INVOKER and respect table RLS');
assert.match(sql, /create table if not exists public\.restaurant_courier_requests/);
assert.match(sql, /destination_latitude double precision/);
assert.match(sql, /check \(\(destination_latitude is null\) = \(destination_longitude is null\)\)/,
  'Destination GPS must be optional but latitude/longitude must be supplied as a pair');
assert.match(sql, /create or replace function public\.create_restaurant_standalone_courier_request/);
const createRequestDefinitions = sql.split('create or replace function public.create_restaurant_standalone_courier_request(').slice(1)
  .map(definition => definition.slice(0, definition.indexOf(') returns uuid')));
assert.ok(createRequestDefinitions.length >= 1, 'The standalone request RPC must be defined');
assert.ok(createRequestDefinitions.every(signature => signature.includes('p_pickup_longitude double precision')),
  'Only the authoritative pickup-location RPC signature may remain; stale overloads can make PostgREST calls ambiguous');
assert.ok(sql.includes('drop function if exists public.create_restaurant_standalone_courier_request(uuid,text,text,text,text,double precision,double precision,numeric,text)'),
  'The stale nine-argument RPC overload must be explicitly removed during migration');
assert.ok(!sql.includes('grant execute on function public.create_restaurant_standalone_courier_request(uuid,text,text,text,text,double precision,double precision,numeric,text)'),
  'The stale nine-argument RPC overload must not remain callable after migration');
assert.match(sql, /No active tariff is configured for this destination area/,
  'A missing tariff must fail safely rather than invent a price');
assert.match(sql, /create or replace function public\.counter_restaurant_courier_price/);
assert.match(sql, /create or replace function public\.decide_restaurant_courier_counter_price/);
assert.match(sql, /status='accepted',selected_courier_user_id=v_offer\.courier_user_id/);
assert.match(sql, /create or replace function public\.list_available_restaurant_courier_requests/);
assert.match(sql, /pr\.last_seen_at>now\(\)-interval '3 minutes'/,
  'Courier availability must use a fresh GPS heartbeat');
assert.ok(sql.includes('create table if not exists public.restaurant_courier_assignments'),
  'Agreed requests need a dedicated assignment record');
assert.ok(sql.includes("insert into public.restaurant_courier_assignments(request_id,courier_user_id,status)"),
  'Assignment must be created in the accepted-price branch');
assert.ok(sql.includes("values(p_request_id,v_offer.courier_user_id,'assigned')"),
  'Assignment must target the courier whose price the restaurant accepted');
assert.ok(sql.includes('create or replace function public.update_my_restaurant_courier_assignment'),
  'The assigned courier must update delivery progress through a secure RPC');
assert.match(sql, /A saved and accurate restaurant pickup location is required/,
  'Standalone requests must use the saved restaurant pickup location');
assert.match(restaurant, /createStandaloneCourierRequest/,
  'Restaurant UI must expose standalone courier creation');
assert.match(restaurant, /decide_restaurant_courier_counter_price/,
  'Restaurant UI must accept or reject courier counter-prices');
assert.ok(restaurant.includes('p_pickup_latitude') && restaurant.includes('pickupLocation.pickup_latitude'),
  'Restaurant UI must send its saved pickup GPS');
assert.match(courier, /loadRestaurantStandaloneCourierOffers/,
  'Courier UI must load independent restaurant requests and assignments');
assert.match(courier, /update_my_restaurant_courier_assignment/,
  'Courier UI must update the assigned task lifecycle');
assert.match(courier, /انتظر الموافقة ولا تتحرك قبل ظهور إسناد رسمي/,
  'Courier UI must explicitly prevent travel before assignment');
assert.ok(sql.includes('restaurant_courier_one_live_offer_per_courier_uidx'),
  'A courier must not create duplicate pending or accepted offers for the same request');
assert.ok(sql.includes("pr.location_permission='granted'"),
  'Courier offer discovery and acceptance must require granted GPS permission');
assert.ok(sql.includes('Courier eligibility, fresh GPS or service-area coverage has changed'),
  'Restaurant acceptance must revalidate courier service-area coverage and eligibility');
assert.ok(sql.includes("co.account_type='delivery_company'"),
  'Company-employed couriers must not leak into the independent platform courier lane');
assert.ok(sql.includes('if p_destination_latitude is null and v_tariff.id is null'),
  'A fixed area tariff is mandatory only when the destination pin is absent');
assert.ok(sql.includes('Enter a positive initial price when no destination tariff is configured'),
  'A pinned destination without a configured tariff must require an explicit initial price');
assert.ok(sql.includes('restaurant_courier_assignments a where a.courier_user_id=auth.uid()'),
  'Standalone assignments must count toward the platform courier workload ceiling');
assert.ok(sql.includes('Your active delivery capacity is full'),
  'Couriers at capacity must not submit new counter-price offers');
assert.ok(sql.includes('Courier active delivery capacity is full'),
  'Restaurant acceptance must recheck the courier workload ceiling');
assert.ok(sql.includes("public.is_platform_courier_scheduled_now(v_user)"),
  'Available restaurant offers must respect the platform courier work schedule');
assert.ok(sql.includes("l.status='approved' and l.starts_at<=now() and l.ends_at>now()"),
  'Courier availability must exclude approved leave windows');
assert.ok(sql.includes("update public.platform_courier_presence set is_available=(v_active+1<2)"),
  'Accepting a standalone task must synchronize courier availability with shared capacity');
assert.ok(sql.includes("r.status in ('open','price_countered')"),
  'Multiple eligible couriers may submit independent counter-prices while a request is being negotiated');
assert.ok(sql.includes("'restaurant-standalone-assignment:'||p_request_id::text"),
  'The selected courier must receive a deduplicated notification after the restaurant accepts the price');
assert.ok(sql.includes("'تم إسناد مهمة توصيل مطعم إليك'"),
  'Courier assignment notification must clearly identify the new restaurant task');
const finalCreateStart = sql.lastIndexOf('create or replace function public.create_restaurant_standalone_courier_request(');
const finalCreateEnd = sql.indexOf('end; $;', finalCreateStart);
const finalCreate = sql.slice(finalCreateStart, finalCreateEnd);
assert.ok(finalCreate.includes('public.restaurant_pickup_locations%rowtype'),
  'Standalone requests must use the persisted restaurant pickup location as the authoritative source');
assert.ok(finalCreate.includes('where restaurant_organization_id=p_restaurant_organization_id'),
  'Standalone pickup GPS must be loaded for the requesting restaurant');
assert.ok(finalCreate.includes('v_pickup.pickup_latitude') && finalCreate.includes('v_pickup.pickup_longitude'),
  'Client-provided pickup coordinates must not be trusted for courier dispatch');
const latestFunction = (name) => {
  const start = sql.lastIndexOf(`create or replace function public.${name}(`);
  assert.notEqual(start, -1, `Expected RPC definition: ${name}`);
  const next = sql.indexOf('\ncreate or replace function ', start + 1);
  return sql.slice(start, next === -1 ? sql.length : next);
};
const tariffRpc = latestFunction('save_restaurant_courier_area_tariff');
assert.ok(tariffRpc.includes('private.is_platform_admin()'),
  'Only platform administrators may configure restaurant courier tariffs');
const createRpc = latestFunction('create_restaurant_standalone_courier_request');
assert.ok(createRpc.includes("private.has_org_role(p_restaurant_organization_id,array['owner','admin','manager'])"),
  'Only restaurant owners, admins, and managers may create standalone courier requests');
assert.ok(createRpc.includes("account_type='restaurant'"),
  'Standalone courier requests must be scoped to a restaurant organization');
const restaurantListRpc = latestFunction('list_restaurant_standalone_courier_requests');
assert.ok(restaurantListRpc.includes('private.has_org_role(p_restaurant_organization_id,array[\'owner\',\'admin\',\'manager\'])'),
  'Restaurant request history must be restricted to the requesting restaurant managers');
const courierOffersRpc = latestFunction('list_available_restaurant_courier_requests');
assert.ok(courierOffersRpc.includes('auth.uid()') && courierOffersRpc.includes("p.approval_status='approved'"),
  'Only signed-in approved couriers may discover restaurant delivery offers');
assert.ok(courierOffersRpc.includes("pr.location_permission='granted'") && courierOffersRpc.includes("pr.last_seen_at>now()-interval '3 minutes'"),
  'Courier offer discovery must require fresh, granted GPS');
assert.ok(courierOffersRpc.includes('private.normalize_maaref_city(r.destination_city)'),
  'Courier offer discovery must be limited to the courier service areas');
const counterRpc = latestFunction('counter_restaurant_courier_price');
assert.ok(counterRpc.includes("p.approval_status='approved'") && counterRpc.includes('auth.uid()'),
  'Only the currently authenticated approved courier may submit a counter-price');
const decisionRpc = latestFunction('decide_restaurant_courier_counter_price');
assert.ok(decisionRpc.includes('private.has_org_role(v_restaurant,array[\'owner\',\'admin\',\'manager\'])'),
  'Only restaurant management may accept or reject a courier price');
assert.ok(decisionRpc.includes("p.approval_status='approved'") && decisionRpc.includes('v_presence.last_seen_at<=now()-interval'),
  'Restaurant acceptance must revalidate courier approval and fresh GPS');
const courierAssignmentsRpc = latestFunction('list_my_restaurant_courier_assignments');
assert.ok(courierAssignmentsRpc.includes('a.courier_user_id=auth.uid()'),
  'Couriers may only read their own standalone assignments');
const courierNegotiationsRpc = latestFunction('list_my_restaurant_courier_negotiations');
assert.ok(courierNegotiationsRpc.includes('f.courier_user_id=auth.uid()') && courierNegotiationsRpc.includes('r.selected_courier_user_id=auth.uid()'),
  'Couriers may only read requests they offered on or were assigned');
const finalAssignmentUpdateStart = sql.lastIndexOf('create or replace function public.update_my_restaurant_courier_assignment(');
const finalAssignmentUpdate = sql.slice(finalAssignmentUpdateStart);
assert.ok(finalAssignmentUpdate.includes('private.queue_maaref_notification'),
  'Restaurant managers must receive notifications as the courier advances the task');
assert.ok(finalAssignmentUpdate.includes("'restaurant-standalone-status:'||v_assignment.id::text||':'||p_next_status"),
  'Courier status notifications must be idempotent per assignment and stage');
assert.ok(finalAssignmentUpdate.includes("m.member_role in ('owner','admin','manager')"),
  'Only restaurant management roles should receive operational delivery notifications');
assert.ok(sql.includes("op.status in ('confirmed','preparing','ready')"),
  'Food courier creation must be available from restaurant confirmation and preparation');
assert.ok(sql.includes("v_parent_stage is null or v_parent_stage not in ('confirmed','preparing','ready')"),
  'Sequential nearest-courier dispatch must not wait for the food order to be marked ready');
assert.ok(restaurant.includes("orders.filter(x=>['confirmed','preparing','ready'].includes(x.order_status))"),
  'Restaurant must refresh courier status while the kitchen is preparing the order');
assert.ok(restaurant.includes("['confirmed','preparing'].includes(x.order_status)"),
  'Restaurant must be able to request a courier immediately after order acceptance');
assert.ok(restaurant.includes("Number(orders.find(x=>x.request_id===requestId)?.prep_minutes||20)"),
  'Expected pickup time must account for the restaurant preparation estimate');

for (const table of [
  'restaurant_courier_area_tariffs',
  'restaurant_courier_requests',
  'restaurant_courier_price_offers',
  'restaurant_courier_assignments',
]) {
  assert.match(sql, new RegExp(`alter table public\\.${table} enable row level security`),
    `${table} must have row-level security enabled`);
  assert.match(sql, new RegExp(`revoke all on public\\.${table} from public,anon,authenticated`),
    `${table} must deny direct client table access and use guarded RPCs`);
}
for (const signature of [
  'save_restaurant_courier_area_tariff(text,text,numeric)',
  'create_restaurant_standalone_courier_request(uuid,text,text,text,text,double precision,double precision,numeric,text,text,double precision,double precision)',
  'list_available_restaurant_courier_requests()',
  'counter_restaurant_courier_price(uuid,numeric,text)',
  'list_restaurant_standalone_courier_requests(uuid)',
  'decide_restaurant_courier_counter_price(uuid,uuid,text)',
  'list_my_restaurant_courier_negotiations()',
  'update_my_restaurant_courier_assignment(uuid,text)',
]) {
  assert.ok(sql.includes(`grant execute on function public.${signature} to authenticated`),
    `Authenticated users need the intended RPC grant: ${signature}`);
  assert.ok(sql.includes(`revoke all on function public.${signature} from public,anon`),
    `Anonymous/public execution must be revoked: ${signature}`);
}
const finalDecisionStart = sql.lastIndexOf('create or replace function public.decide_restaurant_courier_counter_price(');
const finalDecisionEnd = sql.indexOf('end; $;', finalDecisionStart);
const finalDecision = sql.slice(finalDecisionStart, finalDecisionEnd);
assert.ok(finalDecision.includes('language plpgsql security definer set search_path='),
  'Restaurant offer acceptance must execute in a locked, empty-search-path security-definer RPC');
const finalAssignmentStart = sql.lastIndexOf('create or replace function public.update_my_restaurant_courier_assignment(');
const finalAssignment = sql.slice(finalAssignmentStart);
assert.ok(finalAssignment.includes('where id=p_assignment_id and courier_user_id=auth.uid()'),
  'Only the courier assigned to a task may advance its lifecycle');
assert.ok(sql.includes("if v_pickup.restaurant_organization_id is null or v_pickup.gps_accuracy_m>100"),
  'Courier pickup must use a persisted accurate GPS location, not browser coordinates');

const routing = readFileSync('maaref-delivery-routing.js', 'utf8');
assert.ok(routing.includes('result.routePromise=getRoadRoute('),
  'Map callers must be able to await completion of the asynchronous road route');
assert.ok(courier.includes('if(mounted?.routePromise)await mounted.routePromise;'),
  'Standalone courier UI must await the route before reading its ETA');

console.log('Standalone restaurant courier negotiation safeguards OK.');
