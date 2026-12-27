import assert from 'node:assert/strict';
import { chromium } from 'playwright';

const base = process.env.MAAREF_PREVIEW_URL || 'http://127.0.0.1:4173';
const browser = await chromium.launch({ headless: true });
const results = [];

const mockSupabase = `
window.supabase = {
  createClient: () => ({
    auth: {
      getUser: async () => ({ data: { user: null }, error: null }),
      onAuthStateChange: () => ({ data: { subscription: { unsubscribe() {} } } })
    },
    from: () => ({
      select() { return this; },
      eq() { return this; },
      order() { return this; },
      limit: async () => ({ data: [], error: null })
    }),
    rpc: async () => ({ data: [], error: null })
  })
};
`;

try {
  for (const viewport of [
    { width: 1365, height: 900, label: 'desktop' },
    { width: 390, height: 844, label: 'mobile' }
  ]) {
    const context = await browser.newContext({ viewport });
    await context.addInitScript(mockSupabase);
    const page = await context.newPage();
    const errors = [];
    page.on('pageerror', e => errors.push(e.message));
    await page.route('https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2', route => route.fulfill({ contentType: 'application/javascript', body: mockSupabase }));
    await page.route('**/customer.html', route => route.fulfill({ contentType: 'text/html', body: customerFixture }));

    await page.goto(base + '/app.html', { waitUntil: 'domcontentloaded' });
    const frame = page.locator('#serviceFrame');
    await page.locator('[data-view="support"]').click();
    await page.waitForFunction(() => {
      const frame = document.querySelector('#serviceFrame');
      return frame?.getAttribute('src')?.includes('#support-center');
    });
    await frame.contentFrame().locator('#maarefSupportShade.open').waitFor({ state: 'visible', timeout: 15000 }).catch(async error => { throw new Error('Support modal did not open. iframe=' + (await frame.getAttribute('src')) + '; iframeErrors=' + JSON.stringify(errors) + '; cause=' + error.message); });
    await frame.contentFrame().locator('#maarefSupportCreate').click();
    const notice = await frame.contentFrame().locator('#maarefSupportNotice').textContent();
    assert.match(notice || '', /سجّل الدخول أولًا/, 'anonymous users must be asked to sign in');
    const panel = await frame.contentFrame().locator('#maarefSupportPanel').getAttribute('aria-label');
    assert.equal(panel, 'دعم معارف');
    results.push({ viewport: viewport.label, unifiedAppOpensSupport: true, anonymousTicketBlocked: true, notice });
    await context.close();
  }

  const context = await browser.newContext({ viewport: { width: 390, height: 844 } });
  await context.addInitScript(mockSupabase);
  const direct = await context.newPage();
  const directErrors = [];
  direct.on('pageerror', e => directErrors.push(e.message));
  await direct.route('https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2', route => route.fulfill({ contentType: 'application/javascript', body: mockSupabase }));
  await direct.route('**/customer.html', route => route.fulfill({ contentType: 'text/html', body: customerFixture }));
  await direct.goto(base + '/customer.html#support-center', { waitUntil: 'domcontentloaded' });
  await direct.locator('#maarefSupportShade.open').waitFor({ state: 'visible', timeout: 10000 });
  assert.deepEqual(directErrors, [], 'direct support route must not throw browser errors');
  results.push({ viewport: 'direct-mobile', directSupportLinkOpens: true, runtimeErrors: directErrors.length });
  await context.close();

  console.log(JSON.stringify({
    result: 'PASS',
    scope: 'support navigation and anonymous-user guard only; customer page isolated with the real support widget script and mocked auth; no backend calls or production writes',
    results
  }, null, 2));
} finally {
  await browser.close();
}
