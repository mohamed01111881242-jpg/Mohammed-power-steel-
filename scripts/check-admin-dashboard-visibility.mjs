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
