import assert from 'node:assert/strict';
import { chromium } from 'playwright';

const base = process.env.MAAREF_PREVIEW_URL || 'http://127.0.0.1:4173';
const browser = await chromium.launch({ headless: true });
const checks = [];

try {
  for (const viewport of [
    { width: 1365, height: 900, label: 'desktop' },
    { width: 390, height: 844, label: 'mobile' }
  ]) {
    const context = await browser.newContext({ viewport });
    const page = await context.newPage();
    const errors = [];
    page.on('pageerror', error => errors.push(error.message));

    await page.route('https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2', route => route.fulfill({
      status: 200,
      contentType: 'application/javascript',
      body: `window.supabase = {
        createClient() {
          return {
            auth: {
              getSession: async () => ({
                data: { session: new URLSearchParams(window.location.search).get('scenario') === 'unauthorized'
                  ? { user: { id: 'synthetic-unauthorized-user' } } : null },
                error: null
              }),
              getUser: async () => ({ data: { user: null }, error: null }),
              onAuthStateChange: () => ({ data: { subscription: { unsubscribe() {} } } })
            },
            rpc: async () => ({ data: null, error: null }),
            from() {
              const q = {
                select() { return q; }, eq() { return q; }, in() { return q; },
                order() { return q; }, limit() { return q; },
                then(resolve, reject) { return Promise.resolve({ data: [], error: null }).then(resolve, reject); }
              };
              return q;
            }
          };
        }
      };`
    }));
    await page.route('https://*.supabase.co/**', route => route.abort());

    const response = await page.goto(base + '/admin.html', { waitUntil: 'domcontentloaded', timeout: 30000 });
    assert.equal(response?.status(), 200);
    await page.waitForFunction(() => document.body.classList.contains('owner-auth-locked'));
    await page.locator('#cloudAuthCard').waitFor({ state: 'visible' });
    await page.locator('#adminEmail').waitFor({ state: 'visible' });
    await page.locator('#adminPassword').waitFor({ state: 'visible' });
    await page.locator('#adminSignInBtn').waitFor({ state: 'visible' });

    const state = await page.evaluate(() => ({
      locked: document.body.classList.contains('owner-auth-locked'),
      loginCardVisible: document.querySelector('#cloudAuthCard').getClientRects().length > 0,
      sidebarVisible: document.querySelector('.app > .side').getClientRects().length > 0,
      topbarVisible: document.querySelector('.main > .top').getClientRects().length > 0,
      subnavVisible: document.querySelector('#adminSubnav').getClientRects().length > 0,
      homeVisible: document.querySelector('#home').getClientRects().length > 0,
      rtl: document.documentElement.dir === 'rtl'
    }));
    assert.equal(state.locked, true);
    assert.equal(state.loginCardVisible, true);
    assert.equal(state.sidebarVisible, false);
    assert.equal(state.topbarVisible, false);
    assert.equal(state.subnavVisible, false);
    assert.equal(state.homeVisible, false);
    assert.equal(state.rtl, true);
    assert.deepEqual(errors, [], 'owner login page must not throw browser errors');

    checks.push({ viewport: viewport.label, loginOnly: true, dashboardHidden: true });
    await context.close();
  }

  // A valid Supabase session is not enough: an account without the owner RPC
  // result must still see only the login card.
  {
    const context = await browser.newContext({ viewport: { width: 390, height: 844 } });
    const page = await context.newPage();
    const errors = [];
    page.on('pageerror', error => errors.push(error.message));
    await page.route('https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2', route => route.fulfill({
      status: 200,
      contentType: 'application/javascript',
      body: `window.supabase = {
        createClient() {
          return {
            auth: {
              getSession: async () => ({ data: { session: { user: { id: 'synthetic-unauthorized-user' } } }, error: null }),
              getUser: async () => ({ data: { user: { id: 'synthetic-unauthorized-user' } }, error: null }),
              onAuthStateChange: () => ({ data: { subscription: { unsubscribe() {} } } })
            },
            rpc: async () => ({ data: null, error: null }),
            from() {
              const q = {
                select() { return q; }, eq() { return q; }, in() { return q; },
                order() { return q; }, limit() { return q; },
                then(resolve, reject) { return Promise.resolve({ data: [], error: null }).then(resolve, reject); }
              };
              return q;
            }
          };
        }
      };`
    }));
    await page.route('https://*.supabase.co/**', route => route.abort());
    const response = await page.goto(base + '/admin.html?scenario=unauthorized', { waitUntil: 'domcontentloaded', timeout: 30000 });
    assert.equal(response?.status(), 200);
    await page.waitForFunction(() => document.body.classList.contains('owner-auth-locked'));
    await page.waitForFunction(() => document.querySelector('#cloudAuthStatus')?.textContent.includes('غير معتمد كمالك'));
    const state = await page.evaluate(() => ({
      locked: document.body.classList.contains('owner-auth-locked'),
      loginCardVisible: document.querySelector('#cloudAuthCard').getClientRects().length > 0,
      sidebarVisible: document.querySelector('.app > .side').getClientRects().length > 0,
      homeVisible: document.querySelector('#home').getClientRects().length > 0,
      status: document.querySelector('#cloudAuthStatus').textContent
    }));
    assert.equal(state.locked, true);
    assert.equal(state.loginCardVisible, true);
    assert.equal(state.sidebarVisible, false);
    assert.equal(state.homeVisible, false);
    assert.match(state.status, /غير معتمد كمالك/);
    assert.deepEqual(errors, [], 'unauthorized authenticated session must not throw browser errors');
    checks.push({ viewport: 'mobile', session: 'authenticated-non-owner', loginOnly: true, dashboardHidden: true });
    await context.close();
  }


  // An authenticated owner must pass the server RPC before the dashboard becomes visible.
  {
    const context = await browser.newContext({ viewport: { width: 1365, height: 900 } });
    const page = await context.newPage();
    const errors = [];
    page.on('pageerror', error => errors.push(error.message));
    await page.route('https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2', route => route.fulfill({
      status: 200,
      contentType: 'application/javascript',
      body: `window.supabase = {
        createClient() {
          const query = new Proxy({}, {
            get(_target, property) {
              if (property === 'then') return (resolve, reject) =>
                Promise.resolve({ data: [], error: null, count: 0 }).then(resolve, reject);
              return () => query;
            }
          });
          return {
            auth: {
              getSession: async () => ({ data: { session: { user: { id: 'synthetic-owner-user' } } }, error: null }),
              getUser: async () => ({ data: { user: { id: 'synthetic-owner-user' } }, error: null }),
              onAuthStateChange: () => ({ data: { subscription: { unsubscribe() {} } } })
            },
            rpc: async (name) => name === 'get_platform_subscription_dashboard'
              ? ({ data: { authorized: true }, error: null })
              : ({ data: [], error: null }),
            from: () => query
          };
        }
      };`
    }));
    await page.route('https://*.supabase.co/**', route => route.abort());
    const response = await page.goto(base + '/admin.html?scenario=authorized-owner', { waitUntil: 'domcontentloaded', timeout: 30000 });
    assert.equal(response?.status(), 200);
    await page.waitForFunction(() => !document.body.classList.contains('owner-auth-locked'));
    const state = await page.evaluate(() => ({
      locked: document.body.classList.contains('owner-auth-locked'),
      loginCardHidden: document.querySelector('#cloudAuthCard').classList.contains('hidden'),
      sidebarVisible: document.querySelector('.app > .side').getClientRects().length > 0,
      topbarVisible: document.querySelector('.main > .top').getClientRects().length > 0,
      homeVisible: document.querySelector('#home').getClientRects().length > 0,
      status: document.querySelector('#cloudAuthStatus').textContent
    }));
    assert.equal(state.locked, false);
    assert.equal(state.loginCardHidden, true);
    assert.equal(state.sidebarVisible, true);
    assert.equal(state.topbarVisible, true);
    assert.equal(state.homeVisible, true);
    assert.match(state.status, /تم التحقق من صلاحية مالك المنصة بنجاح/);
    assert.deepEqual(errors, [], 'authorized owner preview must not throw browser errors');
    checks.push({ viewport: 'desktop', session: 'authenticated-owner', loginOnly: false, dashboardVisible: true });
    await context.close();
  }

  console.log(JSON.stringify({
    result: 'PASS',
    scope: 'read-only owner login gate; mocked Supabase client; hosted Supabase requests blocked; no credentials or production writes',
    checks
  }, null, 2));
} finally {
  await browser.close();
}
