import assert from 'node:assert/strict';
import { chromium } from 'playwright';

const base = process.env.MAAREF_PREVIEW_URL || 'http://127.0.0.1:4173';
const pages = ['/customer.html', '/provider.html', '/courier.html', '/bus.html', '/obour.html', '/qafla.html'];
const browser = await chromium.launch({ headless: true });
const results = [];

try {
  for (const viewport of [
    { width: 1365, height: 900, label: 'desktop' },
    { width: 390, height: 844, label: 'mobile' }
  ]) {
    const context = await browser.newContext({ viewport });
    const page = await context.newPage();
    const blockedRequests = [];
    const pageErrors = [];
    page.on('pageerror', error => pageErrors.push(error.message));

    // Allow only the local static preview. This prevents auth, analytics, and all backend writes.
    await page.route('**/*', async route => {
      const url = new URL(route.request().url());
      if (url.hostname === '127.0.0.1' && url.port === '4173') return route.continue();
      blockedRequests.push({ url: url.origin, method: route.request().method() });
      return route.abort();
    });

    for (const path of pages) {
      const response = await page.goto(base + path, { waitUntil: 'domcontentloaded', timeout: 30000 });
      assert.equal(response?.status(), 200, path + ' must resolve in local preview');

      const audit = await page.evaluate(() => {
        const forms = [...document.forms].map((form, index) => {
          const controls = [...form.querySelectorAll('input,select,textarea,button')];
          const required = controls.filter(el => el.required).map(el => ({
            tag: el.tagName.toLowerCase(),
            type: el.type || '',
            name: el.name || '',
            id: el.id || ''
          }));
          const submitControls = controls.filter(el =>
            (el.tagName === 'BUTTON' && (!el.type || el.type === 'submit')) ||
            (el.tagName === 'INPUT' && el.type === 'submit')
          ).length;
          return {
            id: form.id || 'form-' + index,
            method: (form.method || 'get').toLowerCase(),
            requiredCount: required.length,
            required,
            submitControls,
            initiallyValid: form.checkValidity()
          };
        });
        return {
          forms,
          horizontalOverflow: document.documentElement.scrollWidth > document.documentElement.clientWidth + 2
        };
      });

      assert.equal(audit.horizontalOverflow, false, path + ' has horizontal overflow at ' + viewport.label);

      // Only exercise native validation when the form is already invalid.
      // No valid form is submitted; no data is entered and no backend request can pass.
      const beforeUrl = page.url();
      const invalidForms = await page.evaluate(() => {
        const invalid = [...document.forms].filter(form => !form.checkValidity());
        for (const form of invalid) form.requestSubmit();
        return invalid.map(form => form.id || 'unnamed-form');
      });
      await page.waitForTimeout(100);
      assert.equal(page.url(), beforeUrl, path + ' validation must not navigate');
      assert.deepEqual(pageErrors, [], path + ' produced browser runtime errors');

      results.push({
        path,
        viewport: viewport.label,
        httpStatus: response.status(),
        forms: audit.forms.length,
        requiredControls: audit.forms.reduce((sum, form) => sum + form.requiredCount, 0),
        invalidFormsExercised: invalidForms.length,
        navigationPrevented: true,
        horizontalOverflow: false
      });
    }
    assert.deepEqual(blockedRequests, [], 'unexpected non-local request attempted: ' + JSON.stringify(blockedRequests));
    await context.close();
  }

  console.log(JSON.stringify({
    result: 'PASS',
    scope: 'local static UI and native form validation only',
    backend: 'all non-local requests blocked; no credentials; no valid form submitted; no writes',
    results
  }, null, 2));
} finally {
  await browser.close();
}
