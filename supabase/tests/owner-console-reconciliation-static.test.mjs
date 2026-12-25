/* Re-run reconciliation CI after the documentation-only checkpoint. */
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { spawnSync } from 'node:child_process';
import { Script } from 'node:vm';

const html = readFileSync('commercial-admin.html', 'utf8');
const js = readFileSync('commercial-owner.js', 'utf8');
const deploy = readFileSync('.github/workflows/deploy-pages.yml', 'utf8');
const checkout = readFileSync('restaurant-checkout.html', 'utf8');
const remittanceProposal = readFileSync('supabase/proposals/reseller-remittance-void-invoice-guard-2026-12-25.sql', 'utf8');
const notificationAclProposal = readFileSync('supabase/proposals/admin-notification-anon-execution-guard-2026-12-25.sql', 'utf8');
const notificationOwnerGuardProposal = readFileSync('supabase/proposals/admin-notification-owner-only-send-guard-2026-12-25.sql', 'utf8');
const menuPilotProposal = readFileSync('supabase/proposals/digital-menu-pilot-capability-proposal-2026-12-25.sql', 'utf8');
const financeDesign = readFileSync('docs/financial-idempotency-and-void-invoice-design-2026-12-25.md', 'utf8');
const pilotHandler = js.slice(js.indexOf("$('pilotLicenseForm').addEventListener"), js.indexOf("$('planForm').addEventListener"));

const ids = [...html.matchAll(/\bid="([^"]+)"/g)].map((m) => m[1]);
assert.equal(ids.length, new Set(ids).size, 'HTML contains duplicate IDs');

const idSet = new Set(ids);
const refs = [...js.matchAll(/\$\('([^']+)'\)/g)].map((m) => m[1]);
const missing = [...new Set(refs.filter((id) => !idSet.has(id)))];
assert.deepEqual(missing, [], 'JavaScript references missing HTML IDs');

const syntax = spawnSync(process.execPath, ['--check', 'commercial-owner.js'], { encoding: 'utf8' });
assert.equal(syntax.status, 0, syntax.stderr || syntax.stdout || 'JavaScript syntax check failed');

const rpcNames = [...new Set([...js.matchAll(/\.rpc\('([^']+)'/g)].map((m) => m[1]))];
assert.equal(rpcNames.length, 24, 'Unexpected owner RPC surface; review before changing this contract');

assert.match(html, /commercial-owner\.js\?v=11/, 'Owner console script cache version was not bumped');
assert.match(html, /toggle\?\.addEventListener\("click"/, 'Mobile owner navigation must have one HTML click handler');
assert.doesNotMatch(js, /ownerNavToggle.*addEventListener/, 'Duplicate mobile navigation handler must not be present in owner JavaScript');
assert.match(js, /savedCount\+\+/, 'Permission save must count successful writes for partial-failure reporting');
assert.match(js, /await refreshAccessTargets\(\);suffix=/, 'Permission save must refresh actual state after a partial failure');
assert.match(deploy, /workflow_dispatch:[\\s\\S]*?confirm_deploy:[\\s\\S]*?inputs\\.confirm_deploy == 'DEPLOY'/, 'Root Pages deployment must require explicit manual release confirmation');
assert.doesNotMatch(deploy, /^\\s+push:/m, 'Root Pages must not deploy automatically on main pushes');
assert.match(deploy, /release\/maaref-launch-2026-12-19/, 'Commercial release preview checkout was lost');
assert.match(deploy, /rm -f _site\/CNAME/, 'Unapproved custom domain must stay out of Pages artifact');


assert.match(js, /async function reloadFinanceAndVerify/,'Finance mutation flow must refresh and verify server state');
assert.match(js, /تم إرسال العملية، لكن لم يظهر التغيير المتوقع/,'Finance UI must not claim success when refreshed state is missing');
assert.match(js, /لا تعِد تنفيذ العملية قبل مراجعة سجل المالية/,'Finance UI must warn against blind retries after refresh failure');
assert.match(js, /after-before>=amount-0\.005/,'Central payment verification must compare ledger totals before and after');
assert.match(js, /status===expected/,'Collection and remittance reviews must verify resulting status');

assert.match(remittanceProposal, /v_invoice\.status = 'void'/,'Remittance proposal must guard void invoice status');
assert.match(remittanceProposal, /p_decision = 'confirm' and v_invoice\.status = 'void'/,'Owner review must block confirmation but permit rejection on void invoices');
assert.match(remittanceProposal, /SET search_path TO ''/,'Remittance proposal must preserve empty search_path');
assert.match(remittanceProposal, /commercial_owner_review_collection_report/,'Collection report review proposal must be included');
assert.match(remittanceProposal, /p_decision = 'verify' and v_invoice\.status = 'void'/,'Collection report verification must reject void invoices');
assert.ok(notificationAclProposal.toLowerCase().includes('revoke all on function public.admin_list_notification_batches() from public, anon'), 'Notification ACL proposal must revoke anonymous batch-list execution');
assert.ok(notificationAclProposal.toLowerCase().includes('revoke all on function public.admin_search_notification_recipients(text) from public, anon'), 'Notification ACL proposal must revoke anonymous recipient-search execution');
assert.ok(notificationAclProposal.toLowerCase().includes('revoke all on function public.admin_send_platform_notification(text, uuid, text, text, text, text, text[]) from public, anon'), 'Notification ACL proposal must revoke anonymous send execution');
assert.ok(/grant execute on function public\.admin_send_platform_notification[\s\S]*?to authenticated, service_role/i.test(notificationAclProposal), 'Notification ACL proposal must preserve authenticated and service-role access');
assert.doesNotMatch(notificationAclProposal, /commercial_public_tenant_storefront/i, 'Public storefront must not be included in admin ACL revocations');

assert.match(financeDesign, /unique constraint on `\(actor_user_id, operation_key, idempotency_key\)`/,'Idempotency design must scope a unique request key by actor and operation');
assert.match(financeDesign, /Same actor\/key\/same payload repeated concurrently/,'Regression matrix must include concurrent retry tests');
assert.match(financeDesign, /key reuse with different payload/,'Idempotency design must reject payload mismatch');
assert.match(checkout, /const ATOMIC_FOOD_ORDER_RELEASE_ENABLED=false/, 'Restaurant checkout must remain fail-closed');
assert.match(checkout, /if\(!ATOMIC_FOOD_ORDER_RELEASE_ENABLED\)/, 'Checkout submit handler must stop before writes');
assert.ok(checkout.indexOf("if(!ATOMIC_FOOD_ORDER_RELEASE_ENABLED)") < checkout.indexOf("db.rpc('create_food_order_atomic_v2'"), 'Checkout guard must precede the atomic RPC');
assert.doesNotMatch(checkout, /db\.from\('service_requests'\)\.insert/,'Checkout must not create parent orders through the legacy client write');
assert.doesNotMatch(checkout, /db\.from\('restaurant_order_items'\)\.insert/,'Checkout must not write item rows separately');
assert.doesNotMatch(checkout, /db\.rpc\('save_food_order_handoff'/,'Checkout must not save handoff in a separate RPC');
assert.match(checkout, /لم يتم تنفيذ أي عملية حفظ/, 'Checkout must explain that no write occurred while disabled');

assert.match(html, /id="pilotLicenseForm"/, 'Dedicated pilot license form must exist');
assert.match(html, /id="pilotReadiness"/, 'Pilot readiness panel must exist');
assert.match(js, /async function refreshPilotReadiness\(\)/, 'Pilot readiness preflight must be implemented');
assert.match(js, /let pilotReadinessSequence=0/, 'Pilot readiness checks must reject stale asynchronous results');
assert.match(js, /const pilotReady=await refreshPilotReadiness\(\)/, 'Pilot license submit must consume the readiness result');
assert.match(js, /let pilotReadinessSequence=0,pilotLicenseSubmitting=false/, 'Pilot submit state must prevent duplicate concurrent license requests');
assert.match(pilotHandler, /if\(pilotLicenseSubmitting\)return;/, 'Pilot submit handler must reject duplicate submissions');
assert.match(pilotHandler, /finally\{pilotLicenseSubmitting=false;await refreshPilotReadiness\(\);\}/, 'Pilot license button must be re-gated only after submission completes');
assert.match(js, /button\.disabled=!ready\|\|pilotLicenseSubmitting/, 'Readiness refresh must not re-enable the submit button while a license request is pending');
assert.doesNotMatch(pilotHandler, /b\.disabled=false/, 'Pilot submission must never blindly re-enable the license button');
assert.match(js, /!!product&&product\.lifecycle_status==='pilot'/, 'Pilot issuance must require pilot product lifecycle');
assert.match(js, /entitlement_key==='restaurants\.max'/, 'Pilot issuance must check restaurant capacity entitlement');
assert.match(js, /Number\(row\?\.entitlement_value\)===1/, 'Pilot issuance must require exactly one restaurant entitlement');
assert.match(js, /checkoutPolicy\?\.is_allowed===true/, 'Pilot issuance must require the dedicated checkout capability');
assert.match(js, /tenant\.digital_menu_pilot/, 'Pilot issuance must require the dedicated digital-menu catalog capability');
assert.match(js, /menuPolicy\?\.is_allowed===true/, 'Pilot issuance must require the menu catalog capability');
assert.match(js, /profilePolicy\?\.is_allowed===true/, 'Pilot issuance must require company branding and publication permission');
assert.match(js, /tenant\.manage_profile/, 'Pilot preflight must include the existing scoped profile capability');
assert.match(js, /checkoutPolicy\?\.is_allowed===true/, 'Pilot issuance must separately require checkout capability');
assert.match(js, /tenant\.digital_menu_pilot','تعديل كتالوج المنيو التجريبي',true/, 'Owner permission catalog must expose the implemented digital-menu pilot capability');
assert.match(js, /tenant\.restaurant_checkout_pilot','إتمام طلبات تجربة المنيو المحدودة',true/, 'Owner permission catalog must keep checkout capability separate');
assert.match(menuPilotProposal, /private\.restaurant_tenant_menu_is_entitled/, 'Menu RLS proposal must include the server-side tenant entitlement helper');
assert.match(menuPilotProposal, /tenant\.digital_menu_pilot/, 'Menu RLS proposal must use the dedicated catalog capability');
assert.match(menuPilotProposal, /drop policy if exists "Restaurant managers manage menu"/, 'Menu RLS proposal must replace the original manager-only policy');
assert.match(menuPilotProposal, /tenant_branches[\s\S]*?branch_status='active'/, 'Menu RLS proposal must scope tenant branches');
assert.match(menuPilotProposal, /mapped_organization_id=p_restaurant_organization_id/, 'Menu RLS proposal must also protect legacy mapped tenant organizations');
assert.match(menuPilotProposal, /where o\.id=restaurant_menu_items\.organization_id and o\.account_type='restaurant'/, 'Menu RLS USING must verify restaurant organization type');
assert.match(menuPilotProposal, /source_type='reseller'[\s\S]*?reseller_product_grants/, 'Menu RLS proposal must validate reseller grants');

assert.match(js, /شروط التجربة غير مكتملة/, 'Pilot issuance must stop when readiness is incomplete');
assert.match(html, /id="pilotLicensePrice"[^>]*readonly/, 'Pilot price must be read-only');
assert.match(js, /filter\(t=>t\.id===pilotTenantId\)/, 'Pilot license selector must be restricted to the approved tenant');
assert.match(js, /p\.code==='pilot_30d'&&Number\(p\.price\)===0&&p\.currency==='EGP'/, 'Pilot plan selector must require the zero-price EGP pilot plan');
assert.match(js, /p_purchased_price:0/, 'Pilot license RPC must always submit zero price');
assert.match(js, /tenant\.restaurant_checkout_pilot/, 'Pilot must use the dedicated scoped capability');
assert.match(js, /\['tenant\.restaurant_checkout_pilot','tenant\.digital_menu_pilot'\]\.includes\(key\)&&id!=='37750f99-02d4-436e-bb12-c26956b6601b'/, 'Pilot capabilities must not be grantable to other tenants from owner console');

console.log(JSON.stringify({
  htmlIds: ids.length,
  javascriptElementReferences: refs.length,
  missingIds: missing.length,
  ownerRpcNames: rpcNames.length,
  javascriptSyntax: 'passed',
  mobileOwnerNavigation: 'wired',
  rootDeployment: 'manual-explicit-confirmation',
  commercialReleasePreview: 'preserved',
  customDomainCname: 'removed from artifact'
}, null, 2));

assert.match(notificationOwnerGuardProposal, /private\.is_platform_admin\(\)/i, 'Platform notification sending must require platform-admin authorization');
assert.match(notificationOwnerGuardProposal, /p_target_type is null or p_target_type not in/i, 'Notification send must reject NULL target type');
assert.match(notificationOwnerGuardProposal, /p_target_type='sector' and \(p_sector is null or p_sector not in/i, 'Sector notification send must reject NULL sector');
assert.doesNotMatch(notificationOwnerGuardProposal, /has_platform_permission\s*\(\s*'reports\.read'\s*\)/i, 'Read-only reports permission must not authorize notification sending');
assert.match(notificationOwnerGuardProposal, /security definer[\s\S]*?set search_path to ''/i, 'Notification send guard must preserve hardened SECURITY DEFINER search_path');

const sportsBookingProposal = readFileSync('supabase/proposals/sports-first-booking-engine-v1-proposal-2026-12-25.sql', 'utf8');

assert.match(sportsBookingProposal, /create extension if not exists btree_gist with schema extensions/i, 'Booking overlap protection must declare its btree_gist prerequisite');
assert.match(sportsBookingProposal, /constraint booking_reservations_no_overlap\s+exclude using gist \(resource_id with =, blocked_during with &&\)/i, 'Active reservations must have a database-enforced non-overlap constraint including buffer time');
assert.match(sportsBookingProposal, /unique \(customer_id,idempotency_key\)/i, 'Booking creation must have a customer-scoped idempotency key');
assert.match(sportsBookingProposal, /pg_advisory_xact_lock\(hashtextextended/i, 'Booking retries must serialize by customer and idempotency key');
assert.match(sportsBookingProposal, /idempotency_payload is distinct from v_payload/i, 'Booking idempotency must reject key reuse with changed payload');
assert.match(sportsBookingProposal, /for update of r/i, 'Booking creation must lock the resource before validating availability');
assert.match(sportsBookingProposal, /booking_price_rules[\s\S]*?hourly_rate[\s\S]*?v_amount := round\(v_rate/i, 'Booking price must be calculated from server-side price rules');
assert.match(sportsBookingProposal, /hold_expires_at<=now\(\)/i, 'Expired pending holds must be cleared before availability is checked');
assert.match(sportsBookingProposal, /private\.has_org_role\(v_org_id,array\['owner','admin','manager','staff'\]\)/i, 'Booking decisions must be scoped to venue staff membership');
assert.match(sportsBookingProposal, /revoke all on function public\.booking_create_reservation[\s\S]*?from public,anon/i, 'Anonymous callers must not create reservations');
assert.match(sportsBookingProposal, /booking_customer_cancel[\s\S]*?customer_id=v_uid/i, 'Customer cancellation must be limited to the reservation owner');
assert.match(sportsBookingProposal, /with expired as \([\s\S]*?event_type,reason[\s\S]*?'expired','pending_hold_timeout'/i, 'Opportunistic hold expiry must emit an audited expiration event');
assert.match(sportsBookingProposal, /booking_reservations_expired_holds_idx[\s\S]*?on public\.booking_reservations\(hold_expires_at,id\)[\s\S]*?where status='pending'/i, 'Pending hold expiry sweeps must have a bounded lookup index');


assert.match(sportsBookingProposal, /booking_providers_cancellation_policy_valid check[\s\S]*?between 0 and 10080/i, 'Provider cancellation cutoff must be a bounded integer in the persisted policy');
assert.match(sportsBookingProposal, /policy_snapshot[\s\S]*?cancellation_cutoff_minutes/i, 'Customer cancellation must enforce the policy snapshot captured at booking time');
assert.match(sportsBookingProposal, /starts_at-make_interval\(mins=>v_cancel_cutoff_minutes\)<=now\(\)/i, 'Cancellation must close at the configured cutoff, not merely at reservation start');
assert.match(sportsBookingProposal, /saved cancellation policy is invalid/i, 'Malformed or legacy cancellation snapshots must fail closed');
assert.ok(sportsBookingProposal.includes("~ '^(0|[1-9][0-9]{0,4})$'"), 'Cancellation policy regex must remain complete in SQL');
assert.match(sportsBookingProposal, /then \(cancellation_policy->>'customer_cancel_cutoff_minutes'\)::integer between 0 and 10080/i, 'Policy integer casts must be guarded against malformed JSON numbers');
const bookingManagementPolicyText = readFileSync('supabase/proposals/booking-owner-management-rpcs-v1-proposal-2026-12-25.sql', 'utf8');
assert.match(bookingManagementPolicyText, /p_cancellation_policy jsonb default '\{"customer_cancel_cutoff_minutes":0\}'::jsonb/i, 'Owner registration must default to the explicit cancellation policy');
assert.match(bookingManagementPolicyText, /not \(case[\s\S]*?then \(coalesce\(p_cancellation_policy[\s\S]*?between 0 and 10080[\s\S]*?else false[\s\S]*?end\) then/i, 'Owner cancellation policy validation must guard integer casts');


assert.match(sportsBookingProposal, /policy_snapshot/i, 'Reservation must preserve the policy shown at booking time');
assert.match(sportsBookingProposal, /blocked_starts_at[\s\S]*?blocked_ends_at[\s\S]*?v_buffer_minutes/i, 'Resource cleanup buffers must be included in conflict detection');
assert.match(sportsBookingProposal, /p_decision is null or p_decision not in/i, 'Booking decision RPC must reject NULL decisions');

assert.match(sportsBookingProposal, /booking_price_rules_no_same_priority_overlap[\s\S]*?coalesce\(weekday,-1\)[\s\S]*?int4range\([\s\S]*?priority with =/i, 'Active same-priority price windows must not overlap within the same weekday scope');
assert.match(sportsBookingProposal, /min_duration_minutes between 30 and 180 and mod\(min_duration_minutes,30\)=0/i, 'Price rules must use only supported 30-minute duration increments');
assert.match(sportsBookingProposal, /pg_timezone_names[\s\S]*?Bookings are unavailable on timezone transition dates/i, 'Reservation creation must reject invalid or DST-transition venue dates');
assert.match(sportsBookingProposal, /order by \(pr\.weekday is not null\) desc,pr\.priority desc,pr\.created_at,pr\.id/i, 'Price selection must have deterministic precedence');
const bookingManagementProposal = readFileSync('supabase/proposals/booking-owner-management-rpcs-v1-proposal-2026-12-25.sql', 'utf8');

assert.match(bookingManagementProposal, /private\.has_org_role\(p_organization_id,array\['owner','admin'\]\)/i, 'Booking provider registration must be owner/admin only');
assert.match(bookingManagementProposal, /p_activity_code is null or p_activity_code not in/i, 'Booking provider registration must reject NULL activity codes');
assert.match(bookingManagementProposal, /p_weekday is null or p_weekday not between 0 and 6/i, 'Weekly-hours RPC must explicitly reject a null weekday');
assert.match(bookingManagementProposal, /p_min_duration_minutes is null or p_min_duration_minutes not between 30 and 180[\s\S]*?mod\(p_min_duration_minutes,30\)<>0/i, 'Owner price-rule RPC must reject unsupported duration increments');

assert.match(bookingManagementProposal, /sports_venue[\s\S]*?ملعب[\s\S]*?منشأة رياضية/i, 'Sports provider registration must validate the sports specialty');
assert.match(bookingManagementProposal, /private\.has_org_role\(v_org_id,array\['owner','admin','manager'\]\)/i, 'Resource and schedule writes must be scoped to venue managers');
assert.match(bookingManagementProposal, /Add operating hours and at least one active price rule before activating this resource/i, 'Resource activation must require hours and prices');
assert.match(bookingManagementProposal, /booking_owner_set_provider_status[\s\S]*?o\.is_listed and o\.is_verified[\s\S]*?booking_resource_hours[\s\S]*?booking_price_rules/i, 'Provider activation must require verification, listing, hours, and pricing');
assert.match(bookingManagementProposal, /revoke all on function public\.booking_owner_save_resource[\s\S]*?from public,anon/i, 'Anonymous callers must not write booking resources');
assert.match(bookingManagementProposal, /revoke all on function public\.booking_owner_save_price_rule[\s\S]*?from public,anon/i, 'Anonymous callers must not write booking prices');


const bookingHardeningProposal = readFileSync('supabase/proposals/booking-availability-and-owner-lock-hardening-v1-proposal-2026-12-25.sql', 'utf8');
assert.match(bookingHardeningProposal, /Bookings are unavailable on timezone transition dates/i, 'Availability must hide dates with timezone offset transitions');
assert.match(bookingHardeningProposal, /b\.blocked_during && tstzrange\([\s\S]*?g\.slot_local at time zone v_provider\.timezone/i, 'Availability must compare the candidate slot against the existing reservation buffer exactly once');
assert.doesNotMatch(bookingHardeningProposal, /g\.slot_local at time zone v_provider\.timezone\)\s*- make_interval\(mins=>v_resource\.buffer_minutes\)/i, 'Availability must not double-apply the resource buffer');

assert.ok(bookingHardeningProposal.includes('create or replace function public.booking_list_available_slots(') && bookingHardeningProposal.includes('p_local_date date'), 'Customer booking must have a server availability RPC');
assert.match(bookingHardeningProposal, /r\.slot_increment_minutes=30/i, 'Availability must fail closed for slot increments not supported by create RPC');
assert.match(bookingHardeningProposal, /b\.status='confirmed' or b\.hold_expires_at>now\(\)/i, 'Expired pending holds must not block customer availability');
assert.match(bookingHardeningProposal, /blocked_during && tstzrange/i, 'Availability must account for resource buffer intervals');
assert.match(bookingHardeningProposal, /price_amount',round\(x\.hourly_rate::numeric\/2,2\)/i, 'Availability must show server-side half-hour price');
assert.match(bookingHardeningProposal, /revoke all on function public\.booking_list_available_slots\(uuid,date\) from public,anon/i, 'Availability RPC must explicitly revoke default execution grants');
assert.match(bookingHardeningProposal, /grant execute on function public\.booking_list_available_slots\(uuid,date\) to anon,authenticated/i, 'Only public availability RPC may be called without authentication');
assert.ok(bookingHardeningProposal.indexOf('if not private.has_org_role(v_org_id') < bookingHardeningProposal.indexOf('for update;'), 'Owner authorization must happen before locking a booking row');
assert.match(bookingHardeningProposal, /select b\.\* into v_booking[\s\S]*?for update;/i, 'Owner decision must lock the reservation row without an invalid multi-target composite INTO');
assert.match(bookingHardeningProposal, /select p\.organization_id into v_locked_org_id/i, 'Owner decision must re-read organization scope after lock acquisition');
assert.match(bookingHardeningProposal, /v_locked_org_id is distinct from v_org_id/i, 'Owner decision must re-check organization scope after lock acquisition');

assert.match(sportsBookingProposal, /slot_increment_minutes integer not null default 30 check \(slot_increment_minutes = 30\)/i, 'Phase 1 booking schema must enforce the only supported 30-minute increment');
assert.match(bookingManagementProposal, /p_slot_increment_minutes <> 30/i, 'Owner resource RPC must reject increments not supported by the create and availability RPCs');

const bookingOwnerReadProposal = readFileSync('supabase/proposals/booking-owner-read-scope-v1-proposal-2026-12-25.sql', 'utf8');
for (const policyName of ['booking_providers_owner_read','booking_resources_owner_read','booking_hours_owner_read','booking_exceptions_owner_read','booking_prices_owner_read']) {
  assert.match(bookingOwnerReadProposal, new RegExp('create policy ' + policyName, 'i'), 'Owner workspace must be able to read ' + policyName);
}
assert.match(bookingOwnerReadProposal, /for select to authenticated/i, 'Draft booking configuration reads must require authentication');
assert.match(bookingOwnerReadProposal, /private\.has_org_role\(organization_id,array\['owner','admin','manager'\]\)/i, 'Provider configuration reads must be organization scoped');
assert.doesNotMatch(bookingOwnerReadProposal, /for select to anon[\s\S]*?private\.has_org_role/i, 'Anonymous users must not receive owner-scoped booking configuration');

const bookingCronProposal = readFileSync('supabase/proposals/booking-notification-cron-schedule-v1-proposal-2026-12-25.sql', 'utf8');
assert.match(bookingCronProposal, /cron\.schedule\([\s\S]*?maaref-booking-notification-dispatch-every-minute[\s\S]*?\* \* \* \* \*/i, 'Booking notification worker must have a bounded one-minute scheduler proposal');
assert.match(bookingCronProposal, /vault\.decrypted_secrets[\s\S]*?maaref_project_url[\s\S]*?maaref_service_role_key/i, 'Scheduler must read existing Vault secrets without embedding credentials');
assert.match(bookingCronProposal, /functions\/v1\/booking-notification-dispatcher/i, 'Scheduler must call the dedicated booking worker');
assert.match(bookingCronProposal, /timeout_milliseconds := 15000/i, 'Scheduler HTTP calls must use a bounded timeout');
assert.doesNotMatch(bookingCronProposal, /eyJ[a-zA-Z0-9_-]{20,}\./, 'Scheduler proposal must not embed a JWT or service-role secret');
const bookingDispatcher = readFileSync('supabase/functions/booking-notification-dispatcher/index.ts', 'utf8');
assert.match(bookingDispatcher, /booking_expire_stale_holds[\s\S]*?p_limit: 100[\s\S]*?booking_claim_notification_outbox/i, 'Worker must expire stale holds before claiming notifications');
assert.match(bookingDispatcher, /booking_claim_notification_outbox/i, 'Booking notification worker must claim rows through the lease RPC');
assert.match(bookingDispatcher, /action === "auth-check"[\s\S]*?booking_notification_outbox[\s\S]*?database_ready: true/i, 'Worker auth-check must verify the booking outbox schema before reporting ready');
assert.match(bookingDispatcher, /retryError \? "lease_or_retry_update_failed" : "retry_or_dead"/i, 'Worker must surface failures to record a retry instead of silently swallowing them');

assert.match(bookingDispatcher, /booking_finish_notification_outbox/i, 'Booking notification worker must finish rows through the lease-checked RPC');
assert.match(bookingDispatcher, /claims\.role === "service_role"[\s\S]*?claims\.ref === projectRef/i, "Booking notification worker must require this project service-role JWT");
assert.match(bookingDispatcher, /member_role", \["owner", "admin", "manager", "staff"\]/i, 'Organization booking notices must be limited to organization members');
assert.match(bookingDispatcher, /maaref_notifications[\s\S]*?onConflict: "user_id,event_key"[\s\S]*?ignoreDuplicates: true/i, 'Notification fan-out must be idempotent per recipient and booking event');
assert.match(bookingDispatcher, /in_app_enabled/i, 'Booking notification worker must respect in-app notification preferences');
assert.match(bookingDispatcher, /category: "system"/i, 'Booking notifications must use an allowed existing notification category');
assert.doesNotMatch(bookingDispatcher, /META_WHATSAPP|webpush\.sendNotification|graph\.facebook\.com/i, 'Booking worker must not bypass the existing notification delivery dispatcher');
assert.match(bookingDispatcher, /targetPath = row\.recipient_scope === "customer" \? "customer\.html" : "provider\.html"/i, 'Booking notifications must link to existing customer/provider entry points');
const bookingOutboxProposal = readFileSync('supabase/proposals/booking-notification-outbox-v1-proposal-2026-12-25.sql', 'utf8');
assert.match(bookingOutboxProposal, /auth\.jwt\(\)->>'role'/i, 'Service worker authorization must use the current JWT role claim');
assert.doesNotMatch(bookingOutboxProposal, /auth\.role\(\)/i, 'Deprecated auth.role() must not be used for worker authorization');

assert.match(bookingOutboxProposal, /unique\(event_id,recipient_scope\)/i, 'Booking outbox must be idempotent per event and recipient scope');
assert.match(bookingOutboxProposal, /after insert on public\.booking_reservation_events/i, 'Booking event insertion must enqueue notification intents transactionally');
assert.match(bookingOutboxProposal, /recipient_user_id uuid references auth\.users/i, 'Customer notifications must be scoped to a user identity');
assert.match(bookingOutboxProposal, /revoke all on public\.booking_notification_outbox from public,anon,authenticated/i, 'Clients must not access the notification outbox');
assert.doesNotMatch(bookingOutboxProposal, /grant (select|insert|update|delete)[^;]*booking_notification_outbox to service_role/i, 'Service workers must use lease-checked RPCs instead of direct outbox table writes');
assert.match(bookingOutboxProposal, /add column if not exists lease_token uuid/i, 'Outbox proposal must upgrade earlier test drafts with lease tokens');
assert.match(bookingOutboxProposal, /check \(status in \('pending','processing','delivered','dead'\)\)/i, 'Outbox status must include a terminal dead-letter state only');
assert.match(bookingOutboxProposal, /check \(attempt_count between 0 and 8\)/i, 'Outbox attempts must be bounded');

assert.ok(bookingOutboxProposal.includes("if coalesce(auth.jwt()->>'role','') <> 'service_role'"), 'Outbox claim must require the current service-role JWT claim');
assert.match(bookingOutboxProposal, /for update skip locked/i, 'Outbox worker must claim rows without duplicate concurrent processing');
assert.match(bookingOutboxProposal, /locked_until=now\(\)\+interval '2 minutes'/i, 'Outbox worker must use expiring processing leases');
assert.match(bookingOutboxProposal, /lease_token uuid/i, 'Each claimed notification must have a unique lease token');
assert.match(bookingOutboxProposal, /booking_finish_notification_outbox[\s\S]*?lease_token=p_lease_token[\s\S]*?locked_until>now\(\)/i, 'Only the current unexpired lease holder may finish an outbox item');
assert.match(bookingOutboxProposal, /status='dead'[\s\S]*?attempt_count>=8/i, 'Notification retries must terminate after the configured attempt limit');
assert.match(bookingOutboxProposal, /available_at=now\(\)\+make_interval\(mins=>least\(60/i, 'Failed notifications must use bounded exponential backoff');
assert.match(bookingOutboxProposal, /booking_expire_stale_holds[\s\S]*?for update skip locked[\s\S]*?event_type,reason[\s\S]*?'expired'/i, 'Expired holds must be swept in batches and emit lifecycle events');
assert.match(bookingOutboxProposal, /grant execute on function public\.booking_finish_notification_outbox\(uuid,uuid,boolean,text\) to service_role/i, 'Only the service worker may finish notification delivery');


const bookingPublicPrivacyProposal = readFileSync('supabase/proposals/booking-public-column-privacy-v1-proposal-2026-12-25.sql', 'utf8');
assert.match(bookingPublicPrivacyProposal, /revoke select on table public\.booking_providers from public,anon/i, 'Anonymous users must not read all provider columns');
assert.match(bookingPublicPrivacyProposal, /grant select \(id,organization_id,activity_code,timezone,status,created_at,updated_at\)[\s\S]*?to anon/i, 'Provider public reads must exclude creator and internal cancellation policy');
assert.match(bookingPublicPrivacyProposal, /grant select \(id,provider_id,resource_name,resource_kind,capacity,slot_increment_minutes,is_active,created_at,updated_at\)[\s\S]*?to anon/i, 'Resource public reads must exclude internal metadata and buffer configuration');
assert.match(bookingPublicPrivacyProposal, /grant select \(id,resource_id,weekday,opens_at,closes_at,is_closed\)[\s\S]*?to anon/i, 'Public weekly hours must expose only schedule fields');
assert.match(bookingPublicPrivacyProposal, /grant select \(id,resource_id,exception_date,opens_at,closes_at,is_closed\)[\s\S]*?to anon/i, 'Public exceptions must exclude internal notes');
assert.match(bookingPublicPrivacyProposal, /revoke select on table public\.booking_reservations,public\.booking_reservation_events from public,anon/i, 'Anonymous users must never read reservations or event history');

assert.match(bookingPublicPrivacyProposal, /revoke select on table public\.booking_providers from public,anon/i, 'Provider full-column reads must be revoked from PUBLIC as well as anon');
assert.match(bookingPublicPrivacyProposal, /revoke select on table public\.booking_resources from public,anon/i, 'Resource full-column reads must be revoked from PUBLIC as well as anon');


// Sports venue owner workspace: verify safe gated UI wiring and parse every inline script.
const providerHtml = readFileSync('provider.html', 'utf8');
assert.match(providerHtml, /data-provider-page-link="sportsBooking"/, 'Provider navigation must expose the sports booking workspace');
assert.match(providerHtml, /id="sportsBooking"/, 'Sports booking workspace page must exist');
assert.match(providerHtml, /id="bookingReservationQueue"/, 'Sports owner workspace must expose the incoming reservation queue');
assert.match(providerHtml, /booking_reservations[\s\S]*?booking_owner_decide/, 'Sports owner queue must read scoped reservations and submit server-side decisions');
assert.match(providerHtml, /p_reservation_id:reservationId,p_decision:decision,p_reason:reason/, 'Owner decisions must use the exact reviewed RPC argument contract');
assert.match(providerHtml, /id="bookingExceptionForm"/, 'Sports owner workspace must expose resource exception management');
assert.match(providerHtml, /booking_owner_save_exception[\s\S]*?p_exception_date:[\s\S]*?p_is_closed:/, 'Resource exceptions must use the reviewed RPC contract');
assert.match(providerHtml, /data-booking-decision="confirm"[\s\S]*?data-booking-decision="reject"/, 'Pending reservations must expose confirm and reject actions');
for (const rpc of ['booking_owner_register_provider','booking_owner_save_resource','booking_owner_save_hours','booking_owner_save_price_rule']) {
  assert.ok(providerHtml.includes(rpc), 'Sports owner workspace must call ' + rpc);
}
assert.match(providerHtml, /booking_providers[\s\S]*?booking_resources/, 'Sports owner workspace must read provider and resource configuration');
assert.match(providerHtml, /p_is_active:false/, 'New resources must remain inactive until schedules and prices are configured');
const inlineScripts = [...providerHtml.matchAll(/<script(?![^>]*\bsrc=)[^>]*>([\s\S]*?)<\/script>/gi)];
for (let i = 0; i < inlineScripts.length; i++) {
  const source = inlineScripts[i][1].trim();
  if (source) new Script(source, { filename: 'provider-inline-' + i + '.js' });
}


// Customer sports booking surface: validate RPC contracts and script syntax.
const customerHtml = readFileSync('customer.html', 'utf8');
assert.match(customerHtml, /id="sportsBookingCustomer"/, 'Customer marketplace must expose the sports booking section');
for (const rpc of ['booking_list_available_slots','booking_create_reservation','booking_customer_cancel']) {
  assert.ok(customerHtml.includes(rpc), 'Customer sports booking flow must call ' + rpc);
}
assert.ok(customerHtml.includes("timeZone:'Africa/Cairo'"), 'Customer date selection must use the venue timezone');
const customerScriptStart = customerHtml.indexOf('<script id="maaref-sports-customer-booking-v1">');
const customerScriptEnd = customerHtml.indexOf('</script>', customerScriptStart);
assert.ok(customerScriptStart >= 0 && customerScriptEnd > customerScriptStart, 'Customer sports booking controller must be present');
const customerBookingScript = customerHtml.slice(customerScriptStart + '<script id="maaref-sports-customer-booking-v1">'.length, customerScriptEnd);
new Script(customerBookingScript, { filename: 'customer-sports-booking.js' });
