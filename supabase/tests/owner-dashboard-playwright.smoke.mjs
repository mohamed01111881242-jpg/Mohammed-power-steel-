import assert from 'node:assert/strict';
import { chromium } from 'playwright';

const base = process.env.MAAREF_PREVIEW_URL || 'http://127.0.0.1:4173';
const browser = await chromium.launch({ headless: true });
const results = [];

async function verifyOwnerLogin(viewport, label) {
  const context = await browser.newContext({ viewport });
  const page = await context.newPage();
  const apiCalls = [];
  page.on('request', request => {
    if (request.url().includes('llkxjglbxxsrhagjfhqx.supabase.co')) apiCalls.push({ url: request.url(), method: request.method() });
  });
  await page.route('https://llkxjglbxxsrhagjfhqx.supabase.co/**', route => route.abort());
  try {
    const response = await page.goto(base + '/admin.html', { waitUntil: 'domcontentloaded', timeout: 30000 });
    assert.equal(response?.status(), 200, 'owner dashboard must load');
    await page.waitForFunction(() => document.body.classList.contains('owner-auth-locked'), null, { timeout: 15000 });
    await page.locator('#cloudAuthCard').waitFor({ state: 'visible' });
    await page.locator('#adminEmail').waitFor({ state: 'visible' });
    await page.locator('#adminPassword').waitFor({ state: 'visible' });
    await page.locator('#adminSignInBtn').waitFor({ state: 'visible' });
    const state = await page.evaluate(() => ({
      bodyLocked: document.body.classList.contains('owner-auth-locked'),
      sidebarDisplay: getComputedStyle(document.querySelector('.app > .side')).display,
      topbarDisplay: getComputedStyle(document.querySelector('.main > .top')).display,
      homeDisplay: getComputedStyle(document.querySelector('#home')).display,
      authCardDisplay: getComputedStyle(document.querySelector('#cloudAuthCard')).display,
      direction: document.documentElement.dir, language: document.documentElement.lang
    }));
    assert.equal(state.bodyLocked, true);
    assert.equal(state.sidebarDisplay, 'none', 'navigation must be hidden before login');
    assert.equal(state.topbarDisplay, 'none', 'dashboard header must be hidden before login');
    assert.equal(state.homeDisplay, 'none', 'dashboard content must be hidden before login');
    assert.notEqual(state.authCardDisplay, 'none');
    assert.equal(state.direction, 'rtl'); assert.equal(state.language, 'ar');
    await page.locator('#adminEmail').fill('not-the-owner@example.com');
    await page.locator('#adminPassword').fill('test-password-not-used');
    await page.locator('#adminSignInBtn').click();
    await page.locator('#cloudAuthStatus').getByText('هذا ليس البريد الأساسي المعتمد لمالك المنصة.').waitFor();
    assert.equal(apiCalls.filter(x => x.url.includes('/auth/v1/token')).length, 0, 'non-primary email must be rejected before auth request');
    await page.screenshot({ path: 'artifacts/owner-login-' + label + '.png', fullPage: true });
    results.push({ viewport: label, loginVisible: true, dashboardLocked: true, nonPrimaryEmailBlocked: true });
  } finally { await context.close(); }
}

try {
  await verifyOwnerLogin({ width: 1365, height: 900 }, 'desktop');
  await verifyOwnerLogin({ width: 390, height: 844 }, 'mobile');
  console.log(JSON.stringify({ result: 'PASS', scope: 'owner login gate only; no credentials and no production writes', checks: results }, null, 2));
} finally { await browser.close(); }