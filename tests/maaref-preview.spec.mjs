import { test, expect } from '@playwright/test';

// Modern brand cascade check: test the fully updated stylesheet order, including late legacy style blocks.
const blockedBackend = '**/llkxjglbxxsrhagjfhqx.supabase.co/**';

async function openReadOnly(page, path) {
  const writes = [];
  await page.route(blockedBackend, route => route.abort());
  page.on('request', request => {
    if (request.url().includes('llkxjglbxxsrhagjfhqx.supabase.co') &&
        !['GET', 'HEAD', 'OPTIONS'].includes(request.method())) {
      writes.push({ method: request.method(), url: request.url() });
    }
  });
  let response;
  try {
    response = await page.goto(path + (path.includes('?') ? '&' : '?') + 'mrf_preview_check=modern-20261231', { waitUntil: 'domcontentloaded' });
  } catch (error) {
    if (!String(error).includes('net::ERR_FAILED')) throw error;
    await page.waitForTimeout(1000);
    response = await page.goto(path, { waitUntil: 'domcontentloaded' });
  }
  expect(response, path + ' should return a document').not.toBeNull();
  expect(response.status(), path + ' should be reachable').toBeLessThan(400);
  await expect(page.locator('html')).toHaveAttribute('dir', 'rtl');
  await expect(page.locator('body')).toBeVisible();
  return writes;
}

test('customer storefront loads in Arabic with the modern charcoal and orange brand', async ({ page }) => {
  const writes = await openReadOnly(page, '/customer.html');
  await expect(page).toHaveTitle(/معارف/);
  await expect(page.locator('.hero')).toBeVisible();
  const hero = await page.locator('.hero').evaluate(el => getComputedStyle(el).backgroundImage);
  expect(hero).toContain('rgb(32, 33, 36)');
  expect(writes).toEqual([]);
});

test('restaurant workspace opens safely at its login gate with the modern orange brand', async ({ page }) => {
  const writes = await openReadOnly(page, '/restaurant.html');
  await expect(page).toHaveTitle(/المطعم/);
  await expect(page.locator('#authView')).toBeVisible();
  await expect(page.locator('#email')).toBeVisible();
  await expect(page.locator('#password')).toBeVisible();
  const button = await page.locator('#signIn').evaluate(el => getComputedStyle(el).backgroundColor);
  expect(button).toBe('rgb(255, 90, 31)');
  await expect(page.locator('#app')).toBeHidden();
  expect(writes).toEqual([]);
});

test('checkout page renders but remains fail-closed without submitting an order', async ({ page }) => {
  const writes = await openReadOnly(page, '/restaurant-checkout.html');
  await expect(page.locator('h1')).toContainText('إتمام طلب الوجبة');
  await expect(page.locator('#confirmOrder')).toBeHidden();
  const pageBackground = await page.locator('body').evaluate(el => getComputedStyle(el).backgroundColor);
  expect(pageBackground).toBe('rgb(246, 246, 246)');
  expect(writes).toEqual([]);
});

test('unified app shell loads the customer iframe', async ({ page }) => {
  const writes = await openReadOnly(page, '/app.html');
  await expect(page.locator('.brand')).toContainText('معارف');
  await expect(page.locator('#serviceFrame')).toHaveAttribute('src', './customer.html');
  await expect(page.frameLocator('#serviceFrame').locator('.hero')).toBeVisible();
  expect(writes).toEqual([]);
});


test('modern charcoal and orange brand is consistent across all main workspaces', async ({ page }) => {
  const checks = [
    ['/customer.html', '--green'],
    ['/restaurant.html', '--restaurant-brand'],
    ['/restaurant-checkout.html', '--checkout-brand'],
    ['/app.html', '--green'],
    ['/courier.html', '--brand'],
    ['/provider.html', '--green'],
    ['/admin.html', '--brand']
  ];
  for (const [path, variable] of checks) {
    const writes = await openReadOnly(page, path);
    const colors = await page.evaluate(name => ({
      accent: getComputedStyle(document.documentElement).getPropertyValue(name).trim(),
      background: getComputedStyle(document.body).backgroundColor
    }), variable);
    expect(colors.accent, path + ' should use the modern orange accent').toBe('#ff5a1f');
    expect(colors.background, path + ' should use the modern neutral background').toBe('rgb(246, 246, 246)');
    expect(writes).toEqual([]);
  }
});


test('unified app navigation opens city, bus, Qafla and support sections safely', async ({ page }) => {
  const writes = await openReadOnly(page, '/app.html');
  const views = [
    ['bus', './bus.html'],
    ['city', './obour.html'],
    ['qafla', './qafla.html'],
    ['support', './customer.html#customerInsights']
  ];
  for (const [view, target] of views) {
    await page.locator('[data-view="' + view + '"]').click();
    await expect(page.locator('#serviceFrame')).toHaveAttribute('src', target);
    await expect(page.frameLocator('#serviceFrame').locator('body')).toBeVisible();
    await expect(page.frameLocator('#serviceFrame').locator('html')).toHaveAttribute('dir', 'rtl');
  }
  expect(writes).toEqual([]);
});

test('restaurant business tools remain behind their own login gate', async ({ page }) => {
  const writes = await openReadOnly(page, '/business-tools.html');
  await expect(page.locator('#authCard')).toBeVisible();
  await expect(page.locator('#app')).toBeHidden();
  await expect(page.locator('#restaurantPanel')).toBeHidden();
  await expect(page.locator('#restaurantMenuPanel')).toBeHidden();
  expect(writes).toEqual([]);
});

test('customer and restaurant layouts fit a mobile viewport', async ({ browser }) => {
  const context = await browser.newContext({ viewport: { width: 390, height: 844 } });
  try {
    for (const path of ['/customer.html', '/restaurant.html']) {
      const mobilePage = await context.newPage();
      await openReadOnly(mobilePage, path);
      const dimensions = await mobilePage.evaluate(() => ({
        viewport: document.documentElement.clientWidth,
        content: document.documentElement.scrollWidth
      }));
      const overflowing = await mobilePage.evaluate(() => [...document.querySelectorAll('body *')].map(el => { const r=el.getBoundingClientRect(); const cs=getComputedStyle(el); return {tag:el.tagName,id:el.id,cls:String(el.className||'').slice(0,90),left:Math.round(r.left),right:Math.round(r.right),width:Math.round(r.width),scrollWidth:el.scrollWidth,position:cs.position}; }).filter(x => x.right > document.documentElement.clientWidth + 2 || x.left < -2 || x.width > document.documentElement.clientWidth + 2).sort((a,b)=>b.right-a.right).slice(0,18));
      console.log('MOBILE_OVERFLOW '+path+' '+JSON.stringify(overflowing));
      expect(dimensions.content, path + ' should not create page-level horizontal overflow')
        .toBeLessThanOrEqual(dimensions.viewport + 2);
      await mobilePage.close();
    }
  } finally {
    await context.close();
  }
});

test('courier portal stays behind authentication and does not expose private onboarding controls', async ({ page }) => {
  const writes = await openReadOnly(page, '/courier.html');
  await expect(page).toHaveTitle(/بوابة المندوب/);
  await expect(page.locator('#authCard')).toBeVisible();
  await expect(page.locator('#courierInviteCode')).toBeVisible();
  await expect(page.locator('#courierAccountPhone')).toBeVisible();
  await expect(page.locator('#email')).toBeVisible();
  await expect(page.locator('#password')).toBeVisible();
  await expect(page.locator('#workspace')).toBeHidden();
  await expect(page.locator('#courierOperations')).toBeHidden();
  await expect(page.locator('#courierApplicationDocumentForm')).toBeHidden();
  await expect(page.locator('#freeCourierRegisterForm')).toBeHidden();
  const companyPanel = await page.locator('#joinCompaniesPanel').evaluate(el => getComputedStyle(el).display);
  expect(companyPanel).toBe('none');
  expect(writes).toEqual([]);
});

test('courier login screen remains usable on a mobile viewport', async ({ page }) => {
  await page.setViewportSize({ width: 390, height: 844 });
  const writes = await openReadOnly(page, '/courier.html');
  await expect(page.locator('#authCard')).toBeVisible();
  const dimensions = await page.evaluate(() => ({
    viewport: document.documentElement.clientWidth,
    content: document.documentElement.scrollWidth
  }));
  const overflowing = await page.evaluate(() => [...document.querySelectorAll('body *')].map(el => { const r=el.getBoundingClientRect(); const cs=getComputedStyle(el); return {tag:el.tagName,id:el.id,cls:String(el.className||'').slice(0,90),left:Math.round(r.left),right:Math.round(r.right),width:Math.round(r.width),scrollWidth:el.scrollWidth,position:cs.position}; }).filter(x => x.right > document.documentElement.clientWidth + 2 || x.left < -2 || x.width > document.documentElement.clientWidth + 2).sort((a,b)=>b.right-a.right).slice(0,18));
      console.log('MOBILE_OVERFLOW /courier.html '+JSON.stringify(overflowing));
  expect(dimensions.content).toBeLessThanOrEqual(dimensions.viewport + 2);
  expect(writes).toEqual([]);
});

test('owner dashboard remains locked behind the owner sign-in gate', async ({ page }) => {
  const writes = await openReadOnly(page, '/admin.html');
  await expect(page).toHaveTitle(/لوحة المالك والإدارة/);
  await expect(page.locator('#cloudAuthCard')).toBeVisible();
  await expect(page.locator('#adminEmail')).toBeVisible();
  await expect(page.locator('#adminPassword')).toBeVisible();
  await expect(page.locator('#adminSignInBtn')).toBeVisible();
  await expect(page.locator('#cloudOrgBox')).toBeHidden();
  await expect(page.locator('.side')).toBeHidden();
  await expect(page.locator('.page').first()).toBeHidden();
  expect(writes).toEqual([]);
});

test('service provider workspace stays behind its own account gate', async ({ page }) => {
  const writes = await openReadOnly(page, '/provider.html');
  await expect(page).toHaveTitle(/بوابة مقدم الخدمة/);
  await expect(page.locator('#authCard')).toBeVisible();
  await expect(page.locator('#authEmail')).toBeVisible();
  await expect(page.locator('#authPassword')).toBeVisible();
  await expect(page.locator('#workspace')).toBeHidden();
  await expect(page.locator('#providerSetup')).toBeHidden();
  expect(writes).toEqual([]);
});

test('owner and provider entry screens fit mobile width', async ({ page }) => {
  await page.setViewportSize({ width: 390, height: 844 });
  for (const path of ['/admin.html', '/provider.html']) {
    await openReadOnly(page, path);
    const dimensions = await page.evaluate(() => ({
      viewport: document.documentElement.clientWidth,
      content: document.documentElement.scrollWidth
    }));
    const overflowing = await page.evaluate(() => [...document.querySelectorAll('body *')].map(el => { const r=el.getBoundingClientRect(); const cs=getComputedStyle(el); return {tag:el.tagName,id:el.id,cls:String(el.className||'').slice(0,90),left:Math.round(r.left),right:Math.round(r.right),width:Math.round(r.width),scrollWidth:el.scrollWidth,position:cs.position}; }).filter(x => x.right > document.documentElement.clientWidth + 2 || x.left < -2 || x.width > document.documentElement.clientWidth + 2).sort((a,b)=>b.right-a.right).slice(0,18));
      console.log('MOBILE_OVERFLOW '+path+' '+JSON.stringify(overflowing));
      expect(dimensions.content, path + ' should not overflow horizontally')
      .toBeLessThanOrEqual(dimensions.viewport + 2);
  }
});
