const { test, expect } = require('@playwright/test');
const baseURL = process.env.PLAYWRIGHT_TEST_BASE_URL || 'http://127.0.0.1:4173';

test('support console stays hidden until an authenticated session exists', async ({ page }) => {
  await page.route('https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2', route =>
    route.fulfill({ status: 200, contentType: 'application/javascript', body: `
      window.supabase = { createClient: () => ({
        auth: {
          getUser: async () => ({ data: { user: null }, error: null }),
          onAuthStateChange: () => ({ data: { subscription: { unsubscribe() {} } } })
        }
      }) };
    ` })
  );
  await page.goto(`${baseURL}/support.html`);
  await expect(page.locator('html')).toHaveAttribute('dir', 'rtl');
  await expect(page.getByRole('heading', { name: 'إدارة تذاكر الدعم' })).toBeVisible();
  await expect(page.locator('#authNotice')).toContainText('يجب تسجيل الدخول');
  await expect(page.locator('#workspace')).toBeHidden();
  await expect(page.locator('#teamPanel')).toBeHidden();
  await expect(page.locator('#qualityPanel')).toBeHidden();
});

test('support console layout has no horizontal overflow on a narrow Android-sized viewport', async ({ page }) => {
  await page.setViewportSize({ width: 360, height: 800 });
  await page.route('https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2', route =>
    route.fulfill({ status: 200, contentType: 'application/javascript', body: `
      window.supabase = { createClient: () => ({
        auth: {
          getUser: async () => ({ data: { user: null }, error: null }),
          onAuthStateChange: () => ({ data: { subscription: { unsubscribe() {} } } })
        }
      }) };
    ` })
  );
  await page.goto('/support.html');
  const dimensions = await page.evaluate(() => ({
    viewport: document.documentElement.clientWidth,
    document: document.documentElement.scrollWidth
  }));
  expect(dimensions.document).toBeLessThanOrEqual(dimensions.viewport);
  await expect(page.locator('#workspace')).toBeHidden();
});

test('ordinary support agents never receive the unassigned-ticket claim action', async ({ page }) => {
  await page.route('https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2', route =>
    route.fulfill({ status: 200, contentType: 'application/javascript', body: `
      window.supabase = { createClient: () => ({
        auth: {
          getUser: async () => ({ data: { user: { id: 'agent-1' } }, error: null }),
          onAuthStateChange: () => ({ data: { subscription: { unsubscribe() {} } } })
        },
        rpc: async (name) => {
          if (name === 'get_my_platform_staff_access') return { data: { status: 'staff', permissions: ['support.read'] }, error: null };
          if (name === 'support_list_agents') return { data: [], error: null };
          if (name === 'support_list_queue') return { data: [{
            case_id: 'case-unassigned', subject: 'تذكرة اختبار', sector: 'customer',
            requester_name: 'عميل اختبار', requester_email: null, status: 'open',
            assigned_to: null, assigned_name: null, priority: 'normal',
            updated_at: '2026-12-29T10:00:00Z', last_message: 'رسالة اختبار', department: 'general'
          }], error: null };
          return { data: [], error: null };
        }
      }) };
    ` })
  );
  await page.goto(`${baseURL}/support.html`);
  await expect(page.locator('#workspace')).toBeVisible();
  await expect(page.locator('#cases')).toContainText('تذكرة اختبار');
  await expect(page.locator('#cases [data-claim]')).toHaveCount(0);
});

test('support agent directory labels do not expose staff email addresses', async ({ page }) => {
  await page.route('https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2', route =>
    route.fulfill({ status: 200, contentType: 'application/javascript', body: `
      window.supabase = { createClient: () => ({
        auth: {
          getUser: async () => ({ data: { user: { id: 'agent-1' } }, error: null }),
          onAuthStateChange: () => ({ data: { subscription: { unsubscribe() {} } } })
        },
        rpc: async (name) => {
          if (name === 'get_my_platform_staff_access') return { data: { status: 'staff', permissions: ['support.read'] }, error: null };
          if (name === 'support_list_agents') return { data: [{ user_id: 'agent-2', full_name: null, email: 'private-staff@example.test', departments: ['general'] }], error: null };
          if (name === 'support_list_queue') return { data: [], error: null };
          return { data: [], error: null };
        }
      }) };
    ` })
  );
  await page.goto(`${baseURL}/support.html`);
  await expect(page.locator('#workspace')).toBeVisible();
  await expect(page.locator('#agent')).toContainText('موظف دعم');
  await expect(page.locator('#agent')).not.toContainText('private-staff@example.test');
  await expect(page.locator('body')).not.toContainText('private-staff@example.test');
});
