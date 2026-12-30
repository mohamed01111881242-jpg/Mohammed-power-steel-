import { test, expect } from '@playwright/test';
import { mkdir } from 'node:fs/promises';
import { join } from 'node:path';

const portals = [
  { name: 'customer', path: '/customer.html' },
  { name: 'courier', path: '/courier.html' },
  { name: 'admin', path: '/admin.html' },
];

test('capture isolated RTL portal screenshots for visual review', async ({ browser }) => {
  const output = join(process.cwd(), 'visual-acceptance');
  await mkdir(output, { recursive: true });
  for (const viewport of [
    { name: 'mobile-390x844', width: 390, height: 844, isMobile: true },
    { name: 'desktop-1440x1000', width: 1440, height: 1000, isMobile: false },
  ]) {
    for (const portal of portals) {
      const context = await browser.newContext({
        viewport: { width: viewport.width, height: viewport.height },
        isMobile: viewport.isMobile,
        reducedMotion: 'reduce',
      });
      const page = await context.newPage();
      await page.route(/https:\/\/[^/]+\.supabase\.co\/.*/, route =>
        route.fulfill({ status: 200, contentType: 'application/json', body: '[]' })
      );
      const response = await page.goto(portal.path, { waitUntil: 'domcontentloaded' });
      expect(response?.status()).toBeLessThan(400);
      await expect(page.locator('html')).toHaveAttribute('dir', 'rtl');
      await page.waitForTimeout(900);
      await page.screenshot({
        path: join(output, portal.name + '-' + viewport.name + '.png'),
        fullPage: true,
        animations: 'disabled',
      });
      await context.close();
    }
  }
});
