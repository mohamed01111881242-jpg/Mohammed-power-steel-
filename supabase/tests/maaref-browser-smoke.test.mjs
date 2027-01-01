import assert from 'node:assert/strict';
import { createServer } from 'node:http';
import { readFile } from 'node:fs/promises';
import { extname, resolve, sep } from 'node:path';
import { chromium } from 'playwright';

const root = process.cwd();
const mime = {
  '.html': 'text/html; charset=utf-8',
  '.css': 'text/css; charset=utf-8',
  '.js': 'text/javascript; charset=utf-8',
  '.svg': 'image/svg+xml',
  '.png': 'image/png',
  '.jpg': 'image/jpeg',
  '.webp': 'image/webp'
};

const supabaseStub = String.raw`
window.supabase = {
  createClient: () => {
    const query = (table) => {
      const builder = {
        select() { return this; }, insert() { return this; }, update() { return this; },
        delete() { return this; }, upsert() { return this; }, eq() { return this; },
        neq() { return this; }, in() { return this; }, is() { return this; },
        gt() { return this; }, gte() { return this; }, lt() { return this; }, lte() { return this; },
        like() { return this; }, ilike() { return this; }, contains() { return this; }, overlaps() { return this; },
        not() { return this; }, or() { return this; }, textSearch() { return this; },
        order() { return this; }, limit() { return this; }, range() { return this; },
        match() { return this; }, filter() { return this; },
        single() { return Promise.resolve({ data: null, error: null }); },
        maybeSingle() { return Promise.resolve({ data: null, error: null }); },
        then(resolve, reject) {
          const data = table === 'memberships' && window.__MAAREF_TEST_SESSION
            ? [{
                organization_id: '00000000-0000-4000-8000-000000000101',
                member_role: 'owner',
                organizations: {
                  id: '00000000-0000-4000-8000-000000000101',
                  name: 'مطعم اختبار',
                  account_type: 'restaurant',
                  city: 'العبور'
                }
              }]
            : table === 'marketplace_products' && window.__MAAREF_CUSTOMER_TEST_SESSION
              ? [{
                  id: '00000000-0000-4000-8000-000000000303',
                  title: 'منتج اختبار المفضلة',
                  description: 'منتج تجريبي',
                  category: 'اختبار',
                  price_egp: 25,
                  compare_at_price_egp: null,
                  image_url: null,
                  stock_quantity: 5,
                  created_at: '2027-01-01T00:00:00.000Z',
                  organizations: { name: 'نشاط اختبار', city: 'العبور' }
                }]
              : [];
          return Promise.resolve({ data, error: null }).then(resolve, reject);
        }
      };
      return builder;
    };
    return {
      auth: {
        getSession: async () => ({
          data: {
            session: window.__MAAREF_TEST_SESSION || window.__MAAREF_CUSTOMER_TEST_SESSION
              ? { user: { id: window.__MAAREF_CUSTOMER_TEST_SESSION ? '00000000-0000-4000-8000-000000000404' : '00000000-0000-4000-8000-000000000202', email: window.__MAAREF_CUSTOMER_TEST_SESSION ? 'customer-test@example.invalid' : 'restaurant-test@example.invalid' } }
              : null
          },
          error: null
        }),
        getUser: async () => ({ data: { user: null }, error: null }),
        onAuthStateChange: () => ({ data: { subscription: { unsubscribe() {} } } }),
        signInWithPassword: async () => ({ data: { user: null, session: null }, error: null }),
        signUp: async () => ({ data: { user: null, session: null }, error: null }),
        signOut: async () => ({ error: null })
      },
      from: (table) => query(table),
      rpc: async (name, args) => {
        window.__MAAREF_RPC_CALLS = window.__MAAREF_RPC_CALLS || [];
        window.__MAAREF_RPC_CALLS.push({ name, args });
        return { data: null, error: null };
      },
      channel: () => ({ on() { return this; }, subscribe() { return this; } }),
      removeChannel() {},
      storage: { from: () => ({
        upload: async () => ({ data: { path: 'mock' }, error: null }),
        getPublicUrl: () => ({ data: { publicUrl: '' } })
      }) }
    };
  }
};
`;
const server = createServer(async (req, res) => {
  try {
    const pathname = decodeURIComponent(new URL(req.url, 'http://127.0.0.1').pathname);
    const relative = pathname === '/' ? '/customer.html' : pathname;
    const file = resolve(root, '.' + relative);
    if (!file.startsWith(root + sep)) {
      res.writeHead(403).end('Forbidden');
      return;
    }
    const bytes = await readFile(file);
    res.writeHead(200, { 'content-type': mime[extname(file)] || 'application/octet-stream' });
    res.end(bytes);
  } catch {
    res.writeHead(404).end('Not found');
  }
});

await new Promise(resolveListen => server.listen(0, '127.0.0.1', resolveListen));
const address = server.address();
const base = 'http://127.0.0.1:' + address.port;
const browser = await chromium.launch({ headless: true, args: ['--no-sandbox'] });

try {
  for (const file of ['customer.html', 'restaurant.html', 'restaurant-checkout.html', 'courier.html']) {
    const page = await browser.newPage();
    const pageErrors = [];
    page.on('pageerror', error => pageErrors.push(error.message));
    // Keep this smoke test offline and read-only. No Supabase or third-party request is made.
    await page.route('https://**/*', route => {
      if (route.request().url().includes('@supabase/supabase-js')) {
        return route.fulfill({ status: 200, contentType: 'application/javascript', body: supabaseStub });
      }
      return route.abort();
    });
    if (file === 'restaurant.html' || file === 'restaurant-checkout.html') {
      await page.addInitScript(() => {
        window.__MAAREF_TEST_SESSION = true;
        window.__MAAREF_RPC_CALLS = [];
      });
    }
    if (file === 'customer.html') {
      await page.addInitScript(() => {
        window.__MAAREF_CUSTOMER_TEST_SESSION = true;
        window.__MAAREF_RPC_CALLS = [];
      });
    }
    await page.goto(base + '/' + file, { waitUntil: 'domcontentloaded' });
    await page.locator('body').waitFor({ state: 'visible' });
    const text = await page.locator('body').innerText();
    assert.ok(text.trim().length > 20, file + ' should render a real page body');
    assert.deepEqual(pageErrors, [], file + ' should not throw uncaught browser exceptions');
    if (file === 'customer.html') {
      const search = page.locator('#searchInput');
      await search.fill('مطاعم');
      const suggestions = page.locator('#maarefSearchSuggestions');
      await suggestions.waitFor({ state: 'visible' });
      const options = suggestions.locator('[role="option"]');
      assert.ok(await options.count() > 0, 'customer smart search should return matching sector suggestions without backend data');
      await search.press('ArrowDown');
      assert.equal(await options.first().getAttribute('aria-selected'), 'true', 'ArrowDown should select the first accessible suggestion');
      assert.equal(await search.getAttribute('aria-expanded'), 'true', 'suggestions should expose expanded state to assistive technology');
      await search.press('Escape');
      await suggestions.waitFor({ state: 'hidden' });
      assert.equal(await search.getAttribute('aria-expanded'), 'false', 'Escape should close suggestions and reset expanded state');
      await search.fill('م');
      await suggestions.waitFor({ state: 'hidden' });
      const favoriteList = page.locator('#marketplaceProductList');
      // The marketplace lives inside a collapsed customer-fold <details>.
      // Open the real containing section before interacting with its controls.
      const favoriteSection = page.locator('#deferredSupplierCatalog');
      // This catalog is intentionally hidden in the launch UI. Reveal it only in this isolated smoke test.
      await page.addStyleTag({ content: '#deferredSupplierCatalog{display:block!important}' });
      await favoriteSection.locator('summary').click();
      await favoriteList.waitFor({ state: 'visible' });
      await page.waitForFunction(() => document.querySelector('#marketplaceProductList')?.textContent.includes('منتج اختبار المفضلة'));
      const favoriteButton = favoriteList.locator('[data-favorite-product="00000000-0000-4000-8000-000000000303"]');
      await favoriteButton.click();
      await page.waitForFunction(() => (window.__MAAREF_RPC_CALLS || []).some(call => call.name === 'save_customer_marketplace_product_favorite'));
      assert.match(await favoriteList.innerText(), /محفوظ في المفضلة/, 'signed-in customer can save a product favorite through the account RPC');
      await favoriteList.locator('[data-favorite-product="00000000-0000-4000-8000-000000000303"]').click();
      await page.waitForFunction(() => (window.__MAAREF_RPC_CALLS || []).some(call => call.name === 'delete_customer_marketplace_product_favorite'));
    }
    if (file === 'restaurant.html') {
      await page.locator('#app').waitFor({ state: 'visible' });
      await page.locator('#ordersList').waitFor({ state: 'attached' });
      await page.locator('#menuList').waitFor({ state: 'attached' });
      await page.locator('#menuForm').waitFor({ state: 'attached' });
      const menuNav = page.locator('[data-page="menu"]');
      await menuNav.click();
      await page.locator('#menu').waitFor({ state: 'visible' });
      assert.ok(await page.locator('#saveMenu').isVisible(), 'restaurant menu editor should expose its save control after opening the menu workspace');
      await page.locator('#menuName').fill('اختبار صنف');
      await page.locator('#menuCategory').fill('اختبارات');
      await page.locator('#menuPrice').fill('25');
      assert.equal(await page.locator('#menuName').inputValue(), 'اختبار صنف', 'menu form should accept an item name');
      assert.equal(await page.locator('#menuPrice').inputValue(), '25', 'menu form should accept a numeric price');
    }
    if (file === 'courier.html') {
      await page.locator('#courierMobileNav, #courierThreeViewNav').first().waitFor({ state: 'attached' });
      await page.locator('#courierConnectionBanner').count();
      assert.ok(await page.locator('#courierOperations').count() > 0, 'courier operational workspace should be present');
    }
    if (file === 'restaurant-checkout.html') {
      await page.locator('#checkoutForm').waitFor({ state: 'visible' });
      await page.locator('#savedAddressBook').waitFor({ state: 'attached' });
      const confirmOrder = page.locator('#confirmOrder');
      assert.equal(await confirmOrder.isDisabled(), true, 'food checkout must remain disabled until the atomic release gate is approved');
      assert.match(await page.locator('#orderStatus').innerText(), /متوقف مؤقتًا/, 'checkout must explain why order submission is paused');
      await page.locator('#checkoutForm').evaluate(form => form.dispatchEvent(new Event('submit', { bubbles: true, cancelable: true })));
      assert.match(await page.locator('#orderStatus').innerText(), /لم يتم تنفيذ أي عملية حفظ/, 'blocked checkout must explain that no order data was written');
      assert.deepEqual(await page.evaluate(() => window.__MAAREF_RPC_CALLS), [], 'blocked checkout must not call any Supabase RPC');
    }
    await page.close();
  }
  process.stdout.write('Maaref Chromium smoke tests passed for customer, restaurant, checkout and courier pages.\n');
} finally {
  await browser.close();
  await new Promise(resolveClose => server.close(resolveClose));
}
