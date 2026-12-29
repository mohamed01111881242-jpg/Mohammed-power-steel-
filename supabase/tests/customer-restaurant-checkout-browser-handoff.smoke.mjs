import assert from 'node:assert/strict';
import { chromium } from 'playwright';

const base = process.env.MAAREF_PREVIEW_URL || 'http://127.0.0.1:4173';
const browser = await chromium.launch({ headless: true });
const context = await browser.newContext({ viewport: { width: 390, height: 844 } });
const page = await context.newPage();
const pageErrors = [];
const externalAttempts = [];
page.on('pageerror', error => pageErrors.push(error.message));

await page.addInitScript(() => {
  const query = () => {
    const q = {};
    for (const method of ['select', 'eq', 'neq', 'gt', 'gte', 'lt', 'lte', 'in', 'or', 'order', 'limit', 'range', 'insert', 'update', 'upsert', 'delete', 'match', 'filter']) {
      q[method] = () => q;
    }
    q.single = async () => ({ data: null, error: null });
    q.maybeSingle = async () => ({ data: null, error: null });
    q.then = (resolve, reject) => Promise.resolve({ data: [], error: null }).then(resolve, reject);
    return q;
  };
  const channel = {
    on() { return this; },
    subscribe() { return this; },
    unsubscribe() {}
  };
  const client = {
    auth: {
      getSession: async () => ({ data: { session: null }, error: null }),
      getUser: async () => ({ data: { user: null }, error: null }),
      onAuthStateChange: () => ({ data: { subscription: { unsubscribe() {} } } }),
      signOut: async () => ({ error: null })
    },
    from: () => query(),
    rpc: async () => ({ data: null, error: null }),
    channel: () => channel,
    removeChannel: async () => {},
    functions: { invoke: async () => ({ data: null, error: { message: 'disabled in local browser test' } }) },
    storage: { from: () => ({ upload: async () => ({ data: null, error: null }), getPublicUrl: () => ({ data: { publicUrl: '' } }) }) }
  };
  window.supabase = { createClient: () => client };
});

await page.route('**/*', async route => {
  const url = new URL(route.request().url());
  if (url.hostname === '127.0.0.1' && url.port === '4173') return route.continue();
  externalAttempts.push({ origin: url.origin, method: route.request().method() });
  return route.abort();
});

try {
  const response = await page.goto(base + '/customer.html?section=restaurant', { waitUntil: 'domcontentloaded', timeout: 30000 });
  assert.equal(response?.status(), 200, 'customer restaurant page must load');
  await page.locator('#restaurantCheckoutButton').waitFor({ state: 'visible' });
  await page.waitForFunction(() => typeof refreshRestaurantCart === 'function' && Array.isArray(providers));

  const expected = {
    restaurantId: 'restaurant-browser-fixture',
    restaurantName: 'مطعم اختبار المتصفح',
    restaurantCity: 'العبور',
    items: [{
      cartKey: 'meal-1|عادي|',
      name: 'وجبة اختبار المتصفح',
      itemId: 'meal-1',
      variantName: 'عادي',
      price: 85,
      quantity: 2,
      addons: [],
      extrasTotal: 0,
      lineTotal: 170
    }]
  };

  await page.evaluate(fixture => {
    providers = [{
      id: fixture.restaurantId,
      name: fixture.restaurantName,
      city: fixture.restaurantCity,
      account_type: 'restaurant',
      specialties: []
    }];
    restaurantCartRestaurantId = fixture.restaurantId;
    restaurantCart = fixture.items;
    refreshRestaurantCart();
  }, expected);

  assert.equal(await page.locator('#restaurantCheckoutButton').isDisabled(), false,
    'checkout button must enable when the cart has an item');
  assert.match(await page.locator('#restaurantCartStatus').innerText(), /2 قطعة/);
  await page.locator('#restaurantCheckoutButton').click();
  await page.waitForURL('**/restaurant-checkout.html', { timeout: 10000 });

  const saved = await page.evaluate(() => JSON.parse(sessionStorage.getItem('maaref_restaurant_checkout_cart') || 'null'));
  assert.equal(saved?.restaurantId, expected.restaurantId);
  assert.equal(saved?.restaurantName, expected.restaurantName);
  assert.equal(saved?.restaurantCity, expected.restaurantCity);
  assert.deepEqual(saved?.items, expected.items);

  // Verify that the destination page consumes the exact snapshot from this same browser session.
  await page.locator('#restaurantTitle').waitFor({ state: 'visible' });
  assert.match(await page.locator('#restaurantTitle').innerText(), /مطعم اختبار المتصفح/);
  assert.match(await page.locator('#cartLines').innerText(), /وجبة اختبار المتصفح/);
  assert.match(await page.locator('#cartLines').innerText(), /2/);
  assert.match(await page.locator('#cartTotal').innerText(), /١٧٠|170/);
  await page.locator('#authCard').waitFor({ state: 'visible' });
  assert.equal(await page.locator('#checkoutForm').isVisible(), false,
    'checkout form must remain hidden until a real customer session exists');
  assert.deepEqual(pageErrors, [], 'customer cart handoff and checkout rendering must not throw browser runtime errors');

  console.log(JSON.stringify({
    result: 'PASS',
    scope: 'customer click → session cart snapshot → checkout navigation → checkout render',
    restaurant: saved.restaurantName,
    itemCount: saved.items.length,
    quantity: saved.items[0].quantity,
    total: saved.items.reduce((sum, item) => sum + item.lineTotal, 0),
    externalRequestsBlocked: externalAttempts.length,
    runtimeErrors: pageErrors.length
  }, null, 2));
} finally {
  await context.close();
  await browser.close();
}
