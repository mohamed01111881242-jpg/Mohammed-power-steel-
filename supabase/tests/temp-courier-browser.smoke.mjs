import assert from 'node:assert/strict';
import { chromium } from 'playwright';

const base = process.env.MAAREF_PREVIEW_URL || 'http://127.0.0.1:4173';
const pages = ['customer.html', 'provider.html', 'admin.html', 'courier.html'];
const viewports = [
  { width: 1365, height: 900, label: 'desktop' },
  { width: 390, height: 844, label: 'mobile' }
];

const browser = await chromium.launch({ headless: true });
const results = [];

try {
  for (const path of pages) {
    for (const viewport of viewports) {
      const context = await browser.newContext({ viewport });
      const page = await context.newPage();
      const pageErrors = [];
      page.on('pageerror', error => pageErrors.push(error.message));

      // Use a harmless Supabase client stub; this smoke test must never touch hosted data.
      await page.route('https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2', route => route.fulfill({
        status: 200,
        contentType: 'application/javascript',
        body: `(() => {
          const empty = { data: [], error: null };
          const builder = () => {
            const q = {
              select() { return q; }, eq() { return q; }, neq() { return q; },
              in() { return q; }, order() { return q; }, limit() { return q; },
              range() { return q; }, maybeSingle() { return Promise.resolve({ data: null, error: null }); },
              single() { return Promise.resolve({ data: null, error: null }); },
              then(resolve, reject) { return Promise.resolve(empty).then(resolve, reject); }
            };
            return q;
          };
          window.supabase = {
            createClient() {
              return {
                auth: {
                  getSession: async () => ({ data: { session: null }, error: null }),
                  onAuthStateChange: () => ({ data: { subscription: { unsubscribe() {} } } })
                },
                rpc: async () => empty,
                from: () => builder()
              };
            }
          };
        })();`
      }));
      await page.route('https://*.supabase.co/**', route => route.abort());

      const response = await page.goto(base + '/' + path, { waitUntil: 'domcontentloaded', timeout: 30000 });
      assert.equal(response?.status(), 200, path + ' must load');
      const launcher = page.locator('#maarefTempCourierLauncher');
      await launcher.waitFor({ state: 'visible', timeout: 15000 });
      await launcher.click();

      const overlay = page.locator('#maarefTempCourierOverlay');
      await page.waitForFunction(() => document.querySelector('#maarefTempCourierOverlay')?.classList.contains('open'));
      assert.equal(await overlay.getAttribute('aria-modal'), 'true', path + ' must open an accessible modal');
      assert.match(await overlay.innerText(), /مندوبك بالمدة/);
      assert.match(await overlay.innerText(), /سجل الدخول أولًا لاستخدام الخدمة/);

      await page.locator('#maarefTempCourierClose').click();
      await page.waitForFunction(() => !document.querySelector('#maarefTempCourierOverlay')?.classList.contains('open'));
      assert.deepEqual(pageErrors.filter(message => /maarefTempCourier/i.test(message)), [],
        path + ' temporary-courier module must not throw browser errors');

      results.push({ page: path, viewport: viewport.label, launcherVisible: true, opensAndCloses: true });
      await context.close();
    }
  }

  console.log(JSON.stringify({
    result: 'PASS',
    scope: 'static preview only; mocked Supabase client; hosted Supabase requests blocked; no auth, writes, or production data',
    results
  }, null, 2));
} finally {
  await browser.close();
}
