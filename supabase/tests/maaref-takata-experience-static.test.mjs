import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const customer = readFileSync('customer.html', 'utf8');
const courier = readFileSync('courier.html', 'utf8');
const checkout = readFileSync('restaurant-checkout.html', 'utf8');
const restaurant = readFileSync('restaurant.html', 'utf8');
const theme = readFileSync('maaref-takata-experience.css', 'utf8');

assert.match(customer, /maaref-takata-experience\.css\?v=1/, 'customer app must load the shared experience layer');
assert.match(courier, /maaref-takata-experience\.css\?v=1/, 'courier app must load the shared experience layer');
assert.match(theme, /--mrf-accent:#ff5a00/, 'shared accent must use Maaref orange');
assert.match(theme, /--mrf-charcoal:#313131/, 'shared dark surface must use charcoal');
assert.match(theme, /\.courier-command\{[\s\S]*?linear-gradient\(125deg,#313131/, 'courier command hub must use the unified palette');
assert.match(theme, /#courierMobileNav/, 'courier mobile navigation must receive the shared visual treatment');
assert.match(theme, /prefers-reduced-motion:reduce/, 'motion must respect reduced-motion accessibility');
assert.match(customer, /id="marketPromotions"/, 'customer marketplace promotions section must remain present');
assert.match(customer, /id="restaurantCatalog"/, 'customer restaurant catalog section must remain present');
assert.match(courier, /maaref-courier-mobile-bottom-navigation-v1/, 'courier mobile navigation styling and dock script must remain present');
assert.match(courier, /id="courierOperations"/, 'courier operational workspace must remain present');
assert.match(courier, /courier-sos-button/, 'courier SOS action styling and control must remain present');
assert.doesNotMatch(customer, /maaref-temp-courier\.js/, 'temporary courier must not load in customer app');

assert.match(customer, /maaref-customer-scroll-navigation-v3/, 'customer navigation must follow the visible section');
assert.match(customer, /IntersectionObserver/, 'customer scroll navigation must use visibility rather than hash-only state');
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
assert.match(checkout, /maaref_saved_delivery_addresses_v1_/, 'saved addresses must be namespaced per signed-in user');
assert.match(checkout, /localStorage\.setItem\(addressBookKey\(\)/, 'address saving must remain device-local and explicit');
assert.match(checkout, /setDeliveryPin\(row\.lat,row\.lng\)/, 'choosing a saved address must restore its map pin');
assert.match(checkout, /العناوين تُحفظ محليًا في هذا المتصفح وعلى هذا الجهاز فقط/, 'checkout must disclose local-only address storage');
assert.match(checkout, /deleteDeliveryAddress/, 'customers must be able to delete saved addresses');


console.log('Maaref customer/courier experience checks passed.');

const kitchenQueue = readFileSync('maaref-restaurant-kitchen-queue.js', 'utf8');
assert.match(restaurant, /maaref-restaurant-kitchen-queue\.js\?v=20261231-1/, 'restaurant app must load the kitchen queue enhancement');
assert.match(kitchenQueue, /activeStates = new Set\(\['confirmed', 'preparing'\]\)/, 'kitchen queue must include only orders still requiring preparation');
assert.match(kitchenQueue, /age >= 10/, 'kitchen queue must flag orders waiting too long to start');
assert.match(kitchenQueue, /age >= expected/, 'kitchen queue must flag preparation exceeding its expected duration');
assert.match(kitchenQueue, /order\.kitchen_updated_at \|\| order\.request_created_at/, 'preparation timer must start from the kitchen stage timestamp when available');
assert.match(kitchenQueue, /مدة التحضير/, 'kitchen queue must distinguish preparation duration from waiting time');
assert.match(kitchenQueue, /replaceChildren\(\)/, 'kitchen queue must render using safe DOM nodes');
assert.doesNotMatch(kitchenQueue, /\.rpc\(|\.insert\(|\.update\(|\.delete\(/, 'kitchen queue must remain read-only');
