import assert from 'node:assert/strict';
import { chromium } from 'playwright';

const base = process.env.MAAREF_PREVIEW_URL || 'http://127.0.0.1:4173';
const browser = await chromium.launch({ headless: true });
const results = [];
const customerFixture = `<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"></head><body><script>window.supabase={createClient:()=>({auth:{getUser:async()=>({data:{user:null},error:null}),onAuthStateChange:()=>({data:{subscription:{unsubscribe(){}}}})}})};</script><script src="/maaref-support.js"></script></body></html>`;

try {
  for (const viewport of [
    { width: 1365, height: 900, label: 'desktop' },
    { width: 390, height: 844, label: 'mobile' }
  ]) {
    const context = await browser.newContext({ viewport });
    const page = await context.newPage();
    const errors = [];
    page.on('pageerror', e => errors.push(e.message));
    await page.route('**/customer.html', route => route.fulfill({ contentType: 'text/html', body: customerFixture }));

    await page.goto(base + '/app.html', { waitUntil: 'domcontentloaded' });
    const frame = page.locator('#serviceFrame');
    await page.locator('[data-view="support"]').click();
    await page.waitForFunction(() => document.querySelector('#serviceFrame')?.getAttribute('src')?.includes('#support-center'));
    await frame.contentFrame().locator('#maarefSupportShade.open').waitFor({ state: 'visible', timeout: 15000 });
    await frame.contentFrame().locator('#maarefSupportCreate').click();
    const notice = await frame.contentFrame().locator('#maarefSupportNotice').textContent();
    assert.match(notice || '', /سجّل الدخول أولًا/, 'anonymous users must be asked to sign in');
    assert.equal(await frame.contentFrame().locator('#maarefSupportPanel').getAttribute('aria-label'), 'دعم معارف');
    assert.deepEqual(errors, [], 'unified app must not throw browser errors');
    results.push({ viewport: viewport.label, unifiedAppOpensSupport: true, anonymousTicketBlocked: true, notice });
    await context.close();
  }

  const context = await browser.newContext({ viewport: { width: 390, height: 844 } });
  const direct = await context.newPage();
  const directErrors = [];
  direct.on('pageerror', e => directErrors.push(e.message));
  await direct.route('**/customer.html', route => route.fulfill({ contentType: 'text/html', body: customerFixture }));
  await direct.goto(base + '/customer.html#support-center', { waitUntil: 'domcontentloaded' });
  await direct.locator('#maarefSupportShade.open').waitFor({ state: 'visible', timeout: 10000 });
  assert.deepEqual(directErrors, [], 'direct support route must not throw browser errors');
  results.push({ viewport: 'direct-mobile', directSupportLinkOpens: true, runtimeErrors: directErrors.length });
  await context.close();

  console.log(JSON.stringify({
    result: 'PASS',
    scope: 'support route integration plus the real support widget script; isolated customer fixture and mocked auth; no backend calls or production writes',
    results
  }, null, 2));
} finally {
  await browser.close();
}
