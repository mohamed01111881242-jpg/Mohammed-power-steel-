import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const customer = readFileSync('customer.html', 'utf8');
const deliveryHandoffMigration = readFileSync(
  'supabase/migrations/20261201200000_secure_delivery_handoff_details.sql', 'utf8');
const foodHandoffMigration = readFileSync(
  'supabase/migrations/20261216170000_save_restaurant_food_order_handoff.sql', 'utf8');
const admin = readFileSync('admin.html', 'utf8');
const tempCourier = readFileSync('maaref-temp-courier.js', 'utf8');
const supportWidget = readFileSync('maaref-support.js', 'utf8');
const supportAssignmentAuditMigration = readFileSync(
  'supabase/migrations/20261230180000_audit_support_case_assignment_changes.sql', 'utf8');
const appendOnlyAuditMigration = readFileSync(
  'supabase/migrations/20261230170000_make_platform_admin_audit_log_append_only.sql', 'utf8');
const adminAuditMigration = readFileSync(
  'supabase/migrations/20261203010000_admin_organization_moderation_and_audit.sql', 'utf8');
const staffPermissionsMigration = readFileSync(
  'supabase/migrations/20261230140000_enable_delegated_support_staff_permissions.sql', 'utf8');
const supportMigration = readFileSync(
  'supabase/migrations/20261213170000_unified_support_ticketing_and_assignment.sql', 'utf8');
const supportPermissionRecheckMigration = readFileSync(
  'supabase/migrations/20261230153000_revalidate_support_agent_permissions.sql', 'utf8');
const supportDepartmentScopeMigration = readFileSync(
  'supabase/migrations/20261230160000_enforce_support_department_scope.sql', 'utf8');
const timelineMigration = readFileSync(
  'supabase/migrations/20261212180000_service_request_timeline_audit.sql', 'utf8');
const timelineHardeningMigration = readFileSync(
  'supabase/migrations/20261212171706_revoke_direct_execution_of_internal_timeline_triggers.sql', 'utf8');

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

 // Timeline access is intentionally read-only and limited to authenticated request parties or the platform owner.
assert.match(timelineMigration, /enable row level security/i,
  'request timeline must have RLS enabled');
assert.match(timelineMigration, /create policy service_request_timeline_select_parties[\s\S]*?to authenticated[\s\S]*?private\.is_platform_admin\(\)/i,
  'timeline select policy must be restricted to authenticated platform admins and request parties');
assert.match(timelineMigration, /join public\.memberships m on m\.organization_id = r\.organization_id[\s\S]*?m\.user_id = \(select auth\.uid\(\)\)/,
  'customer-side timeline visibility must require organization membership');
assert.match(timelineMigration, /join public\.memberships m on m\.organization_id = o\.provider_organization_id[\s\S]*?m\.user_id = \(select auth\.uid\(\)\)/,
  'provider-side timeline visibility must require provider organization membership');
assert.match(timelineMigration, /revoke all on public\.service_request_timeline from anon, public/i,
  'anonymous and public roles must not read the request timeline');
assert.match(timelineHardeningMigration, /revoke all on function public\.capture_service_request_timeline\(\) from public, anon, authenticated/i,
  'timeline trigger function must not be callable directly through the Data API');
assert.doesNotMatch(customer.match(/from\('service_request_timeline'\)[\s\S]{0,220}/)?.[0]||'', /event_details|actor_user_id|dropoff|gps|latitude|longitude/i,
  'customer timeline query must not request private event details or location fields');
assert.doesNotMatch(admin.match(/from\('service_request_timeline'\)[\s\S]{0,220}/)?.[0]||'', /event_details|actor_user_id|dropoff|gps|latitude|longitude/i,
  'admin timeline query must not request raw event details or customer location fields');

// Both customer and provider decisions must use the same server-side decision RPC.
assert.match(customer, /rpc\('respond_to_offer',\s*\{p_offer_id:offerId,p_decision:decision\}\)/,
  'customer offer decisions must use respond_to_offer RPC');
assert.match(customer, /button\.disabled=true;button\.textContent='جارٍ التنفيذ\.\.\.'/,
  'customer offer decisions must lock the action while the RPC is pending');
assert.match(customer, /try\{const result=await db\.rpc\('respond_to_offer'[\s\S]*?catch\(error\)\{rpcError=error;\}/,
  'customer offer decisions must recover from rejected network promises');
assert.match(customer, /try\{const result=await db\.rpc\('customer_cancel_service_request'[\s\S]*?catch\(error\)\{rpcError=error;\}/,
  'customer cancellation must recover from rejected network promises');
assert.match(customer, /try\{const result=await db\.rpc\('customer_update_service_request'[\s\S]*?catch\(error\)\{rpcError=error;\}/,
  'customer request edits must recover from rejected network promises');
assert.match(customer, /Promise\.allSettled\(\[loadCustomerRequests\(\),loadCustomerReport\(\),loadCustomerOffers\(\)\]\)/,
  'customer action refresh failures must not be reported as failed server mutations');
assert.match(admin, /rpc\('respond_to_offer',\s*\{p_offer_id:offerId,p_decision:decision\}\)/,
  'provider offer decisions must use the same respond_to_offer RPC');
assert.match(admin, /const pendingProviderOfferDecisions=new Set\(\)/,
  'provider offer decisions must block duplicate submissions per offer');
assert.match(admin, /try\{const result=await cloud\.rpc\('respond_to_offer'[\s\S]*?catch\(error\)\{rpcError=error;\}/,
  'provider offer decisions must recover from rejected network promises');
assert.match(customer, /try\{result=await db\.rpc\('approve_negotiated_agreement'[\s\S]*?catch\(error\)\{rpcError=error;\}/,
  'customer agreement approval must recover from rejected network promises');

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
assert.match(staffPermissionsMigration,
  /v_allowed constant text\[\] := array\[\s*'support\.read','support\.manage'\s*\]::text\[\]/,
  'the staff assignment RPC must reject every permission not enforced by support endpoints');
assert.match(staffPermissionsMigration, /private\.is_platform_admin\(\)/,
  'only the immutable platform owner may grant staff permissions');
assert.match(supportMigration, /admin_check_platform_permission\('support\.read'\)/,
  'support queue must enforce support.read on the server');
assert.match(supportMigration, /admin_check_platform_permission\('support\.manage'\)/,
  'support management actions must enforce support.manage on the server');

// Department changes must immediately remove an agent's access to previously assigned cases.
assert.match(supportDepartmentScopeMigration,
  /create or replace function private\.is_support_agent_for_department[\s\S]*?s\.is_active[\s\S]*?'support\.read'\s*=\s*any\(s\.permissions\)[\s\S]*?s\.support_departments\s*@>\s*array\[p_department\]/i,
  'department access helper must require an active support.read agent in the current department');
assert.match(supportDepartmentScopeMigration,
  /revoke all on function private\.is_support_agent_for_department\(uuid,text\)\s+from public, anon, authenticated/i,
  'internal department helper must not be callable directly by API roles');
assert.match(supportDepartmentScopeMigration,
  /support_list_queue[\s\S]*?c\.assigned_to=auth\.uid\(\)[\s\S]*?is_support_agent_for_department\(auth\.uid\(\),c\.department\)/i,
  'support queue must hide assigned cases after the agent loses department scope');
assert.match(supportDepartmentScopeMigration,
  /support_get_case_messages[\s\S]*?is_support_agent_for_department\(auth\.uid\(\),v_case\.department\)/i,
  'case messages must revalidate current department scope');
assert.match(supportDepartmentScopeMigration,
  /support_get_assignment_history[\s\S]*?is_support_agent_for_department\(auth\.uid\(\),v_department\)/i,
  'assignment history must revalidate current department scope');
assert.match(supportDepartmentScopeMigration,
  /support_transfer_case[\s\S]*?is_support_agent_for_department\(auth\.uid\(\),v_department\)/i,
  'case transfer must reject agents removed from the case department');
assert.match(supportDepartmentScopeMigration,
  /support_reply_case[\s\S]*?is_support_agent_for_department\(auth\.uid\(\),v_case\.department\)/i,
  'case replies must reject agents removed from the case department');
assert.match(supportDepartmentScopeMigration,
  /support_get_queue_sla_status[\s\S]*?is_support_agent_for_department\(auth\.uid\(\),c\.department\)/i,
  'SLA queue must hide cases outside the agent current department scope');
assert.match(supportDepartmentScopeMigration,
  /grant execute on function public\.support_list_queue\(text,text\) to authenticated/i,
  'scoped support queue must remain available only through authenticated RPC access');

// Staff permission UI stays fail-closed until the matching DB migration is applied.
assert.match(admin, /value="support\.read" disabled/,
  'support.read must remain disabled until its database migration is applied');
assert.match(admin, /value="support\.manage" disabled/,
  'support.manage must remain disabled until its database migration is applied');
assert.match(admin, /يتطلب تطبيق ترحيل صلاحيات الدعم/,
  'staff editor must explain why support permissions are disabled');
assert.match(admin, /const platformStaffPresets=\{\};/,
  'no staff preset should be actionable before the database migration');

assert.match(admin, /id="savePlatformStaff" disabled/,
  'staff permission saving must remain disabled until server enforcement is ready');
assert.match(admin, /if\(!enabledInputs\.length\)/,
  'staff permission saving must reject an empty or fully disabled permission set');

// Customer and admin must request the same notification bundle revision.
const notificationVersion = 'maaref-notifications.js?v=20261230-sla-audio-unlock-1';
assert.ok(customer.includes(notificationVersion), 'customer page must use the current notification script revision');
assert.ok(admin.includes(notificationVersion), 'admin page must use the current notification script revision');

// Never silently enable the separately gated restaurant checkout in this paired-flow batch.
const restaurantCheckout = readFileSync('restaurant-checkout.html', 'utf8');
assert.match(restaurantCheckout, /const ATOMIC_FOOD_ORDER_RELEASE_ENABLED=false/,
  'atomic restaurant checkout must remain fail-closed pending release approval');

// Marketplace promotions expose a real countdown and expire from the customer view.
assert.match(customer, /data-promo-ends-at=/,
  'each valid marketplace promotion must expose its end timestamp to the countdown'); 
assert.match(customer, /function updateMarketplacePromotionCountdowns\(\)/,
  'customer promotions must have a live countdown updater');
assert.match(customer, /window\.setInterval\(updateMarketplacePromotionCountdowns,1000\)/,
  'promotion countdowns must refresh every second');
assert.match(customer, /marketplacePromotionsCache=marketplacePromotionsCache\.filter\(p=>\{const end=Date\.parse\(p\.ends_at\);return Number\.isFinite\(end\)&&end>now;\}\)/,
  'expired promotions must be removed from the in-memory customer results');
assert.match(customer, /node\.closest\('\.market-promo-card'\)\?\.remove\(\)/,
  'expired promotion cards must be removed immediately from the visible list');

// Customer sidebar quick actions must reach their separately mounted feature modules.
assert.match(customer, /href="#temp-bookings"/,
  'customer sidebar must retain the temporary courier booking shortcut');
assert.match(tempCourier, /window\.addEventListener\('hashchange'[\s\S]*?location\.hash==='#temp-bookings'[\s\S]*?overlay\.classList\.add\('open'\)/,
  'temporary courier shortcut must open the booking overlay through its hash route');
assert.match(customer, /data-support-action="new"[\s\S]*?data-support-action="mine"/,
  'customer sidebar must expose new and existing support ticket actions');
assert.match(customer, /window\.openMaarefSupport==='function'[\s\S]*?window\.openMaarefSupport\(link\.dataset\.supportAction\)/,
  'customer sidebar support actions must call the support widget API');
assert.match(supportWidget, /window\.openMaarefSupport/,
  'support widget must publish the public open action consumed by customer navigation');

// Customer request submission: authenticate, guard duplicate clicks, and always release UI state.
assert.match(customer, /if\(customerRequestSubmitting\)return;/,
  'customer request submission must reject duplicate in-flight submits');
assert.match(customer, /const \{data:sessionState,error:sessionError\}=await db\.auth\.getSession\(\)/,
  'customer request submission must verify the active authenticated session');
assert.match(customer, /const orgId=await ensureCustomerOrg\(activeUser\)/,
  'customer request submission must resolve the authenticated customer organization');
assert.match(customer, /from\('service_requests'\)\.insert\(\{organization_id:orgId,created_by:activeUser\.id/,
  'customer request must be persisted under the authenticated user and organization');
assert.match(customer, /finally\{customerRequestSubmitting=false;if\(submitButton\)\{submitButton\.disabled=false;submitButton\.textContent='انشر طلبي';\}\}/,
  'customer submit lock and button must be released on every return or exception');

// Delivery contact/address and coordinates must be saved through scoped handoff RPCs, not request metadata.
const requestInsert = customer.match(/from\('service_requests'\)\.insert\(\{[\s\S]*?\}\)\.select\('id'\)\.single\(\)/)?.[0] || '';
assert.doesNotMatch(requestInsert, /deliveryDropoffAddress|deliveryPickupAddress|deliveryLatitude|deliveryLongitude|contact_phone|dropoff_address|latitude|longitude/i,
  'private delivery handoff details must not be embedded in the general service request row');
assert.match(customer, /rpc\('save_food_order_handoff',\{p_request_id:created\.id[\s\S]*?p_dropoff_address:/,
  'food order delivery details must be saved through the dedicated handoff RPC');
assert.match(customer, /rpc\('save_delivery_handoff',\{p_request_id:created\.id[\s\S]*?p_dropoff_address:/,
  'parcel delivery details must be saved through the dedicated handoff RPC');
assert.match(customer, /rpc\('save_customer_parcel_route',\{[\s\S]*?p_pickup_latitude:[\s\S]*?p_dropoff_latitude:/,
  'parcel route coordinates must be stored through the dedicated route RPC');

// Partial post-create failures must tell the customer to keep the request ID and never resubmit blindly.
assert.match(customer, /لا تعِد نشر الطلب[\s\S]{0,100}created\.id/,
  'post-create food order failures must warn against duplicate request creation');
assert.match(customer, /لا تنشره مرة أخرى[\s\S]{0,100}created\.id/,
  'post-create delivery failures must preserve the original request ID and prevent blind resubmission');

// Private handoff storage is inaccessible through direct table grants and anonymous RPC calls.
assert.match(deliveryHandoffMigration, /alter table public\.delivery_handoff_details enable row level security/i,
  'private delivery handoff storage must enforce RLS');
assert.match(deliveryHandoffMigration, /revoke all on public\.delivery_handoff_details from public, anon, authenticated/i,
  'private delivery handoff rows must not be directly readable or writable');
assert.match(deliveryHandoffMigration, /private\.is_org_member\(v_org_id\)/,
  'saving delivery handoff data must require customer organization membership');
assert.match(deliveryHandoffMigration, /p_dropoff_latitude not between -90 and 90[\s\S]*?p_dropoff_longitude not between -180 and 180/,
  'delivery handoff coordinates must be range-validated on the server');
assert.match(deliveryHandoffMigration, /o\.status = 'accepted'[\s\S]*?private\.is_org_member\(o\.provider_organization_id\)/,
  'only a delivery provider with an accepted offer may read private handoff details');
assert.match(deliveryHandoffMigration, /revoke all on function public\.save_delivery_handoff\([\s\S]*?\) from public, anon/i,
  'anonymous callers must not invoke the delivery handoff write RPC');
assert.match(deliveryHandoffMigration, /grant execute on function public\.get_delivery_handoff\(uuid\) to authenticated/i,
  'private handoff read RPC must be limited to authenticated callers');

// Restaurant handoff writes are tied to the exact selected restaurant and authenticated customer.
assert.match(foodHandoffMigration, /r\.targeted_provider_organization_id = p_restaurant_organization_id/,
  'food handoff writes must target the restaurant selected for the request');
assert.match(foodHandoffMigration, /v_request\.created_by is distinct from \(select auth\.uid\(\)\)[\s\S]*?private\.is_org_member\(v_request\.organization_id\)/,
  'food handoff writes must verify the authenticated customer or their organization membership');
assert.match(foodHandoffMigration, /o\.account_type = 'restaurant'/,
  'food handoff writes must reject non-restaurant organizations');
assert.match(foodHandoffMigration, /p_dropoff_latitude not between -90 and 90[\s\S]*?p_dropoff_longitude not between -180 and 180/,
  'food handoff coordinates must be range-validated on the server');
assert.match(foodHandoffMigration, /revoke all on function public\.save_food_order_handoff\([\s\S]*?\) from public, anon/i,
  'anonymous callers must not invoke the food handoff write RPC');

// Revoked/deactivated support agents must not retain access through an old assignment.
assert.match(supportPermissionRecheckMigration, /auth\.uid\(\) = v_case\.assigned_to[\s\S]*?admin_check_platform_permission\('support\.read'\)/,
  'assigned agents must still hold support.read before reading case messages');
assert.match(supportPermissionRecheckMigration, /not v_is_assigned_agent[\s\S]*?not v_manager/,
  'case message reads must reject unprivileged former assignees');
assert.match(supportPermissionRecheckMigration, /not m\.is_internal or v_manager or v_is_assigned_agent/,
  'internal notes must remain hidden from requesters and unauthorized users');
assert.match(supportPermissionRecheckMigration, /if not v_is_assigned_agent and not v_manager then/,
  'assignment history must require current agent permission or supervisor permission');
assert.match(supportPermissionRecheckMigration, /v_current is distinct from auth\.uid\(\)[\s\S]*?admin_check_platform_permission\('support\.read'\)/,
  'case transfer must reject former assignees whose support.read permission was revoked');
assert.match(supportPermissionRecheckMigration, /s\.is_active[\s\S]*?'support\.read'=any\(s\.permissions\)/,
  'transfer targets must be active agents with current support.read permission');
assert.match(supportPermissionRecheckMigration, /revoke all on function public\.support_get_case_messages\(uuid\) from public,anon/i,
  'case message RPC must not be executable by anonymous users');


assert.match(appendOnlyAuditMigration,
  /revoke all on table public\.platform_admin_audit_log from public, anon, authenticated/i,
  'public, anonymous, and authenticated roles must not receive direct audit mutation privileges');
assert.match(appendOnlyAuditMigration,
  /grant select on table public\.platform_admin_audit_log to authenticated/i,
  'authenticated reads remain gated by the owner-only RLS policy');

assert.match(supportAssignmentAuditMigration,
  /after insert on public\.support_case_assignment_history[\s\S]*?execute function private\.capture_support_assignment_audit\(\)/i,
  'support assignment claims, transfers, and releases must enter the central audit trail');
assert.match(supportAssignmentAuditMigration,
  /new\.actor_user_id[\s\S]*?new\.from_user_id[\s\S]*?new\.to_user_id[\s\S]*?new\.action[\s\S]*?new\.reason/i,
  'central support assignment audit must retain actor, old/new assignees, action, and reason');

// Audit rows cannot be changed or removed, even through privileged API roles.
assert.match(appendOnlyAuditMigration,
  /create or replace function private\.reject_platform_admin_audit_mutation\(\)[\s\S]*?raise exception 'platform_admin_audit_log is append-only'/i,
  'audit mutation guard must reject attempts to alter the audit history');
assert.match(appendOnlyAuditMigration,
  /before update or delete on public\.platform_admin_audit_log[\s\S]*?execute function private\.reject_platform_admin_audit_mutation\(\)/i,
  'audit updates and deletes must be blocked by a database trigger');
assert.match(appendOnlyAuditMigration,
  /before truncate on public\.platform_admin_audit_log[\s\S]*?execute function private\.reject_platform_admin_audit_mutation\(\)/i,
  'audit truncation must be blocked by a database trigger');

// Platform audit records are owner-readable and have no client-side mutation path.
assert.match(adminAuditMigration,
  /create table if not exists public\.platform_admin_audit_log[\s\S]*?alter table public\.platform_admin_audit_log enable row level security/i,
  'platform audit log must exist with row-level security enabled');
assert.match(adminAuditMigration,
  /revoke all on public\.platform_admin_audit_log from anon, authenticated/i,
  'anonymous and authenticated roles must start with no direct audit-log privileges');
assert.match(adminAuditMigration,
  /grant select on public\.platform_admin_audit_log to authenticated/i,
  'authenticated role receives only the explicitly granted read privilege, subject to RLS');
assert.match(adminAuditMigration,
  /create policy platform_admin_audit_read on public\.platform_admin_audit_log[\s\S]*?for select to authenticated using \(private\.is_platform_admin\(\)\)/i,
  'only the platform owner may read platform audit records');
assert.doesNotMatch(adminAuditMigration,
  /grant\s+(?:insert|update|delete|all)[\s\S]{0,120}platform_admin_audit_log/i,
  'platform audit migration must not grant client-side mutation privileges');
assert.match(adminAuditMigration,
  /insert into public\.platform_admin_audit_log[\s\S]*?auth\.uid\(\)/i,
  'owner moderation changes must record the authenticated actor');
assert.match(staffPermissionsMigration,
  /insert into public\.platform_admin_audit_log[\s\S]*?auth\.uid\(\)[\s\S]*?before[\s\S]*?permissions[\s\S]*?is_active/i,
  'staff grants and deactivations must be auditable with before and after state');
assert.match(supportMigration,
  /insert into public\.platform_admin_audit_log[\s\S]*?support\.departments\.update/i,
  'support department changes must be written to the platform audit log');

// Delegated staff grants and deactivation must remain owner-controlled and auditable.
const staffGrantFunction = staffPermissionsMigration.match(
  /create or replace function public\.admin_set_platform_staff[\s\S]*?\$function\$;/)?.[0] || '';
assert.ok(staffGrantFunction, 'platform staff permission RPC definition must exist');
assert.match(staffGrantFunction,
  /private\.is_platform_admin\(\)/,
  'only the platform owner may grant, revoke, or deactivate delegated staff permissions');
assert.doesNotMatch(staffGrantFunction,
  /admin_check_platform_permission\(/,
  'delegated staff must not grant or change platform staff permissions');
assert.match(staffGrantFunction,
  /select to_jsonb\(s\) into v_old[\s\S]*?jsonb_build_object\('email',v_email,'before',v_old,[\s\S]*?'permissions',v_permissions,'is_active',p_is_active\)/,
  'staff permission changes must audit the previous and resulting state');
assert.match(staffPermissionsMigration,
  /revoke all on function public\.admin_set_platform_staff\(uuid,text\[\],boolean\) from public, anon/i,
  'anonymous and public callers must not execute staff permission administration');

// Department changes require support management and produce an actor/target audit entry.
const setSupportDepartments = supportMigration.match(
  /create or replace function public\.support_set_agent_departments[\s\S]*?end \$\$/)?.[0] || '';
assert.ok(setSupportDepartments, 'support department administration RPC must exist');
assert.match(setSupportDepartments,
  /admin_check_platform_permission\('support\.manage'\)/,
  'only an authorized support manager may change support departments');
assert.match(setSupportDepartments,
  /insert into public\.platform_admin_audit_log\(actor_user_id,action,entity_type,entity_id,details\)[\s\S]*?auth\.uid\(\)[\s\S]*?p_user_id[\s\S]*?p_departments/,
  'support department changes must record actor, target employee, and selected departments');
assert.match(supportMigration,
  /revoke all on function public\.support_set_agent_departments\(uuid,text\[\]\) from public,anon/i,
  'anonymous and public callers must not change support department assignments');

// Ticket assignment and transfer history must retain the actor, source, target, reason, and timestamp.
assert.match(supportMigration,
  /insert into public\.support_case_assignment_history\(case_id,from_user_id,to_user_id,actor_user_id,action,reason\)[\s\S]*?values\(p_case_id,v_current,p_new_assignee,auth\.uid\(\)[\s\S]*?trim\(p_reason\)/,
  'support transfers must persist the old assignee, new assignee, actor, and reason');
assert.match(supportMigration,
  /insert into public\.support_case_assignment_history\(case_id,from_user_id,to_user_id,actor_user_id,action\) values\(p_case_id,null,auth\.uid\(\),auth\.uid\(\),'claimed'\)/,
  'support claims must persist the claiming actor and new assignee');


const supportPauseResumeSlaMigration = readFileSync(
  'supabase/migrations/20261230230000_pause_resume_support_case_sla.sql', 'utf8');
const supportPausedQueueMigration = readFileSync(
  'supabase/migrations/20261230231000_include_paused_sla_in_queue_status.sql', 'utf8');
const supportWaitAnalyticsMigration = readFileSync(
  'supabase/migrations/20261230232000_support_wait_time_analytics.sql', 'utf8');
const supportQueueSlaMigration = readFileSync(
  'supabase/migrations/20261230220000_support_queue_sla_status_rpc.sql', 'utf8');
const supportSlaPolicyMigration = readFileSync(
  'supabase/migrations/20261230210000_admin_managed_support_sla_policies.sql', 'utf8');
const supportUi = readFileSync('support.html', 'utf8');
const supportSlaConsistencyMigration = readFileSync(
  'supabase/migrations/20261230200000_normalize_support_case_sla_deadlines.sql', 'utf8');

// Ticket creation, transfer, and reply paths must not silently diverge on SLA duration.
assert.match(supportSlaConsistencyMigration,
  /create or replace function private\.normalize_support_case_sla_deadline\(\)/i,
  'support SLA deadline normalization must be enforced in the database');
assert.match(supportSlaConsistencyMigration,
  /when 'urgent' then 5[\s\S]*?when 'high' then 15[\s\S]*?when 'low' then 60[\s\S]*?else 30/i,
  'support SLA durations must consistently follow urgent/high/normal/low priority');
assert.match(supportSlaConsistencyMigration,
  /new\.sla_due_at := now\(\) \+ make_interval\(mins => v_minutes\)/i,
  'newly assigned SLA deadlines must be recalculated from the ticket priority');
assert.match(supportSlaConsistencyMigration,
  /if new\.sla_due_at is null then[\s\S]*?return new/i,
  'closed or unassigned tickets must be able to clear their SLA deadline');
assert.match(supportSlaConsistencyMigration,
  /new\.sla_due_at is not distinct from old\.sla_due_at/i,
  'an escalation-only update must not restart the SLA clock');
assert.match(supportSlaConsistencyMigration,
  /before insert or update of sla_due_at on public\.support_cases[\s\S]*?execute function private\.normalize_support_case_sla_deadline\(\)/i,
  'SLA normalization must cover ticket creation and every RPC deadline update');
assert.match(supportSlaConsistencyMigration,
  /revoke all on function private\.normalize_support_case_sla_deadline\(\)\s*from public, anon, authenticated/i,
  'the internal SLA trigger function must not be directly callable through the Data API');

// Admin-managed SLA policies must be protected, validated, and auditable.
assert.match(supportSlaPolicyMigration,
  /create table if not exists public\.support_sla_policies[\s\S]*?enable row level security/i,
  'SLA policies must be stored in an RLS-protected table');
assert.match(supportSlaPolicyMigration,
  /revoke all on table public\.support_sla_policies from public, anon, authenticated/i,
  'SLA policy rows must not be directly readable or writable through the Data API');
assert.match(supportSlaPolicyMigration,
  /response_minutes integer not null check \(response_minutes between 1 and 10080\)/i,
  'SLA durations must be constrained to one minute through seven days');
assert.match(supportSlaPolicyMigration,
  /support_get_sla_policies\(\)[\s\S]*?admin_check_platform_permission\('support\.manage'\)/i,
  'only support managers may read SLA policies');
assert.match(supportSlaPolicyMigration,
  /support_update_sla_policy\([\s\S]*?admin_check_platform_permission\('support\.manage'\)/i,
  'only support managers may change SLA policies');
assert.match(supportSlaPolicyMigration,
  /p_response_minutes not between 1 and 10080/i,
  'SLA update RPC must validate duration bounds');
assert.match(supportSlaPolicyMigration,
  /previous_response_minutes[\s\S]*?p_response_minutes/i,
  'SLA policy changes must audit old and new response durations');
assert.match(supportSlaPolicyMigration,
  /insert into public\.platform_admin_audit_log[\s\S]*?'support\.sla_policy\.update'/i,
  'SLA policy changes must be written to the central platform audit log');
assert.match(supportSlaPolicyMigration,
  /select p\.response_minutes into v_minutes[\s\S]*?support_sla_policies/i,
  'ticket deadline calculation must use the current configured priority policy');
assert.match(supportSlaPolicyMigration,
  /grant execute on function public\.support_update_sla_policy\(text,integer\) to authenticated/i,
  'authenticated users may invoke the guarded policy RPC, not bypass its authorization');
assert.match(supportUi,
  /id="slaPanel"[\s\S]*?id="slaPolicies"/i,
  'support managers must have a dedicated SLA policy panel');
assert.match(supportUi,
  /support_get_sla_policies[\s\S]*?support_update_sla_policy/i,
  'support SLA controls must load and save policies through guarded RPCs');
assert.match(supportUi,
  /data-save-sla[\s\S]*?10080/i,
  'support SLA controls must validate the supported duration range');

// Queue SLA deadlines must remain scoped to the authenticated support agent.
assert.match(supportQueueSlaMigration,
  /support_get_queue_sla_status\(\)[\s\S]*?auth\.uid\(\) is null/i,
  'queue SLA status must require an authenticated user');
assert.match(supportQueueSlaMigration,
  /admin_check_platform_permission\('support\.manage'\)[\s\S]*?admin_check_platform_permission\('support\.read'\)/i,
  'queue SLA status must require support read or manage permission');
assert.match(supportQueueSlaMigration,
  /c\.status not in \('resolved','closed'\)[\s\S]*?c\.assigned_to=auth\.uid\(\)/i,
  'agents must see only active SLA deadlines assigned to them');
assert.match(supportQueueSlaMigration,
  /revoke all on function public\.support_get_queue_sla_status\(\) from public, anon/i,
  'anonymous callers must not retrieve support queue SLA status');
assert.match(supportUi,
  /support_get_queue_sla_status[\s\S]*?متأخرة منذ[\s\S]*?متبقي/i,
  'support queue must show overdue and remaining SLA time');

// SLA clock pauses for waiting states and resumes with the exact remaining duration.
assert.match(supportPauseResumeSlaMigration,
  /add column if not exists sla_remaining_seconds integer[\s\S]*?add column if not exists sla_paused_at timestamptz/i,
  'support cases must persist remaining SLA time and pause timestamp');
assert.match(supportPauseResumeSlaMigration,
  /new\.status in \('waiting_requester','waiting_internal'\)/i,
  'requester and internal waiting states must pause the SLA clock');
assert.match(supportPauseResumeSlaMigration,
  /old\.sla_due_at-now\(\)/i,
  'pausing must preserve only the remaining time, not the full elapsed wait');
assert.match(supportPauseResumeSlaMigration,
  /new\.sla_due_at := null/i,
  'waiting tickets must not retain an active SLA deadline');
assert.match(supportPauseResumeSlaMigration,
  /now\(\)\+make_interval\(secs=>old\.sla_remaining_seconds\)/i,
  'resuming must restore the exact remaining SLA duration');
assert.match(supportPauseResumeSlaMigration,
  /new\.sla_remaining_seconds := null[\s\S]*?new\.sla_paused_at := null/i,
  'resuming must clear paused SLA metadata');
assert.match(supportPauseResumeSlaMigration,
  /support\.case\.sla_state\.update[\s\S]*?previous_remaining_seconds[\s\S]*?remaining_seconds/i,
  'SLA pause and resume changes must be recorded in the central audit log');
assert.match(supportPausedQueueMigration,
  /sla_remaining_seconds integer,[\s\S]*?sla_paused_at timestamptz/i,
  'the support queue SLA RPC must expose paused duration metadata');
assert.match(supportPausedQueueMigration,
  /c\.sla_remaining_seconds,c\.sla_paused_at/i,
  'the queue RPC must return each authorized ticket remaining duration and pause timestamp');
assert.match(supportUi,
  /موقوف أثناء الانتظار[\s\S]*?متبقٍ/i,
  'the support queue must distinguish paused SLA tickets from tickets without deadlines');

// Waiting-time analytics must subtract paused periods and exclude paused tickets from overdue counts.
assert.match(supportWaitAnalyticsMigration,
  /add column if not exists sla_total_paused_seconds bigint not null default 0/i,
  'support cases must accumulate total paused seconds');
assert.match(supportWaitAnalyticsMigration,
  /new\.sla_total_paused_seconds := coalesce\(old\.sla_total_paused_seconds,0\)\+v_pause_seconds/i,
  'resuming must add the completed wait interval to cumulative paused time');
assert.match(supportPauseResumeSlaMigration,
  /total_paused_seconds[\s\S]*?new\.sla_total_paused_seconds/i,
  'cumulative waiting time changes must be audited');
assert.match(supportWaitAnalyticsMigration,
  /avg_active_resolution_minutes numeric[\s\S]*?overdue_open_count bigint/i,
  'quality metrics must expose active resolution time and overdue open cases');
assert.match(supportWaitAnalyticsMigration,
  /coalesce\(c\.sla_total_paused_seconds,0\)[\s\S]*?c\.sla_paused_at/i,
  'analytics must include completed and currently active waiting periods');
assert.match(supportWaitAnalyticsMigration,
  /greatest\(0,extract\(epoch from\(coalesce\(c\.resolved_at,c\.closed_at\)-c\.created_at\)\)[\s\S]*?sla_total_paused_seconds/i,
  'active resolution duration must subtract accumulated waiting time');
assert.match(supportWaitAnalyticsMigration,
  /c\.sla_due_at<=now\(\)/i,
  'overdue open cases must be based on active deadlines, excluding paused tickets');
assert.match(supportUi,
  /متوسط وقت الانتظار[\s\S]*?متوسط وقت الحل الفعلي[\s\S]*?المتأخرة حاليًا/i,
  'support quality dashboard must show wait time, active resolution time, and overdue cases');

console.log('Customer/admin paired workflow static contract checks passed.');
