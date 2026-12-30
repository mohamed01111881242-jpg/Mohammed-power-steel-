import { test, expect } from '@playwright/test';

const portals = [
  { name: 'customer', path: '/customer.html', title: /معارف/, login: '#signInEmailPassword', tempEntry: 'nav' },
  { name: 'courier', path: '/courier.html', title: /بوابة المندوب/, login: '#signInCourier', tempEntry: 'nav' },
  { name: 'admin', path: '/admin.html', title: /لوحة المالك والإدارة/, login: '#adminSignInBtn', tempEntry: 'launcher' }
];

test.describe('معارف — بوابات المستخدمين في Chromium', () => {
  for (const portal of portals) {
    test(`${portal.name}: الصفحة تفتح وتعرض RTL وعناصر الدخول`, async ({ page }) => {
      const uncaughtErrors = [];
      page.on('pageerror', error => uncaughtErrors.push(error.message));

      const response = await page.goto(portal.path, { waitUntil: 'domcontentloaded' });
      expect(response, 'يجب أن يرجع الخادم استجابة للصفحة').not.toBeNull();
      expect(response.status(), 'يجب ألا تكون الصفحة خطأ HTTP').toBeLessThan(400);
      await expect(page).toHaveTitle(portal.title);
      await expect(page.locator('html')).toHaveAttribute('dir', 'rtl');
      await expect(page.locator('body')).toBeVisible();
      await expect(page.locator(portal.login)).toBeAttached();

      if (portal.name === 'courier') {
        await expect(page.locator('#workspace')).toBeHidden();
      }
      if (portal.name === 'admin') {
        await expect(page.locator('#cloudAuthCard')).toBeVisible();
        await expect(page.locator('#cloudOrgBox')).toBeHidden();
      }

      await page.waitForTimeout(1200);
      expect(uncaughtErrors, 'يجب ألا تظهر استثناءات JavaScript غير معالجة').toEqual([]);
    });

    test(`${portal.name}: تخطيط الهاتف لا يسبب تمريرًا أفقيًا للصفحة`, async ({ page }) => {
      await page.setViewportSize({ width: 390, height: 844 });
      await page.goto(portal.path, { waitUntil: 'domcontentloaded' });
      await expect(page.locator('body')).toBeVisible();
      const dimensions = await page.evaluate(() => ({
        viewport: document.documentElement.clientWidth,
        document: document.documentElement.scrollWidth,
        body: document.body.scrollWidth
      }));
      expect(
        dimensions.document,
        `لا ينبغي أن يتجاوز عرض الصفحة شاشة الهاتف: ${JSON.stringify(dimensions)}`
      ).toBeLessThanOrEqual(dimensions.viewport + 2);
    });

    test(`${portal.name}: خدمة المندوب المؤقت تحترم بوابة الدخول`, async ({ page }) => {
      // Keep the browser test isolated: no real Supabase reads or writes are sent.
      await page.route(/https:\/\/[^/]+\.supabase\.co\/.*/, async route => {
        await route.fulfill({ status: 200, contentType: 'application/json', body: '[]' });
      });
      await page.goto(portal.path, { waitUntil: 'domcontentloaded' });
      if (portal.tempEntry === 'launcher') {
        await expect(page.locator('#maarefTempCourierLauncher')).toBeVisible();
        await page.locator('#maarefTempCourierLauncher').click();
        await expect(page.locator('#maarefTempCourierOverlay')).toHaveClass(/open/);
        await expect(page.locator('#maarefTempCourierPanel')).toBeVisible();
        await expect(page.locator('#maarefTempCourierClose')).toBeVisible();
      } else {
        await expect(page.locator('#maarefTempCourierOverlay')).not.toHaveClass(/open/);
        await expect(page.locator('a[href="#temp-bookings"]')).toBeAttached();
        await expect(page.locator('a[href="#temp-bookings"]')).toBeHidden();
      }
    });
  }

  test('بوابة العميل: حقول الدخول موجودة دون إرسال بيانات', async ({ page }) => {
    await page.goto('/customer.html', { waitUntil: 'domcontentloaded' });
    await expect(page.locator('#authEmail')).toBeAttached();
    await expect(page.locator('#authPassword')).toBeAttached();
    await expect(page.locator('#signInEmailPassword')).toBeAttached();
  });

  test('المندوب: مساحة العمل محجوبة قبل تسجيل الدخول', async ({ page }) => {
    await page.goto('/courier.html', { waitUntil: 'domcontentloaded' });
    await expect(page.locator('#workspace')).toBeHidden();
    await expect(page.locator('#signInCourier')).toBeVisible();
  });

  test('الإدارة: مساحة المالك محجوبة قبل تسجيل الدخول', async ({ page }) => {
    await page.goto('/admin.html', { waitUntil: 'domcontentloaded' });
    await expect(page.locator('#cloudAuthCard')).toBeVisible();
    await expect(page.locator('#cloudOrgBox')).toBeHidden();
  });
});
