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
