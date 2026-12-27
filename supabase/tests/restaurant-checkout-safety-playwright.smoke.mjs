import assert from 'node:assert/strict';
import { chromium } from 'playwright';

const base = process.env.MAAREF_PREVIEW_URL || 'http://127.0.0.1:4173';
const browser = await chromium.launch({ headless: true });
const results = [];

async function runCase(label, authenticated) {
  const context = await browser.newContext({ viewport: { width: 390, height: 844 } });
  const page = await context.newPage();
  const pageErrors = [];
  const externalAttempts = [];
  let rpcCalls = 0;
  page.on('pageerror', error => pageErrors.push(error.message));
  await page.addInitScript(({ authenticated }) => {
    sessionStorage.setItem('maaref_restaurant_checkout_cart', JSON.stringify({
      restaurantId: 'test-restaurant',
      restaurantName: 'مطعم اختبار محلي',
      items: [{ itemId: 'test-item', name: 'وجبة اختبار', variantName: 'عادي', quantity: 2, addons: [], lineTotal: 120 }]
    }));
    const auth = {
      getSession: async () => ({ data: { session: authenticated ? { user: { id: 'local-test-user', email: 'test@example.invalid' } } : null }, error: null }),
      signInWithPassword: async () => ({ data: null, error: { message: 'المصادقة معطلة في الاختبار المحلي' } }),
      signUp: async () => ({ data: { user: null, session: null }, error: { message: 'إنشاء الحساب معطل في الاختبار المحلي' } })
    };
    window.supabase = { createClient: () => ({
      auth,
      from: () => { const q = new Proxy({ then: (resolve, reject) => Promise.resolve({ data: [], error: null }).then(resolve, reject), maybeSingle: async () => ({ data: null, error: null }) }, { get: (t,k) => k in t ? t[k] : () => q }); return q; },
      rpc: async () => { rpcCalls++; return { data: null, error: { message: 'backend disabled' } }; }
    }) };
  }, { authenticated });
  await page.route('**/*', async route => {
    const url = new URL(route.request().url());
    if (url.hostname === '127.0.0.1' && url.port === '4173') return route.continue();
    externalAttempts.push({ origin: url.origin, method: route.request().method() });
    return route.abort();
  });

  try {
    const response = await page.goto(base + '/restaurant-checkout.html', { waitUntil: 'domcontentloaded', timeout: 30000 });
    assert.equal(response?.status(), 200, 'checkout page must load');
    await page.locator('#restaurantTitle').waitFor({ state: 'visible' });
    assert.match(await page.locator('#restaurantTitle').innerText(), /مطعم اختبار محلي/);
    assert.match(await page.locator('#cartLines').innerText(), /وجبة اختبار/);
    assert.match(await page.locator('#cartTotal').innerText(), /١٢٠|120/);

    if (authenticated) {
      await page.locator('#checkoutForm').waitFor({ state: 'visible' });
      assert.equal(await page.locator('#confirmOrder').isDisabled(), true, 'order confirmation must remain disabled while atomic release flag is false');
      assert.match(await page.locator('#orderStatus').innerText(), /متوقف مؤقتًا|مؤقتًا/);
    } else {
      await page.locator('#authCard').waitFor({ state: 'visible' });
      assert.equal(await page.locator('#checkoutForm').isVisible(), false, 'checkout form must remain hidden until signed in');
      await page.locator('#email').fill('fake@example.invalid');
      await page.locator('#password').fill('not-a-real-password');
      await page.locator('#signIn').click();
      await page.locator('#authStatus').waitFor({ state: 'visible' });
      assert.match(await page.locator('#authStatus').innerText(), /تعذر تسجيل الدخول|المصادقة معطلة/);
    }
    assert.deepEqual(pageErrors, [], 'checkout must not throw runtime errors in isolated preview');
    assert.equal(rpcCalls, 0, 'no RPC/write may be attempted in this safety test');
    results.push({ case: label, cartRendered: true, authGateCorrect: true, atomicOrderButtonFailClosed: authenticated, rpcCalls, runtimeErrors: pageErrors.length });
  } finally {
    await context.close();
  }
}

try {
  await runCase('signed-out customer', false);
  await runCase('signed-in test fixture', true);
  console.log(JSON.stringify({
    result: 'PASS',
    scope: 'local checkout UI safety only',
    backend: 'all external requests aborted; fake in-memory auth only; no credentials; no RPC; no order writes',
    results
  }, null, 2));
} finally {
  await browser.close();
}
