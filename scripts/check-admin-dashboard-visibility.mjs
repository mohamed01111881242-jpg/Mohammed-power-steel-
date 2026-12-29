import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const html = readFileSync(new URL('../admin.html', import.meta.url), 'utf8');

test('owner market and growth navigation can be displayed', () => {
  assert.match(html, /id="owner-dashboard-visibility-fix-2026"/);
  assert.match(html, /button\[data-admin-group="market"\].*display:inline-flex!important/s);
  assert.match(html, /data-admin-subgroup="market"\]\.active\{display:flex!important\}/);
  assert.match(html, /data-admin-subgroup="growth"\]\.active\{display:flex!important\}/);
});

test('delivery company navigation is not forcibly hidden', () => {
  assert.match(html, /button\[data-page="deliveryCompanies"\]\{display:inline-flex!important\}/);
});

test('all three courier management hosts exist exactly once', () => {
  for (const id of [
    'platformFreeCourierAdminList',
    'platformFreeCourierLeaveAdminList',
    'platformFreeCourierPayoutAdminList'
  ]) {
    assert.equal((html.match(new RegExp('id="' + id + '"', 'g')) || []).length, 1, id);
  }
});

test('owner quick workspace is revealed only after server-side access check', () => {
  assert.match(html, /get_platform_subscription_dashboard/);
  assert.match(html, /\$\('#cloudOrgBox'\)\.classList\.remove\('hidden'\)/);
  assert.match(html, /<section class="card hidden" id="cloudOrgBox"/);
});

test('obsolete create organization handler with missing fields is removed', () => {
  assert.doesNotMatch(html, /createCloudOrgBtn.*addEventListener/);
});

test('users navigation is not duplicated in the market subgroup', () => {
  const start = html.indexOf('<div class="subnav-group" data-admin-subgroup="market">');
  const end = html.indexOf('</div>', start);
  const market = html.slice(start, end);
  assert.doesNotMatch(market, /data-page="users"/);
});

test('client-side email allowlist is not used as an authorization boundary', () => {
  const start = html.indexOf('async function refreshCloudSession');
  const end = html.indexOf('if(cloud)cloud.auth.onAuthStateChange', start);
  const ownerSessionFlow = html.slice(start, end);
  assert.doesNotMatch(ownerSessionFlow, /mohamed01111881242@gmail\\.com/);
  assert.match(ownerSessionFlow, /get_platform_subscription_dashboard/);
});

test('ambassador refresh button triggers only one data load listener', () => {
  assert.equal((html.match(/\$\('ambassadorRefresh'\)\?\.addEventListener\('click',load\)/g) || []).length, 1);
  assert.doesNotMatch(html, /closest\('#ambassadorRefresh'\)/);
});

test('controls without a simple direct binding still have an explicit action path', () => {
  assert.match(html, /id="ownerQuickRefresh"[^>]*onclick=/);
  assert.match(html, /slaSoundButton\.addEventListener\('click'/);
  assert.match(html, /button\?\.addEventListener\('click',refresh\)/);
  assert.match(html, /\$\('adminNotificationSearchBtn'\)\.addEventListener\('click',searchRecipients\)/);
  assert.match(html, /\$\('adminNotificationHistoryRefresh'\)\.addEventListener\('click',loadHistory\)/);
  assert.match(html, /\$\('unifiedSupportRefresh'\)\?\.addEventListener\('click',loadQueue\)/);
  assert.match(html, /\$\('unifiedSupportClose'\)\?\.addEventListener\('click'/);
  assert.match(html, /\$\('unifiedSupportTransfer'\)\?\.addEventListener\('click'/);
  assert.match(html, /\$\('unifiedSupportRelease'\)\?\.addEventListener\('click'/);
});

test('every owner navigation target maps to an existing page section', () => {
  const pageIds = new Set([...html.matchAll(/<section class="page(?: active)?" id="([^"]+)"/g)].map(match => match[1]));
  const navTargets = [...html.matchAll(/data-page="([^"]+)"/g)].map(match => match[1]);
  assert.ok(navTargets.length >= 20, 'expected the full owner navigation');
  for (const target of navTargets) assert.ok(pageIds.has(target), 'missing page section: ' + target);
});

test('admin dashboard static markup has no duplicate element IDs', () => {
  const markup = html.slice(0, html.indexOf('<script'));
  const ids = [...markup.matchAll(/\bid="([^"]+)"/g)].map(match => match[1]);
  assert.equal(ids.length, new Set(ids).size, 'duplicate static DOM id detected');
});
test('critical refresh and support controls have event handlers', () => {
  for (const id of [
    'toggleSlaSound',
    'ambassadorRefresh',
    'adminFoodOrderRefresh',
    'adminNotificationSearchBtn',
    'adminNotificationHistoryRefresh',
    'unifiedSupportRefresh',
    'unifiedSupportClose',
    'unifiedSupportTransfer',
    'unifiedSupportRelease'
  ]) assert.ok(html.includes(id), 'missing control: ' + id);
  assert.match(html, /slaSoundButton\.addEventListener\('click'/);
  assert.match(html, /\$\('ambassadorRefresh'\)\?\.addEventListener\('click',load\)/);
  assert.match(html, /document\.getElementById\('adminFoodOrderRefresh'\)/);
  assert.match(html, /\$\('adminNotificationSearchBtn'\)\.addEventListener\('click',searchRecipients\)/);
  assert.match(html, /\$\('adminNotificationHistoryRefresh'\)\.addEventListener\('click',loadHistory\)/);
  assert.match(html, /\$\('unifiedSupportTransfer'\)\?\.addEventListener\('click'/);
});

test('every static dashboard button exposes a traceable action path', () => {
  const markup = html.slice(0, html.indexOf('<script'));
  const buttons = [...markup.matchAll(/<button\b([^>]*)>/g)];
  assert.ok(buttons.length >= 100, 'expected the full dashboard control set');
  for (const match of buttons) {
    const attrs = match[1];
    const id = (attrs.match(/\bid=["']([^"']+)/) || [])[1];
    const hasInline = /\bonclick\s*=/.test(attrs);
    const hasNav = /\bdata-page\s*=/.test(attrs);
    const hasDelegatedAction = /\bdata-[a-z-]+\s*=/.test(attrs);
    const isSubmit = /\btype=["']submit["']/.test(attrs);
    assert.ok(id || hasInline || hasNav || hasDelegatedAction || isSubmit,
      'button has no id, inline handler, delegated action, navigation target, or form submit: ' + attrs);
    if (id && !hasInline && !hasNav && !isSubmit) {
      const occurrences = (html.match(new RegExp(id, 'g')) || []).length;
      assert.ok(occurrences >= 2, 'button id is not referenced by its behavior code: ' + id);
    }
  }
});


test('unified support queue registers one refresh action and routes operations through guarded RPCs', () => {
  const start = html.indexOf('<script id="unifiedSupportAdminScript">');
  const end = html.indexOf('</script>', start);
  const script = html.slice(start, end);
  assert.equal((script.match(/\$\('unifiedSupportRefresh'\)\?\.addEventListener\('click',loadQueue\)/g) || []).length, 1,
    'refresh must not issue duplicate queue requests');
  for (const rpc of [
    'support_list_queue',
    'support_claim_case',
    'support_get_case_messages',
    'support_reply_case',
    'support_transfer_case',
    'support_list_agents'
  ]) assert.ok(script.includes("rpc('" + rpc + "'"), 'missing support RPC: ' + rpc);
  assert.match(script, /db\.auth\.onAuthStateChange/);
  assert.match(script, /poll=setInterval/);
});

test('support backend enforces role and assignment boundaries for privileged actions', () => {
  const migration = readFileSync(new URL('../supabase/migrations/20261213170000_unified_support_ticketing_and_assignment.sql', import.meta.url), 'utf8');
  assert.match(migration, /support_claim_case[\s\S]*?admin_check_platform_permission\('support\.manage'\)/);
  assert.match(migration, /support_transfer_case[\s\S]*?v_current is distinct from auth\.uid\(\)/);
  assert.match(migration, /support_reply_case[\s\S]*?Only the requester, assigned agent, or supervisor can reply/);
  assert.match(migration, /support_get_quality_metrics[\s\S]*?admin_check_platform_permission\('support\.manage'\)/);
  assert.match(migration, /Requesters cannot send internal notes/);
});


test('support assignment history is exposed through its permission-checked RPC', () => {
  const start = html.indexOf('<script id="unifiedSupportAdminScript">');
  const end = html.indexOf('</script>', start);
  const script = html.slice(start, end);
  assert.match(html, /id="unifiedSupportHistoryToggle"/);
  assert.match(html, /id="unifiedSupportHistory"/);
  assert.ok(script.includes("rpc('support_get_assignment_history'"));
  assert.match(script, /unifiedSupportHistoryToggle.*addEventListener/s);
});


test('support queue is scoped to assigned agents while supervisors can manage the queue', () => {
  const migration = readFileSync(new URL('../supabase/migrations/20261213170000_unified_support_ticketing_and_assignment.sql', import.meta.url), 'utf8');
  const start = migration.indexOf('create or replace function public.support_list_queue');
  const end = migration.indexOf('create or replace function public.support_claim_case', start);
  const fn = migration.slice(start, end);
  assert.match(fn, /admin_check_platform_permission\('support\.read'\)/);
  assert.match(fn, /v_manager or c\.assigned_to=auth\.uid\(\)/);
  assert.match(fn, /not m\.is_internal/);
});

test('support messages hide internal notes from requesters and unrelated staff', () => {
  const migration = readFileSync(new URL('../supabase/migrations/20261213170000_unified_support_ticketing_and_assignment.sql', import.meta.url), 'utf8');
  const start = migration.indexOf('create or replace function public.support_get_case_messages');
  const end = migration.indexOf('create or replace function public.support_reply_case', start);
  const fn = migration.slice(start, end);
  assert.match(fn, /auth\.uid\(\) is distinct from v_case\.requester_user_id/);
  assert.match(fn, /auth\.uid\(\) is distinct from v_case\.assigned_to/);
  assert.match(fn, /not m\.is_internal or v_manager or auth\.uid\(\)=v_case\.assigned_to/);
  assert.match(fn, /Not authorized to view this support case/);
});

test('support reply rules reject requester internal notes, closed-case replies, and unrelated users', () => {
  const migration = readFileSync(new URL('../supabase/migrations/20261213170000_unified_support_ticketing_and_assignment.sql', import.meta.url), 'utf8');
  const start = migration.indexOf('create or replace function public.support_reply_case');
  const end = migration.indexOf('drop function if exists public.support_list_agents', start);
  const fn = migration.slice(start, end);
  assert.match(fn, /This case is closed/);
  assert.match(fn, /Requesters cannot send internal notes/);
  assert.match(fn, /Only the requester, assigned agent, or supervisor can reply/);
  assert.match(fn, /p_is_internal/);
  assert.match(fn, /for update/);
});

test('support transfers require the assigned agent or supervisor and an active eligible target', () => {
  const migration = readFileSync(new URL('../supabase/migrations/20261213170000_unified_support_ticketing_and_assignment.sql', import.meta.url), 'utf8');
  const start = migration.indexOf('create or replace function public.support_transfer_case');
  const end = migration.indexOf('create or replace function public.support_get_case_messages', start);
  const fn = migration.slice(start, end);
  assert.match(fn, /v_current is distinct from auth\.uid\(\)/);
  assert.match(fn, /s\.is_active and 'support\.read'=any\(s\.permissions\)/);
  assert.match(fn, /support_departments/);
  assert.match(fn, /Transfer reason is required/);
  assert.match(fn, /support_case_assignment_history/);
  assert.match(fn, /for update/);
});

test('support claim is atomic and only supervisors can claim unassigned open cases', () => {
  const migration = readFileSync(new URL('../supabase/migrations/20261213170000_unified_support_ticketing_and_assignment.sql', import.meta.url), 'utf8');
  const start = migration.indexOf('create or replace function public.support_claim_case');
  const end = migration.indexOf('create or replace function public.support_transfer_case', start);
  const fn = migration.slice(start, end);
  assert.match(fn, /admin_check_platform_permission\('support\.manage'\)/);
  assert.match(fn, /assigned_to is null and status not in \('resolved','closed'\)/);
  assert.match(fn, /get diagnostics v_rows=row_count/);
  assert.match(fn, /if v_rows=1 then insert into public\.support_case_assignment_history/);
});

test('assignment history is restricted to the assigned employee or a support supervisor', () => {
  const migration = readFileSync(new URL('../supabase/migrations/20261213170000_unified_support_ticketing_and_assignment.sql', import.meta.url), 'utf8');
  const start = migration.indexOf('create or replace function public.support_get_assignment_history');
  const end = migration.indexOf('create or replace function public.support_get_quality_metrics', start);
  const fn = migration.slice(start, end);
  assert.match(fn, /auth\.uid\(\) is distinct from v_assigned and not v_manager/);
  assert.match(fn, /Not authorized to view assignment history/);
  assert.match(fn, /order by h\.created_at/);
});


test('customer support history returns only the requester own cases and public last messages', () => {
  const migration = readFileSync(new URL('../supabase/migrations/20261213170000_unified_support_ticketing_and_assignment.sql', import.meta.url), 'utf8');
  const start = migration.indexOf('create or replace function public.list_my_support_cases');
  const end = migration.indexOf('create or replace function public.support_list_queue', start);
  const fn = migration.slice(start, end);
  assert.match(fn, /c\.requester_user_id=auth\.uid\(\)/);
  assert.match(fn, /m\.case_id=c\.id and not m\.is_internal/);
  assert.doesNotMatch(fn, /support_case_messages m where m\.case_id=c\.id order by/);
});

test('support case creation validates identity, sector, subject, message and priority before assignment', () => {
  const migration = readFileSync(new URL('../supabase/migrations/20261213170000_unified_support_ticketing_and_assignment.sql', import.meta.url), 'utf8');
  const start = migration.indexOf('create or replace function public.create_support_case');
  const end = migration.indexOf('create or replace function public.list_my_support_cases', start);
  const fn = migration.slice(start, end);
  assert.match(fn, /Authentication required/);
  assert.match(fn, /Invalid support sector/);
  assert.match(fn, /Subject must be 4 to 160 characters/);
  assert.match(fn, /Message must be 1 to 4000 characters/);
  assert.match(fn, /Invalid priority/);
  assert.match(fn, /for update of s skip locked/);
  assert.match(fn, /support_case_assignment_history/);
  assert.match(fn, /queue_maaref_notification/);
});


test('support assignment history is reset on ticket switch and stale responses are ignored', () => {
  const start = html.indexOf('<script id="unifiedSupportAdminScript">');
  const end = html.indexOf('</script>', start);
  const script = html.slice(start, end);
  const openStart = script.indexOf('async function openCase(id)');
  const openEnd = script.indexOf("$('unifiedSupportCases')?.addEventListener", openStart);
  const openCase = script.slice(openStart, openEnd);
  assert.match(openCase, /historyHost\.classList\.add\('hidden'\)/);
  assert.match(openCase, /historyHost\.innerHTML=''/);
  const historyStart = script.indexOf("$('unifiedSupportHistoryToggle')?.addEventListener");
  const historyEnd = script.indexOf("$('unifiedSupportReplyForm')?.addEventListener", historyStart);
  const historyHandler = script.slice(historyStart, historyEnd);
  assert.match(historyHandler, /const caseId=selected/);
  assert.match(historyHandler, /if\(selected!==caseId\)return/);
});


test('support thread ignores stale message responses after switching tickets', () => {
  const start = html.indexOf('<script id="unifiedSupportAdminScript">');
  const end = html.indexOf('</script>', start);
  const script = html.slice(start, end);
  const openStart = script.indexOf('async function openCase(id)');
  const openEnd = script.indexOf("$('unifiedSupportCases')?.addEventListener", openStart);
  const openCase = script.slice(openStart, openEnd);
  assert.match(openCase, /const \{data,error\}=await db\.rpc\('support_get_case_messages'/);
  assert.match(openCase, /if\(selected!==id\)return/);
  assert.match(html, /id="unifiedSupportClose">العودة إلى قائمة التذاكر</);
  assert.doesNotMatch(html, /id="unifiedSupportClose">إغلاق المحادثة</);
});


test('platform staff permission constraint explicitly permits unified support roles', () => {
  const migration = readFileSync(new URL('../supabase/migrations/20261227170000_allow_platform_support_staff_permissions.sql', import.meta.url), 'utf8');
  assert.match(migration, /drop constraint if exists platform_admin_staff_permissions_allowed/);
  assert.match(migration, /'support\.read','support\.manage'/);
  assert.match(migration, /add constraint platform_admin_staff_permissions_allowed check/);
  const staffPermissionHelper = readFileSync(new URL('../supabase/migrations/20261203020000_platform_staff_permissions.sql', import.meta.url), 'utf8');
  assert.match(staffPermissionHelper, /p_permission = any\(s\.permissions\)/);
});


test('owner staff management RPC accepts the same support permissions as the table constraint', () => {
  const migration = readFileSync(new URL('../supabase/migrations/20261227170000_allow_platform_support_staff_permissions.sql', import.meta.url), 'utf8');
  const start = migration.indexOf('create or replace function public.admin_set_platform_staff');
  const end = migration.indexOf('revoke all on function public.admin_set_platform_staff', start);
  const fn = migration.slice(start, end);
  assert.match(fn, /'support\.read','support\.manage'/);
  assert.match(fn, /Unsupported platform permission/);
  assert.match(migration, /add constraint platform_admin_staff_permissions_allowed check/);
});


test('owner dashboard is locked to the credential form before server authorization', () => {
  assert.match(html, /<body class="owner-auth-locked">/);
  assert.match(html, /id="maaref-owner-login-first-screen"/);
  assert.match(html, /owner-auth-locked \.app>\.side[\s\S]*display:none!important/);
  assert.match(html, /owner-auth-locked \.main>\.wrap>:not\(#cloudAuthCard\)/);
  const start = html.indexOf('async function refreshCloudSession');
  const end = html.indexOf("if(cloud)cloud.auth.onAuthStateChange", start);
  const flow = html.slice(start, end);
  assert.match(flow, /async function refreshCloudSession\(\)\{\s*const sequence=\+\+ownerAuthCheckSequence;\s*lockOwnerWorkspace\(\)/);
  assert.match(flow, /get_platform_subscription_dashboard/);
  assert.match(flow, /unlockOwnerWorkspace\(\);gate\?\.classList\.add\('hidden'\)/);
  assert.ok(flow.indexOf('get_platform_subscription_dashboard') < flow.indexOf('unlockOwnerWorkspace()'),
    'workspace unlock must happen only after server-side owner authorization');
});
test('owner dashboard relocks immediately on sign-out or missing session', () => {
  assert.match(html, /onAuthStateChange\(\(_event,session\)=>\{if\(!session\?\.user\)lockOwnerWorkspace\(\)/);
  assert.match(html, /function lockOwnerWorkspace\(\)\{ownerWorkspaceAuthorized=false;stopOwnerLiveRefresh\(\);document\.body\.classList\.add\('owner-auth-locked'\)/);
});


test('SLA sound preference survives restricted storage through guarded localStorage and cookie fallback', () => {
  assert.match(html, /function readMaarefSlaSoundPreference\(\)/);
  assert.match(html, /window\.localStorage\?\.getItem\('maaref_sla_sound'\)/);
  assert.match(html, /document\.cookie\.match/);
  assert.match(html, /function writeMaarefSlaSoundPreference\(enabled\)/);
  assert.match(html, /window\.localStorage\?\.setItem\('maaref_sla_sound',value\)/);
  assert.match(html, /Max-Age=31536000; Path=\/; SameSite=Lax/);
  assert.match(html, /__mrfSlaSoundEnabled=readMaarefSlaSoundPreference\(\)/);
  assert.match(html, /writeMaarefSlaSoundPreference\(window\.__mrfSlaSoundEnabled\)/);
});


test('static owner dashboard markup contains real line breaks, not visible escaped newline text', () => {
  const markup = html.slice(0, html.indexOf('<script'));
  assert.equal(markup.includes('\\n'), false, 'literal backslash-n text must not leak into rendered dashboard markup');
});

test('owner staff permission controls match the database migration allow-lists exactly', () => {
  const migration = readFileSync(new URL('../supabase/migrations/20261227170000_allow_platform_support_staff_permissions.sql', import.meta.url), 'utf8');
  const lists = migration.split('array[').slice(1)
    .map(part => [...part.split(']::text[]')[0].matchAll(/'([^']+)'/g)].map(item => item[1]).sort());
  assert.equal(lists.length, 2, 'expected both table constraint and RPC allow-lists');
  assert.deepEqual(lists[0], lists[1], 'table and RPC permission allow-lists must remain identical');
  const sectionStart = html.indexOf('<div class="formgrid" id="platformStaffPermissions">');
  const sectionEnd = html.indexOf('</div>', sectionStart);
  assert.ok(sectionStart >= 0 && sectionEnd > sectionStart, 'staff permission controls must exist');
  const section = html.slice(sectionStart, sectionEnd);
  const uiPermissions = [...section.matchAll(/value="([^"]+)"/g)].map(item => item[1]).sort();
  assert.deepEqual(uiPermissions, lists[0], 'owner permission checkboxes must match the database allow-list exactly');
});


test('owner live refresh uses one timer and one set of reconnect listeners across sign-ins', () => {
  assert.match(html, /let ownerAuthCheckSequence=0,ownerLiveRefreshTimer=null,ownerRefreshListenersInstalled=false/);
  assert.match(html, /if\(ownerLiveRefreshTimer===null\)ownerLiveRefreshTimer=setInterval\(refreshOwnerLiveOperations,10000\)/);
  assert.match(html, /if\(!ownerRefreshListenersInstalled\)[\s\S]*?window\.addEventListener\('online',refreshOwnerLiveOperations\)[\s\S]*?document\.addEventListener\('visibilitychange',refreshOwnerLiveOperations\)[\s\S]*?ownerRefreshListenersInstalled=true/);
  assert.match(html, /function lockOwnerWorkspace\(\)\{ownerWorkspaceAuthorized=false;stopOwnerLiveRefresh\(\)/);
  const signInStart = html.indexOf("$('#adminSignInBtn').addEventListener('click'");
  const signInEnd = html.indexOf('/* Removed obsolete createCloudOrgBtn handler', signInStart);
  const signIn = html.slice(signInStart, signInEnd);
  assert.doesNotMatch(signIn, /setInterval|addEventListener\('online'|addEventListener\('visibilitychange'/);
});

test('restored owner sessions start live refresh only after the server owner RPC succeeds', () => {
  const start = html.indexOf('async function refreshCloudSession');
  const end = html.indexOf("$('#adminSignInBtn').addEventListener", start);
  const flow = html.slice(start, end);
  assert.match(flow, /const sequence=\+\+ownerAuthCheckSequence/);
  assert.match(flow, /if\(sequence!==ownerAuthCheckSequence\)return/g);
  assert.ok(flow.indexOf("cloud.rpc('get_platform_subscription_dashboard')") < flow.indexOf('unlockOwnerWorkspace()'));
  assert.ok(flow.indexOf('unlockOwnerWorkspace()') < flow.indexOf('startOwnerLiveRefresh()'));
});
