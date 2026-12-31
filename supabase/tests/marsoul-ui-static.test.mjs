import fs from 'node:fs';
import assert from 'node:assert/strict';

const courier = fs.readFileSync('marsoul.html','utf8');
const admin = fs.readFileSync('marsoul-admin.html','utf8');
const customer = fs.readFileSync('marsoul-approval.html','utf8');
const owner = fs.readFileSync('admin.html','utf8');
const restaurant = fs.readFileSync('restaurant.html','utf8');
const onboardingMigration = fs.readFileSync('supabase/migrations/20261230203000_marsoul_verified_onboarding_documents.sql','utf8');
const documentReviewMigration = fs.readFileSync('supabase/migrations/20261230204500_marsoul_admin_document_review.sql','utf8');
const partnerAssistMigration = fs.readFileSync('supabase/migrations/20261230233000_marsoul_partner_assistance_workflow.sql','utf8');
const maarefTheme = fs.readFileSync('maaref-theme.css','utf8');
const themePages = ['index.html','app.html','mobile-home.html','admin.html','customer.html','provider.html','courier.html','restaurant.html','bus.html','marsoul.html','marsoul-admin.html','support.html','workspaces.html'];


for (const rpc of [
  'marsoul_get_my_profile','marsoul_submit_courier_application','marsoul_set_presence',
  'marsoul_list_my_offers','marsoul_respond_to_offer','marsoul_get_my_job_route',
  'marsoul_update_job_status','marsoul_courier_pay_restaurant','marsoul_courier_submit_delivery_proof','marsoul_get_my_wallet_summary','marsoul_request_payout'
]) assert.ok(courier.includes(rpc), 'Courier portal missing RPC: '+rpc);

for (const rpc of [
  'marsoul_admin_list_couriers','marsoul_admin_list_unassigned_requests',
  'marsoul_admin_create_job','marsoul_admin_offer_job','marsoul_admin_list_jobs',
  'marsoul_admin_list_payouts','marsoul_admin_review_payout',
  'marsoul_admin_save_pricing_rule','marsoul_admin_set_incentive'
]) assert.ok(admin.includes(rpc), 'Admin portal missing RPC: '+rpc);

assert.ok(courier.includes("expires_at"), 'Courier offer expiry must be displayed');
assert.ok(courier.includes("marsoul_get_my_job_route"), 'Route must be fetched through the post-accept RPC');
assert.ok(!courier.includes("list_my_platform_delivery_tasks"), 'Marsoul portal must not use direct Maaref courier RPCs');
assert.ok(!admin.includes("platform_courier_"), 'Marsoul admin must not use direct Maaref courier tables/RPCs');
assert.ok(courier.includes("signInWithPassword"), 'Courier login must use email/password');
assert.ok(courier.includes("db.auth.signUp") && courier.includes('إنشاء حساب مندوب جديد'), 'Courier portal must expose a working new-account signup path');
assert.ok(courier.includes('registerEmail') && courier.includes('registerPassword'), 'Courier signup must collect email and password before profile registration');
assert.ok(!courier.includes('sendPhoneOtp') && !courier.includes('verifyPhoneOtp') && !courier.includes("type:'phone_change'"), 'Courier signup must not depend on paid phone SMS OTP');
assert.ok(courier.includes('email_confirmed_at') && courier.includes('البريد الإلكتروني'), 'Courier signup must require confirmed email ownership');
assert.ok(courier.includes('marsoul-courier-documents') && courier.includes('marsoul_submit_courier_application') && courier.includes('registrationConsent'), 'Courier signup must upload private documents and submit an explicit consent-backed application');
assert.ok(onboardingMigration.includes('email_confirmed_at') && onboardingMigration.includes('email_verified_at') && onboardingMigration.includes('marsoul_courier_documents') && onboardingMigration.includes('public=false'), 'Server must require a confirmed email and private document objects');
assert.ok(onboardingMigration.includes('revoke all on function public.marsoul_register_courier'), 'Legacy profile-only registration RPC must be revoked to prevent bypassing the new onboarding checks');
assert.ok(documentReviewMigration.includes('marsoul_admin_list_courier_documents') && documentReviewMigration.includes('private.is_platform_admin'), 'Only platform administrators may list courier document paths for review');
assert.ok(documentReviewMigration.includes('private.marsoul_can_delete_courier_document') && documentReviewMigration.includes("review_status<>'pending'"), 'A courier cannot delete a document after it has been reviewed or approved');
assert.ok(courier.includes('normalizeAuthEmail') && courier.includes('NFKC') && courier.includes('\\p{Cf}'), 'Courier auth must normalize hidden Unicode direction/zero-width characters in email input');
assert.ok(courier.includes("isValidAuthEmail(email)") && courier.includes("test(email)"), 'Courier signup must normalize and validate email independently of browser RTL email validity quirks');
assert.ok(courier.includes('صيغة البريد الإلكتروني غير صحيحة') && courier.includes('كلمة المرور يجب ألا تقل عن 8 أحرف'), 'Courier signup must show distinct email and password validation errors');
assert.ok(courier.includes("button.disabled=true") && courier.includes("finally{"), 'Courier signup must prevent duplicate clicks and always restore the submit button');
assert.ok(courier.includes('أُرسل طلب إنشاء الحساب') && courier.includes('لم نتمكن من إكمال التسجيل'), 'Courier signup must distinguish email-confirmation flow from network/service failures');
assert.ok(courier.includes('user_already_exists') && courier.includes('signInWithPassword({email,password})'), 'Existing Maaref Auth accounts must be reused for Marsoul courier profile registration instead of creating duplicate Auth users');

assert.ok(admin.includes('<section id="operations" class="card">') && admin.includes('<section id="couriers" class="card hidden">'), 'Operations cockpit must be the initial visible tab while other work queues stay hidden');
assert.ok(admin.includes('id="operations"') && admin.includes('مركز تشغيل مرسول'), 'Marsoul admin must open with a dedicated operations cockpit');
assert.ok(admin.includes('opsKpis') && admin.includes('opsQueues') && admin.includes('renderOpsBoard'), 'Operations cockpit must summarize live work queues from server-backed records');
assert.ok(admin.includes("awaiting_customer_approval") && admin.includes("status==='ready'||j.status==='dispatching'"), 'Operations cockpit must expose customer approvals and unassigned dispatch work');
assert.ok(admin.includes('pendingPayouts') && admin.includes('pendingCouriers'), 'Operations cockpit must track courier onboarding and payout backlogs');
assert.ok(admin.includes('function formatJobAge') && admin.includes('أقدم مهمة مفتوحة') && admin.includes('عمر المهمة:'), 'Operations cockpit and job queue must expose elapsed age from server created_at timestamps');
assert.ok(admin.includes('وليس موعد SLA تعاقديًا'), 'Elapsed-age indicators must not be misrepresented as contractual SLA deadlines');
assert.ok(admin.includes('const JOB_STATUS_AR=') && admin.includes('function jobStatusLabel') && admin.includes('بانتظار موافقة العميل'), 'Operational job statuses must be translated to clear Arabic labels while unknown statuses remain visible');
assert.ok(admin.includes('const pendingAdminActions=new Set()') && admin.includes('pendingAdminActions.has(action)') && admin.includes("b.setAttribute('aria-busy','true')"), 'Admin mutations must prevent duplicate in-flight actions per record and disable the initiating control');
assert.ok(admin.includes('id="adminActionStatus"') && admin.includes('لم يتم تأكيد نجاح العملية'), 'Admin actions must show accessible success and failure feedback without false success claims');
assert.ok(admin.includes('if(!reference.trim())throw new Error'), 'Partner payment confirmation must reject blank external references');
assert.ok(admin.includes('setInterval(()=>{if(document.visibilityState===\'visible\')refreshOpsBoard();},30000)'), 'Operations cockpit must refresh periodically only while the admin tab is visible');
assert.ok(admin.includes('الأرقام المعروضة قديمة؛ لا تعتمد عليها حتى ينجح التحديث'), 'Operations cockpit must warn when a refresh fails instead of presenting stale data as current');


assert.ok(maarefTheme.includes('--maaref-orange:#FF5A00') && maarefTheme.includes('--maaref-charcoal:#313131'), 'Maaref theme must use the approved orange and charcoal brand palette');
assert.ok(maarefTheme.includes('button.success') && maarefTheme.includes('button.danger'), 'Brand color overrides must preserve semantic success and danger states');
assert.ok(maarefTheme.includes('.hero{background:linear-gradient') && maarefTheme.includes('.nav button.active'), 'Legacy hero and navigation surfaces must use the new orange/charcoal palette');
for (const page of themePages) assert.ok(fs.readFileSync(page,'utf8').includes('href="./maaref-theme.css"'), 'Maaref theme stylesheet missing from '+page);

assert.ok(admin.includes("signInWithPassword"), 'Admin login must use email/password');
assert.ok(customer.includes('marsoul_customer_list_pending_fees') && customer.includes('marsoul_customer_approve_fee'), 'Customer approval page must use the protected fee approval RPCs');
assert.ok(customer.includes("data?.status==='dispatching'") && customer.includes('أقرب المندوبين المتاحين'), 'Customer approval page must explain automatic geo dispatch results');
assert.ok(customer.includes('route_change_delta_fee_egp') && customer.includes('pickup_address') && customer.includes('dropoff_address'), 'Customer must see route addresses and incremental price changes before approval');
assert.ok(customer.includes('marsoul_customer_list_active_deliveries') && customer.includes('marsoul_customer_issue_delivery_code'), 'Customer must issue one-time delivery proof codes');
assert.ok(courier.includes('إثبات التسليم برمز العميل') && courier.includes('p_collected_delivery_fee_egp'), 'Courier must complete delivery using customer proof and record cash collection');
assert.ok(courier.includes('data-pay-restaurant') && courier.includes('marsoul_courier_pay_restaurant'), 'Courier must explicitly pay restaurant before pickup details are revealed');
assert.ok(courier.includes('p_collected_cod_egp'), 'Courier delivery proof must record the approved food-order COD amount');
assert.ok(owner.includes('./marsoul-admin.html'), 'Owner dashboard must link to the separate Marsoul admin console');
assert.ok(restaurant.includes('marsoul_restaurant_list_pending_cod_remittances') && restaurant.includes('marsoul_restaurant_confirm_cod_remittance'), 'Restaurant workspace must list and confirm Marsoul COD remittances');
assert.ok(restaurant.includes('marsoul_restaurant_nearby_couriers') && restaurant.includes('أقرب مندوب متاح'), 'Restaurant must preview the nearest available courier and GPS ETA after creating a dispatch');
assert.ok(restaurant.includes('marsoul_restaurant_create_job') && restaurant.includes('marsoul_restaurant_dispatch_job'), 'Restaurant workspace must create and dispatch Marsoul jobs itself');
assert.ok(restaurant.includes('marsoul_restaurant_list_zone_tariffs'), 'Restaurant must choose an admin-defined zone tariff');
assert.ok(restaurant.includes('marsoul_restaurant_review_price'), 'Restaurant must approve or reject courier price increases');
assert.ok(restaurant.includes('restaurant_standalone'), 'Restaurant workspace must support standalone courier requests');
assert.ok(restaurant.includes('اطلب مندوب دلوقتي'), 'Accepted restaurant orders must expose the request-courier action');
assert.ok(!restaurant.includes('createRestaurantCourierTask(id,null)'), 'Restaurant must not silently dispatch to the legacy direct-courier lane when marking food ready');
assert.ok(courier.includes('marsoul_courier_propose_price') && courier.includes('طلب سعر أعلى'), 'Courier must be able to request a higher price before heading to pickup');
assert.ok(admin.includes('marsoul_admin_save_zone_tariff') && admin.includes('saveZoneTariff'), 'Platform admin must configure area-based tariffs');
assert.ok(admin.includes('marsoul_admin_list_courier_documents') && admin.includes('createSignedUrl') && admin.includes('data-doc-review'), 'Marsoul admin must securely inspect time-limited private courier document links and review them');
assert.ok(restaurant.includes('awaiting_customer_approval') && restaurant.includes('موافقة العميل النهائية'), 'Food-order courier must wait for customer approval of a price increase');
assert.ok(restaurant.includes("data.status==='awaiting_customer_approval'"), "Food-order dispatch must wait for the customer's initial delivery-fee approval");
assert.ok(customer.includes('courier_price_reason') && customer.includes('سبب طلب زيادة الأجرة'), 'Customer must see the courier price-change reason before approving the new fee');

assert.ok(restaurant.includes('marsoul-approval.html'), 'Restaurant must direct the customer to the final fee approval screen');
assert.ok(courier.includes('pickup_eta_minutes') && courier.includes('ready_at'), 'Courier offer must include pickup GPS ETA and restaurant ready time');



assert.ok(admin.includes('marsoul_admin_create_partner_assist') && admin.includes('marsoul_admin_confirm_partner_assist_payment'), 'Admin must select partner helpers and verify external compensation payment');
assert.ok(customer.includes('marsoul_customer_list_partner_assists') && customer.includes('marsoul_customer_review_partner_assist'), 'Customer must approve or reject partner compensation before invitation');
assert.ok(courier.includes('marsoul_partner_list_assists') && courier.includes('marsoul_partner_respond_to_assist'), 'Partner courier must receive and answer assistance invitations');
assert.ok(courier.includes('marsoul_partner_get_assist_details') && courier.includes('marsoul_partner_complete_assist'), 'Partner courier must only open gated addresses and complete assistance independently');
assert.ok(partnerAssistMigration.includes("status='payment_required'") && partnerAssistMigration.includes("payment_status<>'paid'"), 'Partner addresses must remain hidden until payment is verified');
assert.ok(partnerAssistMigration.includes('primary_assignment_unchanged') && partnerAssistMigration.includes('assistant_only'), 'Partner must assist without replacing the primary courier');
assert.ok(partnerAssistMigration.includes('private.is_platform_admin') && partnerAssistMigration.includes('payment_reference'), 'Partner payment verification must be admin-gated and auditable');

const eventLogMigration = fs.readFileSync('supabase/migrations/20261231200000_marsoul_admin_event_log.sql','utf8');
assert.ok(admin.includes('marsoul_admin_list_event_log') && admin.includes('id="auditRows"') && admin.includes('x.actor_label') && admin.includes('x.created_at'), 'Marsoul admin must display actor and server timestamp from the event log RPC');
assert.ok(eventLogMigration.includes('private.is_platform_admin()') && eventLogMigration.includes('security definer') && eventLogMigration.includes('limit 250'), 'Marsoul event history must be bounded and restricted to platform administrators');
assert.ok(eventLogMigration.includes('from public.marsoul_delivery_events') && eventLogMigration.includes('revoke all on function public.marsoul_admin_list_event_log() from public, anon'), 'Event history must read the existing server event stream and deny public execution');

const adminAuditMigration = fs.readFileSync('supabase/migrations/20261231213000_marsoul_admin_mutation_audit.sql','utf8');
assert.ok(admin.includes('marsoul_admin_list_audit_log') && admin.includes('before_state') && admin.includes('after_state'), 'Marsoul timeline must merge administrative before/after audit records with delivery events');
assert.ok(adminAuditMigration.includes('create table public.marsoul_admin_audit_log') && adminAuditMigration.includes('after update of approval_status') && adminAuditMigration.includes('after update of review_status') && adminAuditMigration.includes('after update of status'), 'Courier approvals, document reviews and payout transitions must be captured by database triggers');
assert.ok(adminAuditMigration.includes('private.is_platform_admin()') && adminAuditMigration.includes('revoke all on public.marsoul_admin_audit_log from public,anon,authenticated'), 'Administrative audit records must remain inaccessible except through the admin-gated RPC');
assert.ok(!adminAuditMigration.includes('destination_reference') && !adminAuditMigration.includes('storage_path'), 'Audit metadata must not copy payout destination references or private document storage paths');


assert.ok(admin.includes('id="opsExceptions"') && admin.includes('مركز متابعة الاستثناءات'), 'Operations cockpit must expose a dedicated exception follow-up queue');
assert.ok(admin.includes("j.status==='awaiting_customer_approval'") && admin.includes("!j.courier_name") && admin.includes("j.status==='failed'"), 'Exception queue must identify customer approval, unassigned dispatch, and failed jobs from existing admin job data');
assert.ok(admin.includes("p.status==='pending'||p.status==='approved'") && admin.includes('تحقق من تنفيذ التحويل خارج المنصة'), 'Exception queue must surface pending and approved-unpaid payouts without automatically changing their state');
assert.ok(admin.includes('مرتبة من الأقدم إلى الأحدث'), 'Exception queue must sort by server creation timestamps and disclose its ordering');
assert.ok(admin.includes('العمر ليس SLA تعاقديًا') && admin.includes('قائمة متابعة وليست حكمًا تلقائيًا'), 'Exception queue must not misrepresent elapsed age as a contractual SLA or automatic violation');
assert.ok(admin.includes("rpc('marsoul_admin_list_courier_documents'") && admin.includes("d.review_status==='pending'") && admin.includes("d.review_status==='rejected'"), 'Exception queue must surface pending and rejected courier documents from the existing admin-only document RPC');
assert.ok(admin.includes("rpc('marsoul_admin_list_event_log')") && admin.includes("/fail|error|timeout|exception/"), 'Exception queue must surface recorded operational failure events without inventing new event records');
assert.ok(admin.includes('Promise.allSettled(pendingProfiles.map') && admin.includes('opsDocumentCache'), 'Document follow-up retrieval must tolerate individual courier document RPC failures without aborting the whole refresh');



const migrationReplayWorkflow = fs.readFileSync('.github/workflows/main-delivery-promotion-replay.yml','utf8');
assert.ok(migrationReplayWorkflow.includes('Verify all 240 main-plus-promotion migrations and forty-seven disposable bootstraps') && migrationReplayWorkflow.includes('test "$result" = "240|287"'), 'Disposable replay count guard must match the current 240 migrations plus 47 isolated bootstraps');
const exceptionLifecycleMigration = fs.readFileSync('supabase/migrations/20261231220000_marsoul_admin_exception_lifecycle.sql','utf8');
const exceptionLifecycleSqlTest = fs.readFileSync('supabase/tests/marsoul-admin-exception-lifecycle.sql','utf8');
assert.ok(exceptionLifecycleMigration.includes('create table public.marsoul_admin_exceptions') && exceptionLifecycleMigration.includes('exception_key text not null unique'), 'Exception tracking must persist stable idempotent identities');
assert.ok(exceptionLifecycleMigration.includes("status in ('open','acknowledged','resolved','reopened')") && exceptionLifecycleMigration.includes('source_last_seen_at'), 'Exception lifecycle must preserve explicit states and source last-seen metadata');
assert.ok(exceptionLifecycleMigration.includes('private.is_platform_admin()') && exceptionLifecycleMigration.includes('revoke all on public.marsoul_admin_exceptions from public,anon,authenticated'), 'Exception records must be admin-only');
assert.ok(exceptionLifecycleMigration.includes('marsoul_admin_sync_exceptions') && exceptionLifecycleMigration.includes('on conflict(exception_key) do update'), 'Refreshing source queues must not create duplicate exception rows');
assert.ok(exceptionLifecycleMigration.includes('source_last_seen_at=now()') && !exceptionLifecycleMigration.includes('source_last_seen_at=now(),updated_at=now()'), 'Background refreshes must not overwrite the timestamp of the last human/admin action');
assert.ok(exceptionLifecycleMigration.includes('marsoul_admin_transition_exception') && exceptionLifecycleMigration.includes("p_action in ('resolve','reopen')") && exceptionLifecycleMigration.includes('length(trim(coalesce(p_note'), 'Resolution and reopening must require a meaningful human note');
assert.ok(exceptionLifecycleMigration.includes("'متابعة استثناء: '||p_action") && exceptionLifecycleMigration.includes("values('exception',v_new.id"), 'Every exception state transition must append an admin audit record transactionally');
assert.ok(exceptionLifecycleSqlTest.includes('relrowsecurity') && exceptionLifecycleSqlTest.includes('has_table_privilege') && exceptionLifecycleSqlTest.includes('has_function_privilege'), 'Disposable PostgreSQL exception test must verify RLS and API role permissions');
assert.ok(exceptionLifecycleSqlTest.includes('Unauthenticated exception listing unexpectedly succeeded') && exceptionLifecycleSqlTest.includes('Stable exception identity did not prevent duplicate rows') && exceptionLifecycleSqlTest.includes('CI exception audit contract'), 'Disposable PostgreSQL exception test must cover unauthenticated denial, unique identity, and audit persistence');
assert.ok(migrationReplayWorkflow.includes('Verify Marsoul durable exception lifecycle security and audit on disposable PostgreSQL') && migrationReplayWorkflow.includes('marsoul-admin-exception-lifecycle.sql'), 'Full disposable migration workflow must execute the exception lifecycle SQL test');
assert.ok(admin.includes('marsoul_admin_sync_exceptions') && admin.includes('marsoul_admin_list_exceptions'), 'Operations queue must synchronize and reload durable exception records');
assert.ok(admin.includes('data-exception-action="acknowledge"') && admin.includes('data-exception-action="resolve"') && admin.includes('data-exception-action="reopen"'), 'Exception UI must support ownership, resolution, and reopening');
assert.ok(admin.includes('اختفاء الحالة من المصدر لا يغلقها تلقائيًا') && admin.includes('المصدر لم يعد يعرض الحالة'), 'Source disappearance must remain visible and never auto-resolve an exception');
assert.ok(admin.includes('سبب المعالجة وما تم فعليًا') && admin.includes('pendingAdminActions.has'), 'Exception mutations must require a resolution reason and guard duplicate actions');

console.log('Marsoul UI static contract passed.');
