import assert from 'node:assert/strict';
import { chromium } from 'playwright';

const base = process.env.MAAREF_PREVIEW_URL || 'http://127.0.0.1:4173';
const routes = [
  { path: '/index.html', label: 'public-home' },
  { path: '/app.html', label: 'unified-app' },
  { path: '/workspaces.html', label: 'workspaces' },
  { path: '/customer.html', label: 'customer' },
  { path: '/provider.html', label: 'provider' },
  { path: '/courier.html', label: 'courier' },
  { path: '/bus.html', label: 'bus' },
  { path: '/admin.html', label: 'owner-login' }
];
const browser = await chromium.launch({ headless: true });
const results = [];
try {
  for (const viewport of [{ width: 1365, height: 900, label: 'desktop' }, { width: 390, height: 844, label: 'mobile' }]) {
    const context = await browser.newContext({ viewport });
    const page = await context.newPage();
    const runtimeErrors = [];
    page.on('pageerror', error => runtimeErrors.push(error.message));
    await page.route('https://llkxjglbxxsrhagjfhqx.supabase.co/**', route => route.abort());
    for (const route of routes) {
      const response = await page.goto(base + route.path, { waitUntil: 'domcontentloaded', timeout: 30000 });
      assert.equal(response?.status(), 200, route.label + ' must load');
      await page.locator('body').waitFor({ state: 'visible' });
      const state = await page.evaluate(() => ({
        title: document.title.trim(),
        language: document.documentElement.lang,
        direction: document.documentElement.dir,
        bodyTextLength: (document.body.innerText || '').trim().length,
        bodyWidth: document.body.scrollWidth,
        viewportWidth: document.documentElement.clientWidth
      }));
      assert.ok(state.title.length > 0, route.label + ' has an empty document title');
      assert.equal(state.language, 'ar', route.label + ' language metadata');
      assert.equal(state.direction, 'rtl', route.label + ' direction metadata');
      assert.ok(state.bodyTextLength > 40, route.label + ' rendered an empty or nearly empty page');
      if (viewport.label === 'mobile') {
        assert.ok(state.viewportWidth > 0, route.label + ' has no mobile viewport');
      }
      await page.screenshot({ path: 'artifacts/portal-' + route.label + '-' + viewport.label + '.png', fullPage: true });
      results.push({ page: route.label, viewport: viewport.label, httpStatus: response.status(), title: state.title, visibleText: state.bodyTextLength, runtimeErrors: runtimeErrors.length });
    }
    await context.close();
  }
  console.log(JSON.stringify({ result: 'PASS', scope: 'local static portal rendering only; Supabase calls blocked; no authentication and no production writes', pages: routes.length, viewports: 2, results }, null, 2));
} finally { await browser.close(); }