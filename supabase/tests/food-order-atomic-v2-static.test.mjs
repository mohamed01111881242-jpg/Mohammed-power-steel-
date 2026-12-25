import assert from 'node:assert/strict';
import { readFileSync, writeFileSync, unlinkSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { spawnSync } from 'node:child_process';

const entitlementRegression = readFileSync('supabase/tests/food-order-atomic-v2-regression.sql', 'utf8');
const proposal = readFileSync('supabase/proposals/food-order-atomic-v2-proposal-2026-12-25.sql', 'utf8');
const pilotPolicyProposal = readFileSync('supabase/proposals/digital-menu-pilot-capability-proposal-2026-12-25.sql', 'utf8');
const fixture = readFileSync('supabase/tests/food-order-atomic-v2-fixture.sql', 'utf8');
const adminAnonProposal = readFileSync('supabase/proposals/admin-notification-anon-execution-guard-2026-12-25.sql', 'utf8');
const adminOwnerProposal = readFileSync('supabase/proposals/admin-notification-owner-only-send-guard-2026-12-25.sql', 'utf8');
const restaurantWorkspace = readFileSync('restaurant.html', 'utf8');
assert.match(pilotPolicyProposal, /tenant\.restaurant_checkout_pilot/);
assert.match(pilotPolicyProposal, /tenant\.digital_menu_pilot/);
assert.match(pilotPolicyProposal, /private\.restaurant_tenant_menu_is_entitled/);
assert.match(pilotPolicyProposal, /create policy "Restaurant managers manage entitled menu"/);
assert.match(pilotPolicyProposal, /revoke execute on function public\.commercial_tenant_set_publication\(uuid,boolean\) from anon/);
assert.match(pilotPolicyProposal, /revoke execute on function public\.commercial_tenant_restaurant_branches_readonly\(uuid,uuid\) from anon/);
assert.match(fixture, /create role service_role nologin bypassrls/);
assert.match(adminAnonProposal, /grant execute on function public\.admin_send_platform_notification[\s\S]*?to authenticated, service_role/);
assert.match(adminOwnerProposal, /private\.is_platform_admin\(\)/);
assert.doesNotMatch(adminOwnerProposal, /private\.has_platform_permission\('reports\.read'\)/);
assert.match(entitlementRegression, /reports\.read staff member unexpectedly sent a platform notification/);
assert.match(entitlementRegression, /WhatsApp consent gating failed/);


assert.match(pilotPolicyProposal, /create or replace function public\.commercial_public_tenant_storefront/);
assert.match(pilotPolicyProposal, /create or replace function public\.commercial_tenant_set_publication/);
assert.match(pilotPolicyProposal, /create or replace function public\.commercial_tenant_restaurant_branches_readonly/);
assert.match(pilotPolicyProposal, /revoke all on function public\.commercial_tenant_set_publication\(uuid,boolean\) from public,anon/);
assert.match(pilotPolicyProposal, /revoke all on function public\.commercial_tenant_restaurant_branches_readonly\(uuid,uuid\) from public,anon/);

assert.match(pilotPolicyProposal, /digital menu publishing has not been enabled by the platform owner/);
assert.match(pilotPolicyProposal, /commercial_scope_access_allowed\([\s\S]*?'tenant',t\.id,'tenant\.digital_menu_pilot'/);

assert.match(pilotPolicyProposal, /private\.is_platform_admin\(\)/);
assert.match(pilotPolicyProposal, /commercial\.audit_log/);
const ownerHtml = readFileSync('commercial-admin.html', 'utf8');
const ownerJs = readFileSync('commercial-owner.js', 'utf8');
assert.match(ownerHtml, /pilotLicenseForm/);
assert.match(ownerHtml, /commercial-owner\.js\?v=11/);
assert.match(ownerJs, /tenant\.restaurant_checkout_pilot/);
assert.match(ownerJs, /tenant\.digital_menu_pilot/);
assert.match(ownerJs, /menuPolicy\?\.is_allowed===true/);
assert.match(ownerJs, /profilePolicy\?\.is_allowed===true/);
assert.match(restaurantWorkspace, /restaurant_menu_management_status/);
assert.match(restaurantWorkspace, /menuManagementAllowed=!error&&data\?\.can_manage_menu===true/);
assert.match(restaurantWorkspace, /!menuManagementAllowed\|\|!\['owner','admin','manager'\]\.includes\(current\.member_role\)/);
assert.match(restaurantWorkspace, /menuManagementNotice/);
assert.match(restaurantWorkspace, /publicMenuSlug\|\|publicMenuCustom/);
assert.match(restaurantWorkspace, /commercial_public_tenant_storefront/);
assert.match(restaurantWorkspace, /commercial_tenant_my_companies/);
assert.match(restaurantWorkspace, /commercial_tenant_update_branding/);
assert.match(restaurantWorkspace, /commercial_tenant_set_publication/);
assert.match(restaurantWorkspace, /commercial_tenant_branch_dashboard/);
assert.match(restaurantWorkspace, /commercial_tenant_restaurant_branches_readonly/);
assert.match(restaurantWorkspace, /commercial_tenant_create_branch/);
assert.match(restaurantWorkspace, /QRCode\.toCanvas/);
assert.match(restaurantWorkspace, /downloadTenantQr/);
assert.match(restaurantWorkspace, /printTenantQr/);
assert.match(restaurantWorkspace, /إتمام الطلب الإلكتروني سيظهر بعد تفعيل تجربة الطلبات/);


assert.match(ownerJs, /commercial_owner_issue_license/);
assert.match(proposal, /private\.restaurant_tenant_checkout_is_entitled/);
assert.match(proposal, /tenant\.restaurant_checkout_pilot/);
assert.doesNotMatch(proposal, /commercial_scope_access_allowed\(\s*'tenant',\s*bt\.id,\s*'tenant\.manage_restaurants'/);
assert.match(entitlementRegression, /missing pilot permission test/);
assert.match(proposal, /Restaurant commercial entitlement is missing/);
assert.match(proposal, /tl\.status in \('active','trialing','grace'\)/);
assert.match(proposal, /tl\.grace_ends_at is not null and tl\.grace_ends_at>=now\(\)/);
assert.match(proposal, /pr\.lifecycle_status in \('pilot','available'\)/);
assert.match(proposal, /le\.entitlement_key='restaurants\.max'/);
assert.match(proposal, /rpg\.revoked_at is null/);
assert.equal((proposal.match(/create or replace function public\.create_food_order_atomic_v2/g) || []).length, 1,
  'proposal must contain one atomic checkout RPC definition');

assert.match(entitlementRegression, /unlicensed restaurant test/);
assert.match(entitlementRegression, /expired license test/);
assert.match(entitlementRegression, /development product test/);
assert.match(entitlementRegression, /reseller tenant entitlement test/);
assert.match(fixture, /tenant\.digital_menu_pilot/);
assert.match(entitlementRegression, /valid reseller\/grace tenant menu owner/);
assert.match(entitlementRegression, /standalone marketplace restaurant behavior was not preserved/);
assert.match(entitlementRegression, /licensed tenant branch could not edit its branch catalog/);
assert.match(entitlementRegression, /expired tenant license unexpectedly allowed catalog editing/);
assert.match(entitlementRegression, /development-only product unexpectedly allowed catalog editing/);
assert.match(entitlementRegression, /without dedicated digital-menu capability unexpectedly edited catalog/);
assert.match(entitlementRegression, /licensed tenant menu owner could not insert a catalog item/);
assert.match(entitlementRegression, /without digital-menu capability unexpectedly inserted a catalog item/);
assert.match(entitlementRegression, /licensed tenant menu owner could not delete an unavailable catalog item/);
assert.match(entitlementRegression, /tenant without digital-menu capability unexpectedly published a storefront/);
assert.match(entitlementRegression, /digital menu storefront must not require checkout permission/);
assert.match(entitlementRegression, /unverified custom domain unexpectedly published a storefront/);
assert.match(entitlementRegression, /verified custom domain did not resolve its licensed digital-menu storefront/);
assert.match(entitlementRegression, /non-member entitlement helper exposed another restaurant license/);
assert.match(entitlementRegression, /authorized digital-menu tenant could not publish storefront/);
assert.match(entitlementRegression, /without digital-menu capability unexpectedly published storefront/);
assert.match(entitlementRegression, /owner could not unpublish storefront after capability was revoked/);
assert.match(entitlementRegression, /tenant owner did not receive linked brand and branch inventory/);
assert.match(entitlementRegression, /without digital-menu capability unexpectedly read branch inventory/);

assert.match(entitlementRegression, /restaurant staff unexpectedly received catalog editing rights/);
assert.match(entitlementRegression, /non-member unexpectedly received catalog editing rights/);
assert.match(entitlementRegression, /scoped restaurant manager could not edit licensed catalog/);
assert.match(entitlementRegression, /manager edited a different tenant restaurant/);
assert.match(entitlementRegression, /manager entitlement helper leaked another tenant entitlement/);
assert.match(entitlementRegression, /restaurant manager unexpectedly received tenant owner branch inventory/);
assert.match(entitlementRegression, /scoped restaurant admin could not edit licensed catalog/);
assert.match(entitlementRegression, /restaurant admin edited a different tenant restaurant/);
assert.match(pilotPolicyProposal, /m\.member_role in \('owner','admin','manager'\)/);
assert.match(pilotPolicyProposal, /m\.user_id=\(select auth\.uid\(\)\)/);



const html = readFileSync('restaurant-checkout.html', 'utf8');
assert.match(html, /const ATOMIC_FOOD_ORDER_RELEASE_ENABLED=false/);
assert.match(html, /db\.rpc\('create_food_order_atomic_v2'/);
assert.match(html, /maaref_food_order_idempotency_key/);
assert.match(html, /sessionStorage\.setItem\('maaref_food_order_idempotency_key'/);
assert.match(html, /sessionStorage\.removeItem\('maaref_food_order_idempotency_key'/);
const keyRemove=html.indexOf("sessionStorage.removeItem('maaref_food_order_idempotency_key')");
const finalized=html.indexOf('orderFinalized=true',html.indexOf("db.rpc('create_food_order_atomic_v2'"));
assert.ok(keyRemove>finalized,'idempotency key must only be cleared after the atomic RPC returns a committed request');
const submitCatch=html.indexOf("}catch(err){",finalized);
const submitFinally=html.indexOf('finally{submitting=false',submitCatch);
assert.ok(submitCatch>finalized&&submitFinally>submitCatch,'checkout error/finally handler must exist');
assert.doesNotMatch(html.slice(submitCatch,submitFinally),/removeItem\('maaref_food_order_idempotency_key'\)/,
  'ambiguous or failed checkout must retain the same idempotency key for safe retry');
assert.match(html, /رقم الطلب: '\+orderCreatedId/);
assert.doesNotMatch(html, /db\.from\('service_requests'\)\.insert/);
assert.doesNotMatch(html, /db\.from\('restaurant_order_items'\)\.insert/);
assert.doesNotMatch(html, /db\.rpc\('save_food_order_handoff'/);

const customer = readFileSync('customer.html', 'utf8');
const handlerStart = customer.indexOf('async function handleCustomerRequestSubmit');
const foodRedirect = customer.indexOf("if($('#requestKind').value==='food_order')", handlerStart);
const legacyRequestInsert = customer.indexOf("db.from('service_requests').insert", handlerStart);
assert.ok(handlerStart >= 0 && foodRedirect > handlerStart && legacyRequestInsert > foodRedirect,
  'customer request handler must route food orders before any legacy request insert');
assert.match(customer.slice(foodRedirect, legacyRequestInsert), /location\.href='\.\/restaurant-checkout\.html'/);
assert.match(customer, /restaurantCart\.push\(\{cartKey,name:item\.name,itemId:item\.id,variantName:variant\?\.name\|\|'السعر الأساسي'/);
assert.match(customer, /addons:chosen/);
assert.match(html, /menu_item_id:x\.itemId\|\|null/);
assert.match(html, /variant_name:x\.variantName\|\|'السعر الأساسي'/);
assert.ok(html.includes("addons:(x.addons||[]).map(a=>String(a.name||''))"),
  'checkout must serialize add-on names, not client-supplied prices');

const inlineScripts = [...html.matchAll(/<script>([\s\S]*?)<\/script>/g)];
assert.equal(inlineScripts.length, 1, 'expected one inline checkout script');
const temp = join(tmpdir(), 'maaref-restaurant-checkout-inline.js');
writeFileSync(temp, inlineScripts[0][1]);
const syntax = spawnSync(process.execPath, ['--check', temp], { encoding: 'utf8' });
unlinkSync(temp);
assert.equal(syntax.status, 0, syntax.stderr || syntax.stdout);
const restaurantInlineScripts = [...restaurantWorkspace.matchAll(/<script(?![^>]*\bsrc=)[^>]*>([\s\S]*?)<\/script>/gi)];
assert.ok(restaurantInlineScripts.length > 0, 'restaurant workspace must contain an inline controller');
for (let i = 0; i < restaurantInlineScripts.length; i++) {
  const restaurantTemp = join(tmpdir(), 'maaref-restaurant-workspace-inline-' + i + '.js');
  writeFileSync(restaurantTemp, restaurantInlineScripts[i][1]);
  const restaurantSyntax = spawnSync(process.execPath, ['--check', restaurantTemp], { encoding: 'utf8' });
  unlinkSync(restaurantTemp);
  assert.equal(restaurantSyntax.status, 0, restaurantSyntax.stderr || restaurantSyntax.stdout);
}
console.log('checkout static safety and inline JavaScript syntax checks passed');


// Release-gate assertions for administrative notification input and anonymous ACL boundaries.
assert.match(adminOwnerProposal, /if p_target_type is null or p_target_type not in \('all','sector','user'\)/);
assert.match(adminOwnerProposal, /p_target_type='sector' and \(p_sector is null or p_sector not in \('customer','provider','restaurant','courier','delivery_company'\)\)/);
assert.match(adminOwnerProposal, /if coalesce\(array_length\(p_channels,1\),0\)=0 or exists/);
assert.match(adminAnonProposal, /grant execute on function public\.admin_list_notification_batches\(\) to authenticated, service_role/);
assert.match(adminAnonProposal, /grant execute on function public\.admin_search_notification_recipients\(text\) to authenticated, service_role/);


assert.match(adminAnonProposal, /revoke all on function public\.admin_list_notification_batches\(\) from public, anon/);
assert.match(adminAnonProposal, /revoke all on function public\.admin_search_notification_recipients\(text\) from public, anon/);
assert.match(adminAnonProposal, /revoke all on function public\.admin_send_platform_notification\(text, uuid, text, text, text, text, text\[\]\) from public, anon/);
const browserSmoke = readFileSync('supabase/tests/browser-entrypoints-smoke.cjs', 'utf8');
assert.match(browserSmoke, /name: "desktop"/);
assert.match(browserSmoke, /name: "mobile"/);
assert.match(browserSmoke, /horizontalOverflow/);
assert.match(browserSmoke, /localAssetFailures/);
assert.match(browserSmoke, /atomic release disabled/);
assert.match(browserSmoke, /rpcCalls !== 0/);
assert.match(browserSmoke, /cartPreserved/);
assert.match(browserSmoke, /hostile public menu content/);
assert.match(browserSmoke, /hostile fixture data executed script/);
assert.match(browserSmoke, /invalid brand colors were not replaced with safe defaults/);
assert.match(browserSmoke, /owner adds menu item with Arabic size\/add-on prices/);
assert.match(browserSmoke, /Arabic numerals\/decimal sizes were not parsed correctly/);
assert.match(browserSmoke, /saved item was not scoped to the selected restaurant/);
