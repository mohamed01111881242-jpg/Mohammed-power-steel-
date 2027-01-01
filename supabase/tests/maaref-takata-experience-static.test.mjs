import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { Script } from 'node:vm';

const customer = readFileSync('customer.html', 'utf8');
const courier = readFileSync('courier.html', 'utf8');
const checkout = readFileSync('restaurant-checkout.html', 'utf8');
const restaurant = readFileSync('restaurant.html', 'utf8');
const admin = readFileSync('admin.html', 'utf8');
const provider = readFileSync('provider.html', 'utf8');
const workflow = readFileSync('.github/workflows/maaref-takata-experience-checks.yml', 'utf8');
const theme = readFileSync('maaref-takata-experience.css', 'utf8');
const foodOrderMigration = readFileSync('supabase/migrations/20261231180000_maaref_food_order_domain_foundation.sql', 'utf8');
const liveTrackingMigration = readFileSync('supabase/migrations/20261231190000_maaref_customer_live_delivery_tracking.sql', 'utf8');
const foodOrderReadyDispatchMigration = readFileSync('supabase/migrations/20261231210000_maaref_food_order_ready_dispatch_atomic.sql', 'utf8');
const foodOrderDeliveryQuoteMigration = readFileSync('supabase/migrations/20261231220000_maaref_food_order_delivery_quote_approval.sql', 'utf8');
const deliveryRouteQuoteFunction = readFileSync('supabase/functions/delivery-route-quote/index.ts', 'utf8');
const atomicDeliveryQuoteMigration = readFileSync('supabase/migrations/20270101090000_atomic_delivery_route_quote_persistence.sql', 'utf8');
const weeklyCourierScheduleMigration = readFileSync('supabase/migrations/20261231200000_maaref_platform_courier_weekly_schedule_api.sql', 'utf8');
const originalWeeklyCourierScheduleMigration = readFileSync('supabase/migrations/20261229232140_add_platform_courier_weekly_schedules.sql', 'utf8');
const weeklyCourierSchedulePostgresTest = readFileSync('supabase/tests/maaref-courier-weekly-schedule-postgres.test.sql', 'utf8');
const foodOrderPostgresTest = readFileSync('supabase/tests/maaref-food-order-postgres.test.sql', 'utf8');
const marketplaceFavoritesMigration = readFileSync('supabase/migrations/20270101150000_customer_marketplace_product_favorites.sql', 'utf8');
function assertInlineScriptsParse(filename, html) {
  const blocks = [...html.matchAll(/<script\b([^>]*)>([\s\S]*?)<\/script>/gi)];
  let parsed = 0;
  for (const [, attributes, source] of blocks) {
    if (/type=["']application\/(json|ld\+json)["']/i.test(attributes) || !source.trim()) continue;
    new Script(source, { filename: filename + '#inline-' + (++parsed) });
  }
  assert.ok(parsed > 0, filename + ' must contain a parseable inline application script');
}
assertInlineScriptsParse('customer.html', customer);
assertInlineScriptsParse('restaurant.html', restaurant);
assertInlineScriptsParse('restaurant-checkout.html', checkout);
assertInlineScriptsParse('courier.html', courier);
assertInlineScriptsParse('admin.html', admin);
assertInlineScriptsParse('provider.html', provider);
new Script(readFileSync('maaref-restaurant-kitchen-queue.js', 'utf8'), { filename: 'maaref-restaurant-kitchen-queue.js' });


assert.match(customer, /maaref-takata-experience\.css\?v=1/, 'customer app must load the shared experience layer');
assert.match(courier, /maaref-takata-experience\.css\?v=1/, 'courier app must load the shared experience layer');
assert.match(theme, /--mrf-accent:#ff5a00/, 'shared accent must use Maaref orange');
assert.match(theme, /--mrf-charcoal:#313131/, 'shared dark surface must use charcoal');
assert.match(theme, /\.courier-command\{[\s\S]*?linear-gradient\(125deg,#313131/, 'courier command hub must use the unified palette');
assert.match(theme, /#courierMobileNav/, 'courier mobile navigation must receive the shared visual treatment');
assert.match(theme, /prefers-reduced-motion:reduce/, 'motion must respect reduced-motion accessibility');
assert.match(customer, /id="marketPromotions"/, 'customer marketplace promotions section must remain present');
assert.match(customer, /بيع مباشر من معارف/, 'customer storefront must identify Maaref as the direct seller');
assert.match(customer, /data-promo-filter="restaurant">🍽️ صفقات المطاعم/, 'customers must be able to discover restaurant-specific deals');
assert.match(customer, /promo-saving/, 'deal cards must disclose a calculated cash saving when both prices exist');
assert.match(customer, /org\.is_verified===true/, 'verified partner status must be sourced from the organization verification flag');
assert.match(customer, /p\.placement==='featured'/, 'featured partner deals must be visually distinguished');
assert.match(customer, /data-maaref-deal-checkout-form/, 'customer must have a direct Maaref deal checkout form');
assert.match(theme, /\.maaref-deal-note/, 'partner deals must have a clear terms and price disclosure style');
assert.match(admin, /platformWholesaleBuyerAdmin/, 'owner dashboard must qualify restaurant wholesale buyers without making them deal partners');
assert.match(marketplaceFavoritesMigration, /customer_marketplace_product_favorites/, 'customer marketplace favorites must be persisted per account');
assert.match(marketplaceFavoritesMigration, /user_id = \(select auth\.uid\(\)\)/, 'customers may read only their own marketplace favorites');
assert.match(marketplaceFavoritesMigration, /save_customer_marketplace_product_favorite/, 'favorite creation must use an authenticated server RPC');
assert.match(marketplaceFavoritesMigration, /delete_customer_marketplace_product_favorite/, 'favorite removal must use an authenticated server RPC');
assert.match(marketplaceFavoritesMigration, /p\.status = 'active'[\s\S]*?p\.is_available = true/, 'customers may only favorite active available products');
assert.match(customer, /customer_marketplace_product_favorites/, 'signed-in customer favorites must synchronize with the account database');
assert.match(customer, /save_customer_marketplace_product_favorite/, 'saving a favorite must use the server-owned RPC');
assert.match(customer, /delete_customer_marketplace_product_favorite/, 'removing a favorite must use the server-owned RPC');
assert.match(customer, /marketplaceFavoritesStorageKey\(\).*user\?\.id\|\|'guest'/, 'cached marketplace favorites must be isolated by signed-in account or guest scope');

assert.match(customer, /id="restaurantCatalog"/, 'customer restaurant catalog section must remain present');
assert.match(courier, /maaref-courier-mobile-bottom-navigation-v1/, 'courier mobile navigation styling and dock script must remain present');
assert.match(courier, /id="courierOperations"/, 'courier operational workspace must remain present');
assert.match(courier, /courier-sos-button/, 'courier SOS action styling and control must remain present');
assert.doesNotMatch(customer, /maaref-temp-courier\.js/, 'temporary courier must not load in customer app');

assert.match(customer, /maaref-customer-scroll-navigation-v3/, 'customer navigation must follow the visible section');
assert.match(customer, /IntersectionObserver/, 'customer scroll navigation must use visibility rather than hash-only state');
assert.match(customer, /href&&href!=='#'\?document\.querySelector\(href\)/, 'hash-only navigation links must never be passed to querySelector');
assert.match(customer, /target:section/, 'active customer navigation must compare against the resolved section');
assert.match(customer, /customerMenuToggle.*setAttribute\('aria-expanded','false'\)/s, 'customer menu must close accessibly after navigation');
assert.match(courier, /maaref-courier-live-navigation-v2/, 'courier navigation must follow the active work area');
assert.match(courier, /courierConnectionBanner/, 'courier must clearly disclose offline and pending-sync state');
for (const id of ['courierMapPanel', 'courier-tasks', 'courier-wallet', 'courier-support']) {
  assert.match(courier, new RegExp('id=["\\\\"]' + id + '["\\\\"]'), 'courier navigation target must exist: ' + id);
}


assert.match(customer, /maaref-customer-smart-search-v1/, 'customer app must include smart search suggestions');
assert.match(customer, /maarefSearchSuggestions/, 'customer smart search must render an accessible suggestions list');
assert.match(customer, /aria-controls/, 'customer smart search must connect the input to its suggestions list');
assert.match(customer, /ArrowDown/, 'customer smart search must support keyboard navigation');
assert.match(theme, /\.maaref-search-suggestions/, 'smart search suggestions must have responsive styling');


assert.match(customer, /function normalizeRestaurantCartItem/, 'restored restaurant cart items must be normalized before rendering');
assert.match(customer, /restaurantCart=savedRestaurantCart\.items\.map\(normalizeRestaurantCartItem\)\.filter\(Boolean\)/, 'invalid restored cart lines must be discarded');
assert.match(customer, /Number\.isFinite\(unitPrice\)/, 'restaurant item prices must be finite before adding to cart');
assert.match(customer, /chosen\.some\(a=>!a\.name\|\|!Number\.isFinite\(a\.price\)\|\|a\.price<0\)/, 'invalid add-on prices must be rejected');
assert.match(customer, /قيمة الأصناف والإضافات:/, 'cart must clearly disclose the items and add-ons subtotal');
assert.match(checkout, /ATOMIC_FOOD_ORDER_RELEASE_ENABLED=false/, 'restaurant checkout must remain fail-closed until atomic order creation is approved');
assert.match(checkout, /id="savedAddressBook"/, 'checkout must expose saved delivery addresses');
assert.match(checkout, /ADDRESS_BOOK_LIMIT=8/, 'saved address book must have a bounded size');
assert.match(checkout, /customer_delivery_addresses/, 'saved addresses must load from the account-backed database table');
assert.match(checkout, /save_customer_delivery_address/, 'address writes must use the validated server RPC');
assert.match(checkout, /delete_customer_delivery_address/, 'address deletion must use the owner-scoped server RPC');
assert.match(checkout, /makeDefaultDeliveryAddress/, 'customers must be able to choose a default saved address');
assert.match(checkout, /setDeliveryPin\(Number\(row\.latitude\),Number\(row\.longitude\)\)/, 'choosing a saved address must restore its map pin');
assert.match(checkout, /العناوين محفوظة في حسابك وتظهر بعد تسجيل الدخول من أجهزتك الأخرى/, 'checkout must disclose account-backed address storage');
assert.match(checkout, /deleteDeliveryAddress/, 'customers must be able to delete saved addresses');


const kitchenQueue = readFileSync('maaref-restaurant-kitchen-queue.js', 'utf8');
assert.match(restaurant, /maaref-restaurant-kitchen-queue\.js\?v=20261231-1/, 'restaurant app must load the kitchen queue enhancement');
assert.match(kitchenQueue, /activeStates = new Set\(\['pending', 'confirmed', 'preparing'\]\)/, 'kitchen queue must include only orders still requiring preparation');
assert.match(kitchenQueue, /age >= 10/, 'kitchen queue must flag orders waiting too long to start');
assert.match(kitchenQueue, /age >= expected/, 'kitchen queue must flag preparation exceeding its expected duration');
assert.match(kitchenQueue, /const startedAt = order\.kitchen_updated_at \|\|/, 'all restaurant queue timers must start from the authoritative current-stage timestamp');
assert.match(kitchenQueue, /order\.order_status === 'pending' \? order\.request_created_at : null/, 'only pending orders may fall back to order creation time when stage time is absent');
assert.doesNotMatch(kitchenQueue, /order\.order_status === 'preparing' \? order\.kitchen_updated_at : order\.request_created_at/, 'confirmed and preparing timers must never be measured from order creation time');
assert.match(kitchenQueue, /order\.kitchen_updated_at/, 'preparation duration must require an authoritative kitchen stage timestamp');
assert.match(kitchenQueue, /مدة التحضير/, 'kitchen queue must distinguish preparation duration from waiting time');
assert.match(kitchenQueue, /replaceChildren\(\)/, 'kitchen queue must render using safe DOM nodes');
assert.doesNotMatch(kitchenQueue, /\.rpc\(|\.insert\(|\.update\(|\.delete\(/, 'kitchen queue must remain read-only');

assert.match(foodOrderMigration, /create or replace function public\.create_food_order_atomic_v2/, 'food checkout must have one authoritative server transaction');
assert.equal((foodOrderMigration.match(/^begin;$/gmi)||[]).length, 1, 'food order migration must contain exactly one transaction start');
assert.equal((foodOrderMigration.match(/^commit;$/gmi)||[]).length, 1, 'food order migration must contain exactly one transaction commit');
assert.match(foodOrderMigration, /commit;\s*$/, 'no SQL fragments may appear after the migration commit');
assert.match(foodOrderMigration, /private\.food_order_idempotency/, 'food order creation must persist idempotency state');
assert.match(foodOrderPostgresTest, /Full isolated PostgreSQL integration fixture/, 'food-order lifecycle must have a disposable PostgreSQL integration fixture');
assert.match(foodOrderPostgresTest, /Idempotent retry created a duplicate food order/, 'food-order integration must prove retry idempotency');
assert.match(foodOrderPostgresTest, /Changed payload unexpectedly reused an idempotency key/, 'food-order integration must reject changed idempotency payloads');
assert.match(foodOrderPostgresTest, /Invalid order payload left partial order rows/, 'food-order integration must prove malformed payload rollback');
assert.match(foodOrderPostgresTest, /Insufficient stock left a partial order/, 'food-order integration must prove stock exhaustion rollback');
assert.match(foodOrderPostgresTest, /Failed delivery creation left the food order in ready state/, 'food-order integration must prove ready-state rollback when dispatch fails');
assert.match(foodOrderPostgresTest, /Courier dispatch was not idempotent/, 'food-order integration must prove delivery task idempotency');
assert.match(foodOrderPostgresTest, /Food delivery dispatched or charged before customer quote approval/, 'food-order integration must prove no dispatch or charge before customer approval');
assert.match(foodOrderPostgresTest, /Quote approval retry duplicated courier dispatch/, 'food-order integration must prove customer quote approval idempotency');
assert.match(foodOrderPostgresTest, /Another customer approved a food delivery quote/, 'food-order integration must prove quote ownership isolation');
assert.ok(foodOrderReadyDispatchMigration.indexOf('update_restaurant_order_stage_v2') >= 0 && foodOrderReadyDispatchMigration.indexOf('create_restaurant_food_order_delivery_request') > foodOrderReadyDispatchMigration.indexOf('update_restaurant_order_stage_v2'), 'ready transition and delivery creation must share one server transaction');
assert.match(restaurant, /mark_restaurant_food_order_ready_and_prepare_delivery_v2/, 'restaurant ready action must create its delivery task through the atomic RPC');
assert.doesNotMatch(restaurant, /data-send-courier|createRestaurantCourierTask|create_restaurant_food_order_delivery_request/, 'restaurant UI must not expose a second non-atomic post-ready delivery creation path');
assert.match(foodOrderDeliveryQuoteMigration, /approve_restaurant_food_order_delivery_quote_v2/, 'customer quote approval must be enforced by a server RPC');
assert.match(foodOrderDeliveryQuoteMigration, /approval_token=gen_random_uuid\(\)/, 'recalculated delivery quotes must rotate their approval token so stale customer screens cannot approve a new amount');
assert.match(foodOrderDeliveryQuoteMigration, /quote no longer matches the current road route/i, 'approval must verify the quote against the latest persisted route snapshot');
assert.match(foodOrderPostgresTest, /reused a stale quote id/, 'PostgreSQL integration must prove quote identity rotation on recalculation');
assert.match(foodOrderDeliveryQuoteMigration, /delivery_fee_egp=v_quote\.delivery_fee_egp/, 'delivery fee must be stored only from the server quote');
assert.match(foodOrderDeliveryQuoteMigration, /Customer delivery quote approval is required before dispatch/, 'legacy and background dispatch paths must be blocked before customer approval');
assert.match(foodOrderDeliveryQuoteMigration, /private\.create_restaurant_food_order_delivery_request/, 'restaurant ready flow must create a delivery task without bypassing the quote gate');
assert.match(deliveryRouteQuoteFunction, /isFoodOrderCustomer/, 'food-order owner must be allowed to request the delivery route quote');
assert.match(deliveryRouteQuoteFunction, /road_distance_meters: Math\.round\(road\.distance\)/, 'route quote must persist the server-calculated road distance');
assert.match(deliveryRouteQuoteFunction, /save_delivery_route_quote_atomic/, 'route and quote persistence must use one database transaction');
assert.doesNotMatch(deliveryRouteQuoteFunction, /update\(routeSnapshot\)|update\(quoteSnapshot\)|save_customer_food_delivery_route_quote|save_delivery_route_quote(?!_atomic)/, 'edge function must not persist route and quote state through separate writes');
assert.match(deliveryRouteQuoteFunction, /p_expected_route_updated_at: route\.updated_at/, 'atomic quote save must reject a route changed while OSRM was calculating');
assert.match(atomicDeliveryQuoteMigration, /for update/, 'atomic quote persistence must lock the request and route rows');
assert.match(atomicDeliveryQuoteMigration, /calculate_delivery_price/, 'authoritative tariff selection and calculation must occur inside the transaction');
assert.match(atomicDeliveryQuoteMigration, /on conflict\(delivery_request_id\) where organization_id is null/, 'customer quote must be atomically replaced and rotate its token');
assert.match(atomicDeliveryQuoteMigration, /on conflict\(delivery_request_id,organization_id\) where organization_id is not null/, 'company quotes must be independently and atomically replaced');
assert.match(atomicDeliveryQuoteMigration, /grant execute on function public\.save_delivery_route_quote_atomic[\s\S]*to service_role/, 'only the trusted service role may persist calculated route quotes');
assert.match(deliveryRouteQuoteFunction, /savedQuote\.quote_token/, 'food delivery quote must return the one-time customer approval token');
assert.match(customer, /data-food-delivery-quote/, 'customer must be able to request the delivery fee quote');
assert.match(customer, /data-food-delivery-approve/, 'customer must explicitly approve the delivery fee before dispatch');
assert.match(liveTrackingMigration, /awaiting_customer_quote/, 'customer tracking must show the pending delivery quote state');
assert.match(foodOrderPostgresTest, /Customer cancellation did not restore stock/, 'food-order integration must prove atomic stock restoration on customer cancellation');
assert.match(foodOrderPostgresTest, /Restaurant rejection did not restore stock/, 'food-order integration must prove atomic stock restoration on restaurant rejection');
assert.match(foodOrderPostgresTest, /Cross-customer cancellation unexpectedly succeeded/, 'food-order integration must prove customer ownership isolation');
assert.match(foodOrderPostgresTest, /RLS exposed another customer address/, 'address-book integration must prove row-level ownership isolation');
assert.match(foodOrderPostgresTest, /mark_restaurant_food_order_ready_and_prepare_delivery_v2/, 'food-order integration must cover the atomic restaurant ready and dispatch transition');
assert.match(workflow, /maaref-food-order-postgres\.test\.sql/, 'CI must apply the full food-order migration to a disposable PostgreSQL fixture');

assert.ok(foodOrderMigration.includes("or coalesce(v_item->>'menu_item_id', '') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$'"), 'atomic order RPC must validate a complete UUID before casting the menu item id');
assert.ok(foodOrderMigration.includes("or coalesce(v_item->>'quantity', '') !~ '^(?:[1-9]|[1-4][0-9]|50)$'"), 'atomic order RPC must reject invalid quantities before casting');
assert.ok(foodOrderMigration.includes("raise exception 'Invalid food order item payload';"), 'malformed item payloads must fail closed before order writes');
assert.doesNotMatch(foodOrderMigration, /!~\* '\^\[0-9a-f-\]\{36\}'\s+v_menu_item_id/, 'truncated UUID validation must never return');
assert.match(foodOrderMigration, /for update/, 'idempotency and inventory rows must be locked during order creation');
assert.match(foodOrderMigration, /v_existing_fingerprint is distinct from v_fingerprint/, 'reusing an idempotency key with changed order data must fail');
assert.match(foodOrderMigration, /restaurant_menu_item_inventory/, 'food order transaction must enforce restaurant inventory');
assert.match(foodOrderMigration, /quantity_on_hand = quantity_on_hand - v_quantity/, 'tracked inventory must decrement in the same transaction');
assert.match(foodOrderMigration, /restaurant_order_inventory_reservations/, 'stock deductions must be tied to the exact order and variant');
assert.match(foodOrderMigration, /quantity_on_hand = i\.quantity_on_hand \+ reservations\.quantity/, 'rejected or cancelled orders must restore reserved stock');
assert.match(foodOrderMigration, /elsif v_next = 'ready' then[\s\S]*delete from private\.restaurant_order_inventory_reservations/, 'ready orders must commit their stock reservation and release the reservation lock');
assert.match(foodOrderMigration, /update_restaurant_order_stage_v2/, 'restaurant lifecycle must be server-enforced');
assert.match(foodOrderMigration, /customer_cancel_pending_food_order/, 'customer cancellation must use a guarded atomic server operation');
assert.match(foodOrderMigration, /for update of op, r/, 'customer cancellation must lock the order and workflow row');
assert.match(foodOrderMigration, /update public\.restaurant_menu_item_inventory i/, 'customer cancellation must release reserved stock in the same transaction');
assert.match(foodOrderMigration, /set status = 'cancelled', updated_at = v_now/, 'customer cancellation must close the parent request consistently');
assert.match(customer, /customer_cancel_pending_food_order/, 'customer food-order cancellation must release reserved inventory through the server');
assert.match(foodOrderMigration, /v_current = 'pending' and v_next in \('confirmed','rejected'\)/, 'restaurant must explicitly accept or reject a new order');
assert.match(foodOrderMigration, /A reason is required for rejection or cancellation/, 'rejection and cancellation must be auditable');
assert.match(foodOrderMigration, /restaurant_order_stage_events/, 'every restaurant stage transition must have an audit event');
assert.match(foodOrderMigration, /list_restaurant_orders_v2/, 'restaurant app must receive authoritative stage timestamps');
assert.match(foodOrderMigration, /list_customer_food_order_delivery_progress_impl/, 'customer delivery progress must use the atomic order lifecycle');
const deliveryProgressImpl = foodOrderMigration.slice(foodOrderMigration.indexOf('create or replace function private.list_customer_food_order_delivery_progress_impl'), foodOrderMigration.indexOf('-- Cloud-backed customer addresses'));
assert.doesNotMatch(deliveryProgressImpl, /join public\.offers/, 'new atomic food orders must not require a legacy accepted-offer row for delivery progress');
assert.match(deliveryProgressImpl, /r\.created_by = \(select auth\.uid\(\)\)/, 'delivery progress must be scoped to the authenticated order owner');
assert.match(foodOrderMigration, /create table if not exists public\.customer_delivery_addresses/, 'saved addresses must have a cloud-backed schema');
assert.match(foodOrderMigration, /customer_delivery_addresses_one_default_uidx/, 'each customer must have at most one default address');
assert.match(foodOrderMigration, /A maximum of eight saved addresses is allowed/, 'server must enforce the address count limit');
assert.match(foodOrderMigration, /user_id = \(select auth\.uid\(\)\)/, 'saved addresses must be isolated to the signed-in account');
assert.doesNotMatch(foodOrderMigration, /insert into public\.offers/, 'atomic food checkout must not fabricate a customer-accepted restaurant offer');
assert.match(restaurant, /list_restaurant_orders_v2/, 'restaurant app must read the v2 authoritative order contract');
assert.match(restaurant, /update_restaurant_order_stage_v2/, 'restaurant app must write stage changes through the guarded RPC');
assert.match(restaurant, /data-status="rejected"/, 'restaurant app must support explicit rejection with a reason');
assert.match(restaurant, /data-stock-save/, 'restaurant app must expose per-variant inventory controls');
assert.match(restaurant, /restaurant_menu_item_inventory/, 'restaurant app must persist inventory through the protected table');
assert.match(restaurant, /subscribeRestaurantOrderChanges/, 'restaurant app must subscribe to realtime order-stage changes');
assert.match(customer, /create_food_order_atomic_v2/, 'customer food orders must use the atomic RPC instead of multi-step inserts');
assert.match(customer, /data-reorder-food/, 'customer order history must expose a real reorder action');
assert.match(customer, /restaurant_order_items/, 'reorder must load the previous order item snapshot');
assert.match(customer, /الإضافات ورسوم التوصيل قبل إرسال الطلب/, 'reorder must ask the customer to review current prices and delivery fees');
assert.doesNotMatch(customer, /from\('restaurant_order_items'\)\.insert/, 'customer app must not insert food order lines separately');
assert.doesNotMatch(customer, /save_food_order_handoff/, 'customer app must not save food delivery details in a second transaction');
assert.match(customer, /maaref_food_order_payload_fingerprint/, 'customer retries must reuse the idempotency key only for the same payload');
assert.match(checkout, /maaref_food_order_payload_fingerprint/, 'checkout retries must bind idempotency to the order payload');
assert.match(customer, /ATOMIC_FOOD_ORDER_ENABLED=false/, 'customer food checkout must remain closed until staging database tests pass');
assert.match(customer, /restaurant_status==='pending'/, 'customer must see the restaurant acceptance-pending state');
assert.match(customer, /list_customer_food_order_delivery_progress_v2/, 'customer tracking must use the owner-scoped live tracking RPC');
assert.match(customer, /courier_location_updated_at/, 'customer must display the timestamp of the latest courier location');
assert.match(customer, /عرض موقع المندوب على الخريطة/, 'customer must have a real map link when a fresh courier position exists');
assert.match(customer, /يتجدد تلقائيًا أثناء فتح الصفحة/, 'customer must disclose automatic refresh of courier position');
assert.match(liveTrackingMigration, /r\.created_by = \(select auth\.uid\(\)\)/, 'live courier location must be restricted to the food-order owner');
const foodOrderFoundationMigration = readFileSync('supabase/migrations/20261231180000_maaref_food_order_domain_foundation.sql', 'utf8');
assert.match(foodOrderFoundationMigration, /add column if not exists stage_started_at timestamptz/, 'food-order foundation must create the authoritative stage timestamp before tracking is installed');
assert.match(liveTrackingMigration, /op\.stage_started_at/, 'tracking must read the stage timestamp introduced by the preceding food-order migration');
const liveTrackingPostgresTest = readFileSync('supabase/tests/maaref-live-tracking-postgres.test.sql', 'utf8');
const experienceWorkflow = readFileSync('.github/workflows/maaref-takata-experience-checks.yml', 'utf8');
assert.match(liveTrackingPostgresTest, /location leaked before courier acceptance/, 'PostgreSQL integration test must cover pre-acceptance location secrecy');
assert.match(liveTrackingPostgresTest, /customer can read another customer order/, 'PostgreSQL integration test must cover order ownership isolation');
assert.match(liveTrackingPostgresTest, /stale courier location was exposed/, 'PostgreSQL integration test must cover stale location expiry');
assert.match(liveTrackingPostgresTest, /company courier source isolation failed/, 'PostgreSQL integration test must cover courier source separation');
assert.match(experienceWorkflow, /image: postgres:16/, 'CI must run tracking integration tests against disposable PostgreSQL');
assert.match(experienceWorkflow, /maaref-live-tracking-postgres\.test\.sql/, 'CI must execute the live tracking PostgreSQL contract test');
assert.match(liveTrackingMigration, /interval '2 minutes'/, 'live courier location must expire when stale');
assert.match(liveTrackingMigration, /d\.status not in \('completed','cancelled'\)/, 'live courier location must stop after terminal delivery states');
assert.match(liveTrackingMigration, /a\.assignment_status in \('accepted','heading_to_pickup','picked_up','heading_to_customer'\)/, 'courier location must not be exposed before the courier accepts the assignment');
assert.match(liveTrackingMigration, /platform_courier_presence/, 'free Maaref courier tracking must use its own presence source');
assert.match(liveTrackingMigration, /delivery_courier_presence/, 'delivery-company courier tracking must use its separate presence source');
assert.match(liveTrackingMigration, /grant execute on function public\.list_customer_food_order_delivery_progress_v2\(uuid\[\]\) to authenticated/, 'live tracking RPC must be authenticated-only');


console.log('Maaref customer, restaurant and courier domain checks passed.');


assert.match(courier, /id="freeCourierScheduleWeekStart"/, 'free courier must be able to submit a weekly availability plan');
assert.match(courier, /submit_my_platform_courier_weekly_schedule/, 'weekly schedule UI must use the authenticated server RPC');
assert.match(courier, /list_my_platform_courier_weekly_schedules/, 'courier must be able to review submitted weekly schedule states');
assert.match(courier, /لن تتغير صلاحية استقبال المهام قبل الاعتماد/, 'a submitted schedule must not silently activate courier availability');
assert.match(weeklyCourierScheduleMigration, /admin_review_platform_courier_weekly_schedule/, 'weekly schedules must have an explicit management review contract');
assert.match(weeklyCourierScheduleMigration, /A rejection reason is required/, 'server must require a reason when management rejects a weekly schedule');
assert.match(weeklyCourierSchedulePostgresTest, /schedule rejection without a reason was unexpectedly accepted/, 'PostgreSQL integration test must cover rejection reason enforcement');
assert.match(weeklyCourierScheduleMigration, /status='approved'/, 'only approved weekly schedules may affect courier availability');
assert.match(weeklyCourierScheduleMigration, /Weekly schedules must start on Sunday/, 'server must enforce Sunday week boundaries');
assert.match(weeklyCourierScheduleMigration, /Past weekly schedules cannot be submitted/, 'server must reject past weekly schedule submissions');
assert.match(weeklyCourierSchedulePostgresTest, /past weekly schedule was unexpectedly accepted/, 'PostgreSQL integration test must cover past schedule rejection');
assert.match(weeklyCourierSchedulePostgresTest, /non-Sunday weekly schedule was unexpectedly accepted/, 'PostgreSQL integration test must cover Sunday week boundary enforcement');
assert.match(weeklyCourierScheduleMigration, /platform_courier_weekly_schedules/, 'weekly schedule lifecycle must use the existing schedule table');
assert.match(weeklyCourierScheduleMigration, /revoke all on function public\.admin_review_platform_courier_weekly_schedule/, 'weekly schedule review RPC must not be public');
assert.match(weeklyCourierScheduleMigration, /grant execute on function public\.admin_review_platform_courier_weekly_schedule[\s\S]*to authenticated/, 'authenticated admin review must be explicitly granted and permission checked in function');
assert.match(admin, /id="adminPlatformWeeklySchedules"/, 'owner dashboard must expose weekly courier schedule review');
assert.match(admin, /admin_list_platform_courier_weekly_schedules/, 'owner dashboard must load schedule submissions through the admin RPC');
assert.match(admin, /admin_review_platform_courier_weekly_schedule/, 'owner dashboard must review schedules through the permission-checked RPC');
assert.match(courier, /id="freeCourierWeeklyScheduleHistory"/, 'free courier must see weekly schedule review outcomes');
assert.match(workflow, /maaref-courier-weekly-schedule-postgres\.test\.sql/, 'CI must execute weekly schedule PostgreSQL integration coverage');
assert.match(originalWeeklyCourierScheduleMigration, /private\.submit_my_platform_courier_weekly_schedule/, 'repository must retain the original weekly schedule validation implementation');
assert.match(originalWeeklyCourierScheduleMigration, /overlapping_shifts_not_allowed/, 'weekly schedule source migration must reject overlapping shifts');
assert.match(weeklyCourierSchedulePostgresTest, /overlapping weekly shifts were unexpectedly accepted/, 'PostgreSQL test must exercise the real overlap validator');
assert.match(weeklyCourierSchedulePostgresTest, /resubmission did not reset prior review metadata/, 'PostgreSQL test must cover resetting review metadata on resubmission');


const platformDealsMigration = readFileSync('supabase/migrations/20270101120000_maaref_platform_deals_and_restaurant_participation.sql', 'utf8');
const wholesaleDealsMigration = readFileSync('supabase/migrations/20270101133000_maaref_wholesale_deal_direct_sales.sql', 'utf8');
const finalDealMigration = readFileSync('supabase/migrations/20270101190000_maaref_deal_terms_and_delivery_linkage.sql', 'utf8');
assert.match(platformDealsMigration, /create table if not exists public\.platform_deals/, 'Maaref owns the deal catalog');
assert.match(wholesaleDealsMigration, /do \$legacy_data_guard\$[\s\S]*?platform_deal_participations contains records[\s\S]*?\$legacy_data_guard\$;/, 'legacy deal data must block destructive model replacement until reconciled');
assert.match(wholesaleDealsMigration, /drop table if exists public\.platform_deal_participations;/, 'legacy restaurant participation table must be retired without cascading into dependent objects');
assert.doesNotMatch(wholesaleDealsMigration, /drop table if exists public\.platform_deal_participations cascade/i, 'deal migration must never cascade-delete dependent database objects');
assert.match(wholesaleDealsMigration, /add column if not exists wholesale_price_egp/, 'Maaref must maintain a separate wholesale price');
assert.match(wholesaleDealsMigration, /add column if not exists stock_quantity/, 'Maaref must own and control deal stock');
assert.match(wholesaleDealsMigration, /create table if not exists public\.platform_wholesale_buyers/, 'restaurant wholesale eligibility must be a buyer qualification');
assert.match(wholesaleDealsMigration, /create table public\.platform_deal_orders/, 'both buyer paths must create Maaref direct-sale orders');
assert.match(wholesaleDealsMigration, /create table public\.platform_deal_invoices/, 'each Maaref deal order must create an invoice record');
assert.match(wholesaleDealsMigration, /create table public\.platform_deal_fulfillment/, 'Maaref must own the fulfillment lifecycle');
assert.match(wholesaleDealsMigration, /create_maaref_deal_order_atomic_v2/, 'deal checkout must be one atomic server operation');
assert.match(wholesaleDealsMigration, /private\.has_org_role\(p_buyer_organization_id/, 'restaurant buyer identity must be validated server-side');
assert.match(wholesaleDealsMigration, /select account_type into v_org_type from public\.organizations[\s\S]*?v_org_type is distinct from 'restaurant'/, 'restaurant buyers must be validated as restaurant organizations without becoming deal operators');
assert.match(finalDealMigration, /v_price:=v_deal\.customer_price_egp/, 'customer and restaurant buyers must receive the same Maaref deal price');
assert.match(finalDealMigration, /platform_wholesale_buyers b where b\.organization_id=p_buyer_organization_id and b\.is_approved/, 'restaurant deal catalog and checkout must both enforce management approval');
assert.match(wholesaleDealsMigration, /Insufficient Maaref stock/, 'stock availability must be enforced under a deal row lock');
assert.match(wholesaleDealsMigration, /Idempotency key was already used with different deal order data/, 'idempotency keys must be bound to the immutable order payload');
assert.match(wholesaleDealsMigration, /reserved_quantity=reserved_quantity\+p_quantity/, 'order creation must reserve Maaref stock atomically');
assert.match(wholesaleDealsMigration, /admin_update_maaref_deal_fulfillment_v2/, 'Maaref administration must control fulfillment');
assert.match(wholesaleDealsMigration, /revoke all on public\.platform_deals from anon,authenticated/, 'wholesale prices must not be exposed by the public table grant');
assert.match(wholesaleDealsMigration, /platform_deal_public_catalog/, 'customers must read a retail-only public deal view');
assert.match(wholesaleDealsMigration, /list_my_maaref_wholesale_deals_v1/, 'approved restaurants must load wholesale prices through a permission-checked RPC');
assert.match(wholesaleDealsMigration, /admin_list_maaref_deal_orders_v1/, 'owner order reports must use a guarded admin RPC');
assert.doesNotMatch(wholesaleDealsMigration, /platform_courier/, 'wholesale fulfillment must not reuse the direct restaurant courier subsystem');
assert.match(customer, /id="platformDealList"/, 'customer app must expose Maaref deals');
assert.match(customer, /loadPlatformDeals\(\)/, 'customer app must load live Maaref deals');
assert.match(restaurant, /id="platformDeals"/, 'restaurant app must expose wholesale buying');
assert.match(restaurant, /شراء بالجملة من معارف/, 'restaurant deal page must be a wholesale buyer storefront');
assert.doesNotMatch(restaurant, /submit_platform_deal_participation|طلب الانضمام لتنفيذ الصفقة/, 'restaurant must never participate in or execute deals');
assert.match(admin, /id="platformDealAdminForm"/, 'owner dashboard must create Maaref-owned deals');
assert.match(admin, /wholesale_price_egp/, 'owner dashboard must configure restaurant wholesale price');
assert.match(admin, /stock_quantity/, 'owner dashboard must configure Maaref stock');
assert.match(admin, /admin_list_maaref_deal_orders_v1/, 'owner dashboard must load Maaref orders through the admin RPC');
assert.match(workflow, /20270101133000_maaref_wholesale_deal_direct_sales\.sql/, 'CI must parse the new Maaref direct-sale migration');
assert.match(workflow, /maaref-platform-deals-postgres\.test\.sql/, 'CI must run wholesale/retail deal PostgreSQL tests');

const platformDealsPostgresTest = readFileSync('supabase/tests/maaref-platform-deals-postgres.test.sql', 'utf8');
assert.match(platformDealsPostgresTest, /customer did not receive Maaref retail price/, 'PostgreSQL test must enforce retail price for customers');
assert.match(platformDealsPostgresTest, /restaurant did not receive the same Maaref price and terms as a customer/, 'PostgreSQL test must enforce identical Maaref price and terms for restaurant buyers');
assert.match(platformDealsPostgresTest, /restaurant catalog did not return the same Maaref price as the customer catalog/, 'restaurant catalog must return the same deal price as customer catalog');
assert.match(platformDealsPostgresTest, /unapproved restaurant obtained wholesale access/, 'unapproved restaurant cannot bypass buyer approval through the purchase RPC');
assert.match(platformDealsPostgresTest, /customer spoofed restaurant wholesale identity/, 'PostgreSQL test must reject buyer-type spoofing');
assert.match(platformDealsPostgresTest, /idempotent retry created a duplicate order/, 'PostgreSQL test must prove idempotent order creation');
assert.match(platformDealsPostgresTest, /Maaref deal unexpectedly created a restaurant food order/, 'Maaref deal orders must not create restaurant food orders');
assert.match(platformDealsPostgresTest, /legacy restaurant participation table still exists/, 'legacy restaurant execution schema must be removed');
assert.match(platformDealsPostgresTest, /customer read the wholesale price directly/, 'PostgreSQL test must prove wholesale price secrecy');
assert.match(platformDealsPostgresTest, /oversell unexpectedly succeeded/, 'PostgreSQL test must prove stock cannot be oversold');
assert.match(finalDealMigration, /A linked Maaref delivery task and courier source are required/, 'dispatch must be blocked until a real delivery task is linked');
assert.match(wholesaleDealsMigration, /delivery_task_id uuid references public\.service_requests\(id\) on delete restrict/, 'dispatch must reference an existing delivery request');
assert.match(platformDealsPostgresTest, /Maaref order was dispatched without a linked delivery task/, 'PostgreSQL test must cover dispatch without a real task');

const courierShiftGuard = readFileSync('supabase/migrations/20270101100000_prevent_overlapping_courier_shift_approvals.sql', 'utf8');
assert.match(courierShiftGuard, /order by x\.user_id[\s\S]*?pg_advisory_xact_lock/,
  'concurrent shift approvals must serialize locks in deterministic courier order');
assert.match(courierShiftGuard, /s\.status='approved'[\s\S]*?s\.starts_at<v_request\.ends_at[\s\S]*?s\.ends_at>v_request\.starts_at/,
  'shift approval must reject overlapping already-approved shifts');
assert.match(courierShiftGuard, /platform_courier_leave_requests[\s\S]*?l\.status='approved'/,
  'Maaref-free courier shift approval must reject approved leave conflicts');
assert.match(courierShiftGuard, /courier_leave_requests[\s\S]*?l\.status in \('approved','active'\)/,
  'delivery-company courier shift approval must reject approved leave conflicts');
assert.match(courierShiftGuard, /for update[\s\S]*?p_decision='approved'[\s\S]*?update public\.courier_shift_requests/,
  'shift review must lock the request and validate conflicts before approval');

const deliveryRouting = readFileSync('maaref-delivery-routing.js', 'utf8');
const courierPortal = readFileSync('courier.html', 'utf8');
assert.match(deliveryRouting, /getOptimizedMultiStopRoute[\s\S]*?stop\.after[\s\S]*?orderedStops/,
  'multi-stop route optimizer must support explicit stop dependencies');
assert.ok(deliveryRouting.includes('/table/v1/') && deliveryRouting.includes('/route/v1/'),
  'multi-stop route optimizer must use road-network duration matrix and final road route');
assert.match(courierPortal, /activeCompanyTasks[\s\S]*?activeFreeTasks[\s\S]*?getOptimizedMultiStopRoute/,
  'courier portal must build a route only from already accepted tasks and use the optimizer');
assert.match(courierPortal, /عنوان التسليم لم يُكشف بعد من الخادم/,
  'multi-stop planner must refuse to reveal a delivery destination before server authorization');

const courierSosMigration = readFileSync('supabase/migrations/20261206020000_courier_sos_alerts.sql', 'utf8');
const courierFinanceMigration = readFileSync('supabase/migrations/20261201195411_delivery_finance_ledger_review.sql', 'utf8');
const courierWalletMigration = readFileSync('supabase/migrations/20261201195403_courier_leave_wallet_incentives.sql', 'utf8');
assert.match(courierSosMigration, /create_courier_sos_alert[\s\S]*?p_latitude not between -90 and 90[\s\S]*?p_longitude not between -180 and 180/,
  'SOS creation must validate GPS coordinates server-side');
assert.match(courierSosMigration, /admin_list_courier_sos_alerts[\s\S]*?private\.is_platform_admin/,
  'SOS location history must be restricted to platform administrators');
assert.match(courierSosMigration, /admin_resolve_courier_sos_alert[\s\S]*?private\.is_platform_admin/,
  'only platform administrators may acknowledge or resolve SOS alerts');
assert.match(courierPortal, /COURIER_OFFLINE_QUEUE_KEY[\s\S]*?readCourierOfflineQueue[\s\S]*?localStorage/,
  'courier status updates must have a bounded local offline queue');
assert.match(courierPortal, /if\(!user\|\|!navigator\.onLine\|\|courierOfflineFlushBusy\)return/,
  'offline queue synchronization must wait for an authenticated online session and prevent concurrent flushes');
assert.match(courierPortal, /window\.addEventListener\('online',flushCourierOfflineQueue\)/,
  'offline courier status changes must retry when connectivity returns');
assert.match(courierPortal, /تأكيد الاستلام يحتاج اتصالًا مباشرًا وفحص GPS/,
  'pickup confirmation must not be queued offline without live GPS verification');
assert.match(courierFinanceMigration, /unique\(delivery_request_id,party_type\)/,
  'delivery settlement finance entries must be unique per order and party');
assert.match(courierFinanceMigration, /on conflict\(delivery_request_id,party_type\) do nothing/,
  'settlement retries must not duplicate company or platform finance entries');
assert.match(courierFinanceMigration, /where id=p_settlement_id for update/,
  'settlement review must lock the settlement row before changing ledger state');
assert.match(courierWalletMigration, /unique\(organization_id,idempotency_key\)/,
  'courier wallet ledger must enforce idempotent financial entries');
assert.match(courierWalletMigration, /create unique index if not exists courier_wallet_payout_once_idx/,
  'a payout request must be posted to the courier wallet at most once');
assert.match(courierWalletMigration, /where id=p_payout_request_id for update[\s\S]*?on conflict do nothing/,
  'payout settlement must lock the payout request and prevent duplicate debit entries');

const courierForecastSql = readFileSync('supabase/migrations/20270101110000_courier_income_forecast_and_payout_lock.sql', 'utf8');
assert.match(courierForecastSql, /pg_advisory_xact_lock[\s\S]*?platform_courier_payout_requests/,
  'platform courier payout reservations must serialize by courier before checking reserved balances');
assert.match(courierForecastSql, /historical_net_egp[\s\S]*?estimated_next_7_days_egp/,
  'courier income forecast must be derived from historical net ledger activity');
assert.match(courierForecastSql, /pending_egp[\s\S]*?active_campaigns/,
  'pending earnings and campaign rewards must remain separate from the guaranteed historical ledger projection');
assert.match(courierForecastSql, /v_deliveries>=20[\s\S]*?v_deliveries>=5/,
  'forecast confidence must depend on the observed completed-delivery sample size');
assert.match(courierPortal, /get_my_courier_income_forecast[\s\S]*?estimated_next_7_days_egp/,
  'courier portal must display the data-backed seven-day income projection');
assert.match(courierPortal, /rows\.push\(\{ownerUserId:user\.id[\s\S]*?writeCourierOfflineQueue\(rows\)/,
  'offline courier actions must be scoped to the signed-in courier account');

const platformRouteRpc = readFileSync('supabase/migrations/20270101145000_platform_courier_route_read_rpc.sql', 'utf8');
assert.match(platformRouteRpc, /a\.courier_user_id=auth\.uid\(\)/,
  'free courier route access must be restricted to the assigned courier');
assert.match(platformRouteRpc, /case when v_status in \('picked_up','heading_to_customer','delivered'\)/,
  'free courier route must conceal customer destination until pickup is confirmed');
assert.match(courierPortal, /get_platform_courier_delivery_route/,
  'free courier batch planning must call the dedicated scoped route RPC');

const courierSosSql = readFileSync('supabase/migrations/20270101160000_harden_courier_sos_lifecycle.sql', 'utf8');
assert.match(courierSosSql, /where id=p_alert_id[\s\S]*?for update/,
  'SOS lifecycle changes must lock the alert row');
assert.match(courierSosSql, /لا يمكن إعادة فتح تنبيه طوارئ تم إغلاقه/,
  'resolved SOS alerts must be terminal');
assert.match(courierSosSql, /queue_maaref_notification[\s\S]*?courier_sos_status:/,
  'courier SOS status changes must notify the reporting courier');

const routeBatchSql = readFileSync('supabase/migrations/20270101140000_courier_route_batch_lifecycle.sql', 'utf8');
assert.match(routeBatchSql, /pg_advisory_xact_lock[\s\S]*?for update/,
  'route batch creation must serialize courier requests and lock assignments');
assert.match(routeBatchSql, /active_assignment_key text unique/,
  'an active delivery assignment must not belong to two route batches');
assert.match(routeBatchSql, /needs_replan[\s\S]*?picked_up/,
  'route batches must be recalculated after pickup changes the visible destination set');
assert.ok(routeBatchSql.includes("status='completed'") && routeBatchSql.includes('not exists(') && routeBatchSql.includes("i.status='active'"),
  'route batches must complete only after every grouped delivery is completed');
assert.match(courierPortal, /create_courier_route_batch[\s\S]*?p_stop_order[\s\S]*?p_idempotency_key/,
  'courier portal must persist the optimized route using an idempotent batch RPC');
assert.match(courierPortal, /get_platform_courier_delivery_route/,
  'single and multi-stop free-courier navigation must use the dedicated platform route RPC');

assert.match(courierForecastSql, /lock_platform_courier_wallet_ledger[\s\S]*?pg_advisory_xact_lock/,
  'platform wallet ledger postings must serialize with platform payout reservations');
assert.match(courierForecastSql, /lock_company_courier_wallet_ledger[\s\S]*?public\.memberships[\s\S]*?for update/,
  'company wallet ledger postings must serialize with company payout reservations');
assert.doesNotMatch(courierPortal, /get_platform_courier_route/,
  'all free courier route reads must use the dedicated assignment-scoped RPC');

assert.match(courierForecastSql, /filter\(where status in \('approved','paid'\)\)/,
  'pending courier earnings must not be included in spendable wallet balance');
assert.match(courierForecastSql, /pending_entries',v_pending[\s\S]*?available_balance/,
  'pending wallet activity must be reported separately from spendable balance');

assert.match(courierSosSql, /create_courier_sos_alert[\s\S]*?exception when others then[\s\S]*?raise warning/,
  'SOS reports must persist even when admin notification enqueue fails');
assert.match(courierSosSql, /admin_resolve_courier_sos_alert[\s\S]*?exception when others then[\s\S]*?raise warning/,
  'SOS status transitions must persist even when courier notification enqueue fails');
assert.match(courierForecastSql, /l\.status='posted' and l\.entry_type<>'payout'/,
  'cash withdrawals must not be treated as negative earned income in the courier forecast');
assert.match(courierPortal, /async function loadCourierDemandInsights\(/,
  'courier income forecast loader must be async before awaiting the forecast RPC');
assert.doesNotMatch(courierPortal, /async async function/,
  'courier portal must not contain duplicated async function modifiers');


const courierWalletDisputesSql = readFileSync('supabase/migrations/20270101170000_courier_wallet_disputes_and_lock_hardening.sql', 'utf8');
assert.match(courierWalletDisputesSql, /create_my_courier_wallet_dispute[\s\S]*?previous_entry_status/,
  'couriers must be able to dispute only their own ledger entries while preserving the prior status');
assert.match(courierWalletDisputesSql, /review_company_courier_wallet_dispute[\s\S]*?entry_type,amount_egp[\s\S]*?'reversal',-v_entry\.amount_egp/,
  'approved wallet disputes must create an exactly offsetting reversal ledger entry');
assert.match(courierWalletDisputesSql, /v_old_org[\s\S]*?v_new_org[\s\S]*?order by m\.organization_id,m\.user_id[\s\S]*?for update/,
  'company ledger account moves must lock both old and new courier memberships deterministically');
assert.match(courierWalletDisputesSql, /unnest\(array\[v_old_user,v_new_user\]\)[\s\S]*?order by x\.user_id[\s\S]*?pg_advisory_xact_lock/,
  'platform ledger account moves must lock both old and new courier accounts deterministically');

assert.match(courierPortal, /list_my_courier_wallet_entries[\s\S]*?data-wallet-dispute[\s\S]*?create_my_courier_wallet_dispute/,
  'company courier portal must display wallet entries and submit a scoped dispute request');

assert.match(provider, /list_company_courier_wallet_disputes[\s\S]*?data-review-wallet-dispute[\s\S]*?review_company_courier_wallet_dispute/,
  'delivery company manager portal must list and resolve courier wallet disputes');

const platformCourierWalletDisputesSql = readFileSync('supabase/migrations/20270101180000_platform_courier_wallet_disputes.sql', 'utf8');
assert.match(platformCourierWalletDisputesSql, /create_my_platform_courier_wallet_dispute[\s\S]*?pg_advisory_xact_lock/,
  'free courier disputes must serialize with payout reservations and ledger postings');
assert.match(platformCourierWalletDisputesSql, /status='open'[\s\S]*?available_balance/,
  'open disputed platform credits must be excluded from spendable balance');
assert.match(platformCourierWalletDisputesSql, /admin_review_platform_courier_wallet_dispute[\s\S]*?set status='reversed'/,
  'platform courier disputes must use the platform ledger supported reversal status');
assert.match(courierPortal, /data-platform-wallet-dispute[\s\S]*?create_my_platform_courier_wallet_dispute/,
  'free courier wallet must let the courier submit a scoped dispute');
assert.match(admin, /admin_list_platform_courier_wallet_disputes[\s\S]*?data-free-wallet-dispute-review[\s\S]*?admin_review_platform_courier_wallet_dispute/,
  'platform admin must be able to review and resolve free courier wallet disputes');

assert.match(courierWalletDisputesSql, /review_courier_payout_request[\s\S]*?v_posted_balance-v_reserved<0/,
  'company payout cannot be paid when open disputes make reserved withdrawals exceed posted funds');
assert.match(platformCourierWalletDisputesSql, /admin_review_platform_courier_payout[\s\S]*?v_credit-v_debit-v_reserved<0/,
  'free courier payout approval/payment must recheck the undisputed wallet balance');
