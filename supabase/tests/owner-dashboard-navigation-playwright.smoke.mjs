import assert from 'node:assert/strict';
import { chromium } from 'playwright';

const base = process.env.MAAREF_PREVIEW_URL || 'http://127.0.0.1:4173';
const browser = await chromium.launch({ headless: true });
const results = [];

try {
  for (const viewport of [
    { width: 1365, height: 900, label: 'desktop' },
    { width: 390, height: 844, label: 'mobile' }
  ]) {
    const context = await browser.newContext({ viewport });
    const page = await context.newPage();
    const pageErrors = [];
    page.on('pageerror', error => pageErrors.push(error.message));
    await page.route('https://llkxjglbxxsrhagjfhqx.supabase.co/**', route => route.abort());

    const response = await page.goto(base + '/admin.html', { waitUntil: 'domcontentloaded', timeout: 30000 });
    assert.equal(response?.status(), 200, 'owner dashboard must load');
    await page.waitForFunction(() => typeof window.go === 'function', null, { timeout: 15000 });

    const audit = await page.evaluate(() => {
      // The login-gate test is separate. Here we deliberately unlock only the local
      // static preview so navigation targets can be audited without authenticating.
      document.body.classList.remove('owner-auth-locked');
      const buttons = [...document.querySelectorAll('#adminSubnav button[data-page]')];
      const ids = buttons.map(button => button.dataset.page);
      const duplicates = ids.filter((id, index) => ids.indexOf(id) !== index);
      const missing = [...new Set(ids)].filter(id => {
        const target = document.getElementById(id);
        return !target || !target.classList.contains('page');
      });
      const navigation = [];
      for (const id of [...new Set(ids)]) {
        const target = document.getElementById(id);
        if (!target || !target.classList.contains('page')) continue;
        window.go(id);
        navigation.push({
          id,
          targetExists: true,
          targetActive: target.classList.contains('active'),
          onlyOnePageActive: document.querySelectorAll('.page.active').length === 1,
          selectedButtonActive: buttons.some(button => button.dataset.page === id && button.classList.contains('active'))
        });
      }
      return {
        navButtonCount: buttons.length,
        uniquePageCount: new Set(ids).size,
        duplicates,
        missing,
        navigation,
        loginCardHiddenAfterUnlock: getComputedStyle(document.querySelector('#cloudAuthCard')).display === 'none'
      };
    });

    assert.deepEqual(audit.duplicates, [], 'admin navigation must not contain duplicate page routes');
    assert.deepEqual(audit.missing, [], 'every admin navigation item must resolve to a real page section');
    assert.equal(audit.navigation.length, audit.uniquePageCount, 'every unique route must be exercised');
    for (const route of audit.navigation) {
      assert.equal(route.targetActive, true, route.id + ' must become the active page');
      assert.equal(route.onlyOnePageActive, true, route.id + ' must be the only active page');
      assert.equal(route.selectedButtonActive, true, route.id + ' must activate its navigation item');
    }
    assert.deepEqual(pageErrors, [], 'admin navigation produced browser runtime errors');
    await page.screenshot({ path: 'artifacts/owner-admin-navigation-' + viewport.label + '.png', fullPage: true });
    results.push({ viewport: viewport.label, ...audit, runtimeErrors: pageErrors.length });
    await context.close();
  }

  console.log(JSON.stringify({
    result: 'PASS',
    scope: 'local static owner navigation routing only; no authentication; Supabase calls blocked; no writes',
    results
  }, null, 2));
} finally {
  await browser.close();
}
