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
    // A deterministic in-memory Supabase stub keeps the UI bootable while all network access remains blocked.
    await page.addInitScript(() => {
      const query = () => {
        const q = {
          select: () => q, insert: () => q, update: () => q, upsert: () => q, delete: () => q,
          eq: () => q, neq: () => q, in: () => q, order: () => q, limit: () => q,
          maybeSingle: async () => ({ data: null, error: null }),
          single: async () => ({ data: null, error: null }),
          then: (resolve, reject) => Promise.resolve({ data: [], error: null }).then(resolve, reject)
        };
        return q;
      };
      const auth = {
        getSession: async () => ({ data: { session: null }, error: null }),
        getUser: async () => ({ data: { user: null }, error: null }),
        onAuthStateChange: () => ({ data: { subscription: { unsubscribe() {} } } }),
        signInWithPassword: async () => ({ data: { user: null, session: null }, error: { message: 'Test mode: authentication disabled' } }),
        signUp: async () => ({ data: { user: null, session: null }, error: { message: 'Test mode: authentication disabled' } }),
        signOut: async () => ({ error: null })
      };
      window.supabase = { createClient: () => ({
        auth, from: () => query(),
        rpc: async () => ({ data: null, error: { message: 'Test mode: backend disabled' } }),
        channel: () => ({ on() { return this; }, subscribe() { return this; }, unsubscribe() {} }),
        removeChannel: async () => ({})
      }) };
    });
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
      pageErrors.length = 0;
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
    // Every non-local request was aborted by the route above; record attempted origins for audit.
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
