import assert from 'node:assert/strict';
import { chromium } from 'playwright';
import { mkdir } from 'node:fs/promises';

const base = process.env.MAAREF_PREVIEW_URL || 'http://127.0.0.1:4173';
await mkdir('artifacts', { recursive: true });
const browser = await chromium.launch({ headless: true });
const page = await browser.newPage({ viewport: { width: 390, height: 844 }, deviceScaleFactor: 1 });
const pageErrors = [];
page.on('pageerror', error => pageErrors.push(error.message));
try {
  const response = await page.goto(`${base}/provider.html`, { waitUntil: 'domcontentloaded', timeout: 30000 });
  assert.equal(response?.status(), 200, 'provider portal must load successfully');
  assert.match(await page.title(), /بوابة مقدم الخدمة/, 'provider portal title must be correct');
  await page.locator('#externalPartnerRequests').waitFor({ state: 'attached', timeout: 10000 });
  await page.locator('[data-provider-group="delivery"]').click();
  await page.waitForTimeout(250);
  const deliverySubnav = page.locator('[data-provider-subgroup="delivery"]');
  assert.equal(await deliverySubnav.count(), 1, 'delivery navigation group must exist');
  await page.screenshot({ path: 'artifacts/provider-mobile-preview.png', fullPage: true });
  const dimensions = await page.evaluate(() => ({ viewport: document.documentElement.clientWidth, document: document.documentElement.scrollWidth }));
  assert.ok(dimensions.document <= dimensions.viewport + 2, `mobile layout has horizontal overflow: ${JSON.stringify(dimensions)}`);
  assert.deepEqual(pageErrors, [], `browser runtime errors: ${pageErrors.join('; ')}`);
  console.log(JSON.stringify({ result: 'PASS', page: 'provider.html', viewport: '390x844', partnerInboxElement: true, deliveryNavigation: true, dimensions }, null, 2));
} finally {
  await browser.close();
}
