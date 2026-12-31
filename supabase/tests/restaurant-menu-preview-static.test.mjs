import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import vm from 'node:vm';

const customer = readFileSync('customer.html', 'utf8');
const restaurant = readFileSync('restaurant.html', 'utf8');
const checkout = readFileSync('restaurant-checkout.html', 'utf8');
const isolatedFiles = [
  ['customer.html', 'restaurant-menu-preview/customer.html'],
  ['customer.html', 'restaurant-menu-preview/index.html'],
  ['restaurant-checkout.html', 'restaurant-menu-preview/restaurant-checkout.html'],
  ['restaurant.html', 'restaurant-menu-preview/restaurant.html'],
  ['maaref-delivery-routing.js', 'restaurant-menu-preview/maaref-delivery-routing.js'],
  ['maaref-chat.js', 'restaurant-menu-preview/maaref-chat.js'],
  ['maaref-notifications.js', 'restaurant-menu-preview/maaref-notifications.js'],
  ['maaref-temp-courier.js', 'restaurant-menu-preview/maaref-temp-courier.js'],
  ['maaref-pwa.js', 'restaurant-menu-preview/maaref-pwa.js'],
  ['maaref-support.js', 'restaurant-menu-preview/maaref-support.js'],
  ['maaref-runtime.js', 'restaurant-menu-preview/maaref-runtime.js'],
  ['maaref-dashboard-tools.js', 'restaurant-menu-preview/maaref-dashboard-tools.js'],
  ['maaref-restaurant-order-search.js', 'restaurant-menu-preview/maaref-restaurant-order-search.js'],
  ['maaref.webmanifest', 'restaurant-menu-preview/maaref.webmanifest'],
];
for (const [source, isolated] of isolatedFiles) {
  assert.equal(readFileSync(isolated, 'utf8'), readFileSync(source, 'utf8'), isolated + ' must stay synchronized with its reviewed source');
}

// Parse every inline script to catch syntax regressions in both storefronts.
for (const [name, html] of [['customer.html', customer], ['restaurant.html', restaurant], ['restaurant-checkout.html', checkout]]) {
  const scripts = [...html.matchAll(/<script(?:\s[^>]*)?>([\s\S]*?)<\/script\s*>/gi)];
  assert.ok(scripts.length, name + ' must contain its application scripts');
  for (let i = 0; i < scripts.length; i++) {
    if (scripts[i][1].trim()) new vm.Script(scripts[i][1], { filename: name + '#script-' + i });
  }
}

// Mobile landing opens on restaurant discovery and uses compact food-order cards.
assert.ok(customer.indexOf('id="restaurantCatalog"') < customer.indexOf('<section class="hero maaref-hero">'));
assert.match(customer, /\.maaref-hero\{display:none!important\}/);
assert.match(customer, /restaurant-featured-dish/);
assert.match(customer, /افتح المنيو/);

// Competitive marketplace cards use a clean two-column mobile grid and never claim unverified live/open status.
assert.match(customer, /restaurant-cover-count/);
assert.match(customer, /المنيو متاح/);
assert.doesNotMatch(customer, /متاح للتصفح/);
assert.match(customer, /restaurant-card-location/);
assert.match(customer, /grid-template-columns:repeat\(2,minmax\(0,1fr\)\)!important/);
assert.match(customer, /restaurant-directory-card:active/);
assert.match(customer, /restaurant-featured-dish/);

// Restaurant detail view supports searchable menu, category tabs, food imagery, and a clear store header.
assert.match(customer, /restaurant-menu-search/);
assert.match(customer, /restaurant-menu-tabs/);
assert.match(customer, /data-menu-category/);
assert.match(customer, /restaurant-store-banner/);
assert.match(customer, /restaurant-featured-dish/);
assert.match(customer, /restaurantDishSearch/);
assert.match(customer, /data-order-item/);

// Restaurant discovery is the primary customer landing experience, not a collapsed secondary accordion.
assert.match(customer, /جعان\؟/);
assert.match(customer, /مطاعم قريبة منك/);
assert.match(customer, /id="restaurantCatalog"/);
assert.match(customer, /restaurant-marketplace-section/);
assert.doesNotMatch(customer, /<details class="customer-fold"><summary>🍽️ المطاعم والوجبات/);

// Mobile customer sidebar must be dismissible by toggle, outside tap, Escape, and navigation.
assert.match(customer, /function setCustomerSidebarOpen\(open\)/);
assert.match(customer, /document\.addEventListener\('pointerdown'/);
assert.match(customer, /e\.key==='Escape'/);
assert.match(customer, /window\.addEventListener\('hashchange'/);
assert.match(customer, /customer-menu-open/);

// Customer-facing direct menu link must survive a fresh page load and open the restaurant section.
assert.match(customer, /new URLSearchParams\(window\.location\.search\)/);
assert.match(customer, /get\('restaurant'\)/);
assert.match(customer, /restaurantFold\.open=true/);
assert.match(customer, /restaurantDeepLinkScrolled=false/);
assert.match(customer, /restaurantDeepLinkScrolled=true[\s\S]*?scrollIntoView/);
assert.match(customer, /function syncRestaurantMenuUrl\(restaurantId\)/);
assert.match(customer, /url\.searchParams\.set\('restaurant',restaurantId\)/);
assert.match(customer, /url\.searchParams\.delete\('restaurant'\)/);

// Sharing must use the current restaurant URL, with native share and copy/prompt fallbacks.
assert.match(customer, /id="restaurantShareMenu"/);
assert.match(customer, /navigator\.share\(/);
assert.match(customer, /navigator\.clipboard\.writeText\(shareUrl\)/);
assert.match(customer, /window\.prompt\('انسخ رابط المنيو وشاركه مع عملائك:'/);

// The customer menu is a hand-off to checkout, not a fake order confirmation.
assert.match(customer, /data-order-item/);
assert.match(customer, /sessionStorage\.setItem\('maaref_restaurant_checkout_cart'/);
assert.match(customer, /location\.href='\.\/restaurant-checkout\.html'/);

// Checkout must fail closed until the atomic order RPC is approved and verified.
assert.match(checkout, /const ATOMIC_FOOD_ORDER_RELEASE_ENABLED=false/);
assert.match(checkout, /if\(!ATOMIC_FOOD_ORDER_RELEASE_ENABLED\)[\s\S]*?لم يتم تنفيذ أي عملية حفظ/);
assert.match(checkout, /create_food_order_atomic_v2/);

// Restaurant workspace must scope the shared URL and QR to the selected organization.
assert.match(restaurant, /function refreshMenuShare\(\)/);
assert.match(restaurant, /url\.searchParams\.set\('restaurant',current\.organization_id\)/);
assert.match(restaurant, /id="menuPublicUrl"/);
assert.match(restaurant, /id="copyPublicMenu"/);
assert.match(restaurant, /id="showPublicMenuQr"/);
assert.match(restaurant, /id="menuQrImage"/);
assert.match(restaurant, /api\.qrserver\.com\/v1\/create-qr-code/);
assert.match(restaurant, /refreshMenuShare\(\);/);

console.log('Restaurant menu deep-link, share, QR, checkout handoff, and inline JS checks passed.');
