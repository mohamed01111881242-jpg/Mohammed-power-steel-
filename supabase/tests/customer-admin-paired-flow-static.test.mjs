import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const customer = readFileSync('customer.html', 'utf8');
const admin = readFileSync('admin.html', 'utf8');
const staffPermissionsMigration = readFileSync(
  'supabase/migrations/20261230140000_enable_delegated_support_staff_permissions.sql', 'utf8');
const supportMigration = readFileSync(
  'supabase/migrations/20261213170000_unified_support_ticketing_and_assignment.sql', 'utf8');

// Customer request history must remain scoped to the signed-in customer and tenant.
assert.match(customer,
  /from\('service_requests'\)[\s\S]{0,500}eq\('organization_id',\s*orgId\)[\s\S]{0,160}eq\('created_by',\s*user\.id\)/,
  'customer request history must be scoped by organization and creator');

// Customer offers and negotiations must be scoped to the customer's organization.
assert.match(customer,
  /from\('offers'\)[\s\S]{0,900}eq\('service_requests\.organization_id',\s*customerOrgId\)/,
  'customer offer list must be scoped to the customer organization');
assert.match(customer,
  /from\('negotiation_sessions'\)[\s\S]{0,500}eq\('customer_organization_id',\s*orgId\)/,
  'customer negotiation list must be scoped to the customer organization');

// Private negotiation messages must not be exposed to the customer unless addressed to them.
assert.match(customer,
  /from\('negotiation_messages'\)[\s\S]{0,900}audience\.eq\.both,audience\.eq\.customer_only,sender_user_id\.eq\.'\+user\.id/,
  'customer negotiation thread must filter message audience');

// Customer and platform owner must see the same persisted request lifecycle without exposing drop-off details.
assert.match(customer, /from\('service_request_timeline'\)/,
  'customer request cards must load persisted timeline events');
assert.match(customer, /request_created:'تم إنشاء الطلب'/,
  'customer timeline must translate known event types');
assert.match(admin, /from\('service_request_timeline'\)/,
  'platform admin must have a request timeline monitor');
assert.match(admin, /id,title,request_type,city,organization_id/,
  'admin timeline metadata query must omit customer delivery addresses');
assert.match(admin, /loadPlatformRequestTimeline\];/,
  'full admin refresh must include the customer request timeline');
assert.match(admin, /id="refreshAdminRequestTimeline"/,
  'admin timeline must have a manual refresh action');

// Both customer and provider decisions must use the same server-side decision RPC.
assert.match(customer, /rpc\('respond_to_offer',\s*\{p_offer_id:offerId,p_decision:decision\}\)/,
  'customer offer decisions must use respond_to_offer RPC');
assert.match(admin, /rpc\('respond_to_offer',\s*\{p_offer_id:offerId,p_decision:decision\}\)/,
  'provider offer decisions must use the same respond_to_offer RPC');

// Agreement approval and staff/support administration must remain server-backed.
assert.match(customer, /rpc\('approve_negotiated_agreement'/,
  'customer agreement approval must use the server RPC');
assert.match(admin, /rpc\('approve_negotiated_agreement'/,
  'provider agreement approval must use the server RPC');
assert.match(admin, /rpc\('admin_list_platform_staff'/,
  'staff list must be loaded from the admin RPC');
assert.match(admin, /rpc\('admin_set_platform_staff'/,
  'staff permission changes must use the admin RPC');
assert.match(admin, /from\('platform_admin_audit_log'\)/,
  'admin audit log must remain backed by the audit table');
assert.match(admin, /rpc\('support_list_queue'/,
  'support queue must remain server-backed');


 // Only delegated support permissions are currently active for platform staff.
assert.match(staffPermissionsMigration, /'support\.read','support\.manage'/,
  'staff permission constraint and RPC allowlist must include support permissions');
assert.match(staffPermissionsMigration, /private\.is_platform_admin\(\)/,
  'only the immutable platform owner may grant staff permissions');
assert.match(supportMigration, /admin_check_platform_permission\('support\.read'\)/,
  'support queue must enforce support.read on the server');
assert.match(supportMigration, /admin_check_platform_permission\('support\.manage'\)/,
  'support management actions must enforce support.manage on the server');

// Staff permission UI stays fail-closed until the matching DB migration is applied.
assert.match(admin, /value="support\.read" disabled/,
  'support.read must remain disabled until its database migration is applied');
assert.match(admin, /value="support\.manage" disabled/,
  'support.manage must remain disabled until its database migration is applied');
assert.match(admin, /يتطلب تطبيق ترحيل صلاحيات الدعم/,
  'staff editor must explain why support permissions are disabled');
assert.match(admin, /const platformStaffPresets=\{\};/,
  'no staff preset should be actionable before the database migration');

// Customer and admin must request the same notification bundle revision.
const notificationVersion = 'maaref-notifications.js?v=20261230-sla-audio-unlock-1';
assert.ok(customer.includes(notificationVersion), 'customer page must use the current notification script revision');
assert.ok(admin.includes(notificationVersion), 'admin page must use the current notification script revision');

// Never silently enable the separately gated restaurant checkout in this paired-flow batch.
const restaurantCheckout = readFileSync('restaurant-checkout.html', 'utf8');
assert.match(restaurantCheckout, /const ATOMIC_FOOD_ORDER_RELEASE_ENABLED=false/,
  'atomic restaurant checkout must remain fail-closed pending release approval');

console.log('Customer/admin paired workflow static contract checks passed.');
