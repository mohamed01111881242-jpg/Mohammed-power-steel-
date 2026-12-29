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


test('only platform owner can open staff permissions console and save scoped support access', async ({ page }) => {
  await page.route('https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2', route =>
    route.fulfill({ status: 200, contentType: 'application/javascript', body: `
      window.__rpcCalls = [];
      window.supabase = { createClient: () => ({
        auth: {
          getSession: async () => ({ data: { session: { user: { id: 'owner-1' } } }, error: null }),
          onAuthStateChange: () => ({ data: { subscription: { unsubscribe() {} } } }),
          signOut: async () => ({ error: null })
        },
        rpc: async (name, args) => {
          window.__rpcCalls.push({ name, args });
          if (name === 'get_my_platform_staff_access') return { data: { status: 'owner', user_id: 'owner-1', permissions: [] }, error: null };
          if (name === 'admin_list_platform_staff') return { data: [{ user_id: 'agent-2', email: 'agent@example.test', full_name: 'Support Agent', permissions: ['support.read'], is_active: true, updated_at: '2026-12-29T10:00:00Z' }], error: null };
          if (name === 'support_list_agents') return { data: [{ user_id: 'agent-2', full_name: 'Support Agent', departments: ['transport'], is_supervisor: false }], error: null };
          return { data: true, error: null };
        }
      }) };
    ` })
  );
  await page.goto(`${baseURL}/supervisor.html`);
  await expect(page.locator('#appPanel')).toBeVisible();
  await page.locator('#moduleCards [data-module="staff"]').click();
  await expect(page.locator('#moduleView')).toContainText('إدارة موظفي المنصة');
  await expect(page.locator('#platformStaffList')).toContainText('agent@example.test');
  await page.locator('[data-edit-staff="agent-2"]').click();
  await expect(page.locator('#staffDepartments')).toHaveValues(['transport']);
  await page.locator('#staffUserId').fill('10000000-0000-4000-8000-000000000002');
  await page.locator('[data-staff-permission="support.read"]').check();
  await page.locator('#staffDepartments').selectOption('transport');
  await page.locator('#savePlatformStaff').click();
  await expect.poll(() => page.evaluate(() => window.__rpcCalls.some(x => x.name === 'admin_set_platform_staff' && x.args.p_user_id === '10000000-0000-4000-8000-000000000002'))).toBe(true);
  await expect.poll(() => page.evaluate(() => window.__rpcCalls.some(x => x.name === 'support_set_agent_departments' && x.args.p_departments.includes('transport')))).toBe(true);
});

test('ordinary support staff cannot see platform staff permissions console', async ({ page }) => {
  await page.route('https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2', route =>
    route.fulfill({ status: 200, contentType: 'application/javascript', body: `
      window.supabase = { createClient: () => ({
        auth: {
          getSession: async () => ({ data: { session: { user: { id: 'agent-1' } } }, error: null }),
          onAuthStateChange: () => ({ data: { subscription: { unsubscribe() {} } } }),
          signOut: async () => ({ error: null })
        },
        rpc: async (name) => {
          if (name === 'get_my_platform_staff_access') return { data: { status: 'active', user_id: 'agent-1', permissions: ['support.read'] }, error: null };
          return { data: [], error: null };
        }
      }) };
    ` })
  );
  await page.goto(`${baseURL}/supervisor.html`);
  await expect(page.locator('#appPanel')).toBeVisible();
  await expect(page.locator('#moduleCards [data-module="staff"]')).toHaveCount(0);
});


test('ordinary agent can only send public replies and cannot change status or transfer', async ({ page }) => {
  await page.route('https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2', route =>
    route.fulfill({ status: 200, contentType: 'application/javascript', body: `
      window.__rpcCalls = [];
      window.supabase = { createClient: () => ({
        auth: {
          getUser: async () => ({ data: { user: { id: 'agent-1' } }, error: null }),
          onAuthStateChange: () => ({ data: { subscription: { unsubscribe() {} } } })
        },
        rpc: async (name, args) => {
          window.__rpcCalls.push({ name, args });
          if (name === 'get_my_platform_staff_access') return { data: { status: 'staff', permissions: ['support.read'] }, error: null };
          if (name === 'support_list_agents') return { data: [{ user_id: 'agent-1', full_name: 'Agent', departments: ['transport'], is_supervisor: false }], error: null };
          if (name === 'support_list_queue') return { data: [{
            case_id: 'case-agent', subject: 'تذكرة مسندة', sector: 'customer',
            requester_name: 'عميل', requester_email: null, status: 'assigned',
            assigned_to: 'agent-1', assigned_name: 'Agent', priority: 'normal',
            updated_at: '2026-12-29T10:00:00Z', last_message: 'رسالة العميل', department: 'transport'
          }], error: null };
          if (name === 'support_get_case_messages') return { data: [{ message_id: 'msg-1', sender_role: 'requester', body: 'رسالة العميل', is_internal: false, created_at: '2026-12-29T10:00:00Z' }], error: null };
          if (name === 'support_get_assignment_history') return { data: [], error: null };
          if (name === 'support_get_case_context') return { data: [], error: null };
          if (name === 'support_reply_case') return { data: 'msg-2', error: null };
          return { data: [], error: null };
        }
      }) };
    ` })
  );
  await page.goto(`${baseURL}/support.html`);
  await expect(page.locator('#workspace')).toBeVisible();
  await page.locator('#cases [data-open="case-agent"]').click();
  await expect(page.locator('#thread')).toBeVisible();
  await expect(page.locator('#transferTools')).toBeHidden();
  await expect(page.locator('#nextStatus').locator('xpath=..')).toBeHidden();
  await expect(page.locator('#internal').locator('xpath=ancestor::label[1]')).toBeHidden();
  await page.locator('#reply').fill('رد عام للعميل');
  await page.locator('#replyForm button[type="submit"]').click();
  await expect.poll(() => page.evaluate(() => window.__rpcCalls.some(x =>
    x.name === 'support_reply_case' &&
    x.args.p_status === null &&
    x.args.p_is_internal === false &&
    x.args.p_body === 'رد عام للعميل'
  ))).toBe(true);
});

// Keep the supervisor owner-console checks in the same isolated browser suite.
