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


    // Verify signed-out entry points stay at their login gates; all backend calls are blocked.
    await page.goto(base + '/provider.html', { waitUntil: 'domcontentloaded' });
    await page.locator('#authCard').waitFor({ state: 'visible' });
    assert.equal(await page.locator('#workspace').isVisible(), false, 'provider workspace must remain hidden while signed out');
    await page.locator('#authEmail').waitFor({ state: 'visible' });
    await page.locator('#authPassword').waitFor({ state: 'visible' });
    results.push({ page: 'provider-auth-gate', viewport: viewport.label, loginVisible: true, workspaceHidden: true });

    await page.goto(base + '/courier.html', { waitUntil: 'domcontentloaded' });
    await page.locator('#authCard').waitFor({ state: 'visible' });
    assert.equal(await page.locator('#workspace').isVisible(), false, 'courier workspace must remain hidden while signed out');
    await page.locator('#signInCourier').waitFor({ state: 'visible' });
    await page.locator('#signUpCourier').waitFor({ state: 'visible' });
    results.push({ page: 'courier-auth-gate', viewport: viewport.label, loginVisible: true, workspaceHidden: true });

    await page.goto(base + '/bus.html', { waitUntil: 'domcontentloaded' });
    await page.locator('#authForm').waitFor({ state: 'visible' });
    assert.equal(await page.locator('#driverPanel').isVisible(), false, 'bus driver panel must remain hidden while signed out');
    await page.locator('#authEmail').waitFor({ state: 'visible' });
    await page.locator('#authPassword').waitFor({ state: 'visible' });
    results.push({ page: 'bus-auth-gate', viewport: viewport.label, loginVisible: true, driverPanelHidden: true });

    await page.goto(base + '/customer.html', { waitUntil: 'domcontentloaded' });
    const accountFold = page.locator('details.customer-fold').filter({ has: page.locator('#account') });
    await accountFold.locator('summary').click();
    await page.locator('#authEmail').waitFor({ state: 'visible' });
    await page.locator('#authPassword').waitFor({ state: 'visible' });
    results.push({ page: 'customer-auth-entry', viewport: viewport.label, accountSectionExpandable: true, emailPasswordFieldsVisible: true });

    // Exercise the unified app's actual navigation buttons and iframe targets.
    await page.goto(base + '/app.html', { waitUntil: 'domcontentloaded', timeout: 30000 });
    const appRoutes = {
      customer: './customer.html', provider: './provider.html', courier: './courier.html',
      bus: './bus.html', city: './obour.html', qafla: './qafla.html', support: './customer.html#customerInsights'
    };
    for (const [view, expectedSrc] of Object.entries(appRoutes)) {
      const button = page.locator('[data-view="' + view + '"]');
      await button.click();
      await page.waitForFunction(expected => document.querySelector('#serviceFrame')?.getAttribute('src') === expected, expectedSrc);
      await page.waitForFunction(() => {
        const frame = document.querySelector('#serviceFrame');
        try {
          return !!frame?.contentDocument &&
            frame.contentDocument.readyState === 'complete' &&
            (frame.contentDocument.body?.innerText || '').trim().length > 20;
        } catch { return false; }
      }, { timeout: 10000 }).catch(error => {
        throw new Error('unified app iframe did not render content for ' + view + ': ' + error.message);
      });
      assert.equal(await button.getAttribute('class').then(value => (value || '').split(/\\s+/).includes('active')), true,
        'unified app must mark the selected ' + view + ' navigation button active');
      results.push({ page: 'unified-app-navigation', viewport: viewport.label, view, iframeTarget: expectedSrc, iframeContentLoaded: true, activeState: true });
    }
    await page.screenshot({ path: 'artifacts/unified-app-navigation-' + viewport.label + '.png', fullPage: true });
    await context.close();
  }
  console.log(JSON.stringify({ result: 'PASS', scope: 'local static portal rendering only; Supabase calls blocked; no authentication and no production writes', pages: routes.length, viewports: 2, results }, null, 2));
} finally { await browser.close(); }