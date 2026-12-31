import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import vm from 'node:vm';

const customer = readFileSync('customer.html', 'utf8');
const restaurant = readFileSync('restaurant.html', 'utf8');
const businessTools = readFileSync('business-tools.html', 'utf8');
const checkout = readFileSync('restaurant-checkout.html', 'utf8');
const tempCourier = readFileSync('maaref-temp-courier.js', 'utf8');
const app = readFileSync('app.html', 'utf8');
const manifest = readFileSync('maaref.webmanifest', 'utf8');
const icon = readFileSync('maaref-icon.svg', 'utf8');
const serviceWorker = readFileSync('maaref-sw.js', 'utf8');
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

// The legacy customer request form must never bypass the atomic restaurant checkout gate.
const legacyFoodGuard = customer.indexOf("if(kind==='food_order'){\n   status.textContent='تأكيد طلبات المطاعم متوقف مؤقتًا");
const legacyFoodInsert = customer.indexOf("db.from('service_requests').insert");
assert.ok(legacyFoodGuard >= 0 && legacyFoodInsert > legacyFoodGuard, 'legacy food-order submission must be blocked before any service_requests insert');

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

// Brand consistency: all public and operational workspaces use the modern charcoal + orange system.
assert.match(customer, /MAAREF MODERN BRAND SYSTEM[\s\S]*?#ff5a1f/);
assert.match(businessTools, /maaref-modern-brand-business-tools[\s\S]*?#ff5a1f/);
assert.match(checkout, /theme-color" content="#202124"/);
assert.match(checkout, /MAAREF MODERN BRAND SYSTEM[\s\S]*?#ff5a1f/);
assert.match(app, /MAAREF MODERN BRAND SYSTEM[\s\S]*?#ff5a1f/);
assert.match(manifest, /"theme_color": "#202124"/);
assert.match(icon, /fill="#ff5a1f"/);
assert.match(serviceWorker, /maaref-shell-v8/);

// Restaurant menu images are uploaded to the existing org-scoped bucket, not pasted as external URLs.
assert.match(restaurant, /id="menuImageFile" type="file" accept="image\/jpeg,image\/png,image\/webp"/);
assert.match(restaurant, /storage\.from\('marketplace-product-images'\)\.upload/);
assert.match(restaurant, /file\.size>5\*1024\*1024/);
assert.match(restaurant, /MAAREF_PREVIEW_READ_ONLY/);
assert.match(businessTools, /MAAREF_PREVIEW_READ_ONLY/);
assert.match(businessTools, /نسخة معاينة للقراءة فقط/);

// Customer experience must not expose assistant or temporary-courier booking. Provider workspace keeps temporary courier tools restaurant-only and preview writes blocked.
assert.doesNotMatch(customer, /maarefAiWidget|maarefAiHistory|platform-assistant|maaref-temp-courier\.js|#temp-bookings/);
assert.match(restaurant, /window\.MAAREF_TEMP_DB=db/);
assert.match(restaurant, /maaref-temp-courier\.js/);
assert.match(businessTools, /window\.MAAREF_TEMP_DB=db/);
assert.match(businessTools, /maaref-temp-courier\.js/);
assert.doesNotMatch(businessTools, /maaref-ai-widget\.js/);
assert.match(tempCourier, /path\.indexOf\('restaurant'\)>=0/);
assert.match(tempCourier, /path\.indexOf\('business-tools'\)>=0/);
assert.match(tempCourier, /#ff5a1f/);
assert.doesNotMatch(tempCourier, /#176345|#123d2e/);

assert.match(customer, /MAAREF MODERN BRAND SYSTEM/);\nassert.match(restaurant, /MAAREF MODERN BRAND SYSTEM/);\nassert.match(checkout, /MAAREF MODERN BRAND SYSTEM/);\nconsole.log('Restaurant menu deep-link, share, QR, modern brand, checkout handoff, and inline JS checks passed.');
