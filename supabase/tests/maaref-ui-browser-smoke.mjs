import { chromium } from 'playwright';
import assert from 'node:assert/strict';
import fs from 'node:fs';

const base = process.env.MAAREF_PREVIEW_URL || 'http://127.0.0.1:4173';
fs.mkdirSync('artifacts', { recursive: true });
const browser = await chromium.launch({ headless: true });
try {
  const page = await browser.newPage({ viewport: { width: 390, height: 844 }, deviceScaleFactor: 1 });
  page.on('pageerror', () => {});
  await page.goto(base + '/customer.html', { waitUntil: 'domcontentloaded' });
  await page.locator('link[href*="maaref-theme.css"]').waitFor({ state: 'attached' });
  const customer = await page.evaluate(() => ({
    direction: document.documentElement.dir,
    lang: document.documentElement.lang,
    orange: getComputedStyle(document.documentElement).getPropertyValue('--maaref-orange').trim(),
    charcoal: getComputedStyle(document.documentElement).getPropertyValue('--maaref-charcoal').trim(),
    scripts: [...document.scripts].map(s => s.src).filter(Boolean),
    assistant: !!document.querySelector('#maarefAiWidget, #maarefAssistantLauncher, [data-maaref-assistant]'),
    temporaryCourierLauncher: !!document.querySelector('#maarefTempCourierLauncher'),
  }));
  assert.equal(customer.direction, 'rtl');
  assert.equal(customer.lang, 'ar');
  assert.equal(customer.orange.toUpperCase(), '#FF5A00');
  assert.equal(customer.charcoal.toUpperCase(), '#313131');
  assert.equal(customer.assistant, false);
  assert.equal(customer.temporaryCourierLauncher, false);
  assert.equal(customer.scripts.some(s => s.includes('maaref-ai-widget.js')), false);
  assert.equal(customer.scripts.some(s => s.includes('maaref-temp-courier.js')), false);
  assert.equal(customer.scripts.some(s => s.includes('maaref-chat.js')), true,
    'Support inbox must remain available independently of the assistant.');
  await page.screenshot({ path: 'artifacts/maaref-customer-mobile.png', fullPage: true });

  for (const route of ['/restaurant.html', '/business-tools.html']) {
    await page.goto(base + route, { waitUntil: 'domcontentloaded' });
    const scripts = await page.locator('script[src]').evaluateAll(nodes => nodes.map(n => n.src));
    assert.equal(scripts.some(s => s.includes('maaref-temp-courier.js')), true,
      `${route} must load temporary courier tools.`);
    assert.equal(await page.locator('link[href*="maaref-theme.css"]').count() > 0, true,
      `${route} must load the shared brand theme.`);
  }
  await page.goto(base + '/restaurant.html', { waitUntil: 'domcontentloaded' });
  await page.screenshot({ path: 'artifacts/maaref-restaurant-mobile.png', fullPage: true });

  for (const route of ['/provider.html', '/courier.html', '/admin.html', '/marsoul.html', '/bus.html', '/qafla.html']) {
    await page.goto(base + route, { waitUntil: 'domcontentloaded' });
    const hasTemporaryCourier = await page.locator('script[src*="maaref-temp-courier.js"]').count();
    assert.equal(hasTemporaryCourier, 0, `${route} must not load temporary courier tools.`);
  }
  console.log('Maaref customer and restaurant Chromium UI smoke passed.');
} finally {
  await browser.close();
}
