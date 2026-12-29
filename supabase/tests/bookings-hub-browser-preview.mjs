import { chromium } from 'playwright';
import assert from 'node:assert/strict';

const browser = await chromium.launch({ headless: true });
const page = await browser.newPage({ viewport: { width: 390, height: 844 } });
const errors = [];
page.on('pageerror', e => errors.push(e.message));

await page.route('https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2', route => {
  if (page.url().includes('blockcdn=1')) return route.abort();
  return route.fulfill({ status: 200, contentType: 'application/javascript', body: `
    (() => {
      const state = { session: null, listener: null };
      window.supabase = { createClient: () => ({
        auth: {
          getSession: async () => ({ data: { session: state.session }, error: null }),
          onAuthStateChange: (event, cb) => { state.listener = cb; return { data: { subscription: { unsubscribe() {} } } }; },
          signInWithPassword: async ({ email, password }) => {
            if (email !== 'owner@example.test' || password !== 'preview-only-password') {
              return { error: { message: 'Invalid login credentials' } };
            }
            state.session = { user: { id: 'owner-test' } };
            state.listener?.('SIGNED_IN', state.session);
            return { error: null };
          },
          signOut: async () => { state.session = null; state.listener?.('SIGNED_OUT', null); return { error: null }; }
        },
        rpc: async (name) => {
          if (name === 'admin_list_temp_courier_bookings' && location.search.includes('denycourier=1')) {
            return { data: null, error: { message: 'غير مصرح: إدارة المنصة فقط' } };
          }
          if (name === 'admin_list_temp_courier_bookings') return { data: [{ status: 'open' }], error: null };
          if (name === 'admin_check_platform_permission' && location.search.includes('denybus=1')) {
            return { data: false, error: null };
          }
          if (name === 'bus_admin_list_cases' && location.search.includes('denybus=1')) {
            return { data: null, error: { message: 'permission denied' } };
          }
          return { data: true, error: null };
        },
        from: () => ({ select: async () => ({ count: 2, error: null }) })
      }) };
    })();
  ` });
});

await page.goto('http://127.0.0.1:4173/bookings-admin.html?blockcdn=1');
assert.equal(await page.locator('#dashboard').isHidden(), true, 'dashboard must stay hidden if the auth client fails to load');
assert.equal(await page.locator('#auth').isVisible(), true);
assert.match(await page.locator('#authMsg').innerText(), /تعذر تحميل خدمة تسجيل الدخول/);
assert.equal(await page.locator('#login button[type=submit]').isDisabled(), true, 'login must remain disabled without the auth client');

await page.goto('http://127.0.0.1:4173/bookings-admin.html');
await assert.equal(await page.locator('#dashboard').isHidden(), true, 'dashboard must remain hidden before auth');
await assert.equal(await page.locator('#auth').isVisible(), true);
await page.locator('#email').fill('owner@example.test');
await page.locator('#password').fill('wrong-password');
await page.locator('#login button[type=submit]').click();
await assert.equal(await page.locator('#dashboard').isHidden(), true, 'invalid credentials must not reveal the dashboard');
assert.match(await page.locator('#authMsg').innerText(), /Invalid login credentials/);
await page.locator('#password').fill('preview-only-password');
await page.locator('#login button[type=submit]').click();
await page.waitForFunction(() => document.querySelector('#dashboard')?.hidden === false);
await page.waitForFunction(() => document.querySelector('#tempTotal')?.textContent !== '—');
assert.equal(await page.locator('#tempTotal').innerText(), '١');
assert.equal(await page.locator('#busTotal').innerText(), '٢');
assert.equal(await page.locator('#dashboard button').count(), 2, 'only refresh and logout controls should be present');
await page.locator('#logout').click();
await assert.equal(await page.locator('#dashboard').isHidden(), true, 'dashboard must hide after logout');

// A denied bus permission must not suppress the independently authorized courier source.
await page.goto('http://127.0.0.1:4173/bookings-admin.html?denybus=1');
await page.locator('#email').fill('owner@example.test');
await page.locator('#password').fill('preview-only-password');
await page.locator('#login button[type=submit]').click();
await page.waitForFunction(() => document.querySelector('#dashboard')?.hidden === false);
await page.waitForFunction(() => document.querySelector('#tempTotal')?.textContent !== '—');
assert.equal(await page.locator('#tempTotal').innerText(), '١', 'authorized courier source should still load');
assert.equal(await page.locator('#busTotal').innerText(), '—', 'unauthorized bus count must stay hidden');
assert.match(await page.locator('#busAccess').innerText(), /لا توجد صلاحية/);

// If the courier RPC rejects the signed-in admin, the authorized bus source still loads.
await page.goto('http://127.0.0.1:4173/bookings-admin.html?denycourier=1');
await page.locator('#email').fill('owner@example.test');
await page.locator('#password').fill('preview-only-password');
await page.locator('#login button[type=submit]').click();
await page.waitForFunction(() => document.querySelector('#dashboard')?.hidden === false);
await page.waitForFunction(() => document.querySelector('#busTotal')?.textContent !== '—');
assert.equal(await page.locator('#tempTotal').innerText(), '—', 'denied courier data must remain hidden');
assert.match(await page.locator('#tempAccess').innerText(), /غير مصرح/);
assert.equal(await page.locator('#busTotal').innerText(), '٢', 'authorized bus source should still load');

await page.goto('http://127.0.0.1:4173/bookings.html');
assert.equal(await page.getByRole('heading', { name: 'مركز حجوزات معارف' }).count(), 1);
assert.equal(await page.getByRole('link', { name: 'افتح حجوزات الأتوبيسات' }).getAttribute('href'), './bus.html');
assert.equal(await page.getByRole('heading', { name: 'حجوزات الصالونات' }).count(), 1, 'salon booking must be discoverable in the hub');
const salonCard = page.locator('.card').filter({ has: page.getByRole('heading', { name: 'حجوزات الصالونات' }) });
assert.equal(await salonCard.locator('.action.disabled[aria-disabled="true"]').count(), 1, 'salon booking must remain disabled until its backend and acceptance tests exist');
assert.equal(await page.getByText('قيد التطوير والاختبار').count(), 1);
assert.equal(await page.locator('a.disabled').count(), 0, 'planned services must not expose disabled anchors that can be mistaken for links');
assert.equal(await page.locator('.action.disabled[aria-disabled="true"]').count(), 7, 'all seven planned service actions must remain non-interactive');
assert.deepEqual(errors, [], 'browser console should have no uncaught page errors');
await browser.close();
console.log('Bookings hub mobile browser smoke tests passed.');
