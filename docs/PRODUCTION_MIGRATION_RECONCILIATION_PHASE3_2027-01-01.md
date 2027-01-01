# Production migration reconciliation — phase 3 (2027-01-01)

## Scope and safety

Read-only comparison against the live migration ledger, plus branch-only source reconciliation and disposable CI validation. No production DDL/DML, migration repair, hosted migration push, feature-flag change, merge, or deployment was performed.

Production project: `al-maaref-platform` (`llkxjglbxxsrhagjfhqx`).
Release-work branch: `feature/maaref-takata-experience-20261231`.

## Current migration inventory

After exact source reconciliation:

- Production migration ledger: **420** versions.
- Release-work branch: **367** SQL migration files.
- Exact version overlap: **262**.
- Production versions still absent from the branch: **158**.
- Branch versions not present in production: **105**.

The branch initially had 338 files and 162 exact version overlaps after the prior commercial source recovery.

## Exact hosted source matches restored

There were 86 production-missing versions for which a branch file with the same migration name existed under a shifted timestamp. Each candidate body was compared directly with `supabase_migrations.schema_migrations.statements` in the production project.

- **28** candidates were byte-for-byte identical to the hosted SQL body.
- **14** additional candidates differed only in leading/trailing whitespace; their internal SQL content matched exactly after trimming outer whitespace.
- **24** same-name candidates were token-equivalent after conservative SQL normalization (comments and whitespace/case outside quoted literals; dollar-quoted function bodies preserved); one was retained at its later branch timestamp for dependency order, and **23** hosted versions were restored.
- **8** additional renamed-source candidates were token-equivalent; one was retained at its later branch timestamp for dependency order, and **7** hosted versions were restored under their original IDs.
- **25** additional hosted historical migrations were restored as separate versions while preserving their branch variants; these are documented below.
- The hosted migration `20261202231438_guard_notification_dispatch_secret` is intentionally excluded because it assumes a numeric cron job ID not created by any migration in the production ledger.
- Two hardening migrations are retained at later branch timestamps because their target functions are created by later branch migrations: `harden_platform_admin_and_temp_courier_rpc_search_paths` and `harden_temp_courier_and_bus_wallet_rpc_search_path`.
- Current missing-version inventory: **158**. Three entries have known branch-order/forward exceptions (the two hardening migrations above and `allow_couriers_to_link_assigned_deliveries_to_support`); one has the named-job forward replacement for the unsafe numeric cron migration; 154 have no plausible branch source.
- Three further production migrations were restored from the hosted ledger: `20261214145008_restaurant_pickup_location_and_delivery_status_v1`, `20261127174514_whatsapp_inbox_foundation`, and `20261127173746_cloud_marketplace_onboarding_and_matching`. The pickup migration restores `public.restaurant_pickup_locations`; the WhatsApp foundation must precede conversation history; the original marketplace migration creates `organizations.is_listed` before the public directory migration. The branch's later marketplace variant remains as a forward migration.
- Two token-equivalent migrations were deliberately kept at later branch timestamps because the branch has prerequisite migrations absent from the production ledger: `harden_temp_courier_and_bus_wallet_rpc_search_path` (production version `20261213125007`) stays after `restore_temp_courier_tracking_and_booking_actions`; `allow_couriers_to_link_assigned_deliveries_to_support` (production version `20261213171451`, whose ledger name is timestamp-prefixed) stays after the branch's support-case RPC changes.

Verified exact versions restored:

| Production version | Migration |
|---|---|
| 20261201195221 | restaurant_menu_addons |
| 20261201195309 | link_food_orders_to_delivery_requests |
| 20261201195324 | target_food_orders_to_selected_restaurant |
| 20261201195329 | secure_delivery_handoff_details |
| 20261201195332 | delivery_courier_dispatch |
| 20261201195357 | courier_dispatch_accountability |
| 20261201195401 | restaurant_delivery_partners |
| 20261201195403 | courier_leave_wallet_incentives |
| 20261201195406 | courier_hours_compensation_settlement |
| 20261201195408 | courier_schedule_eligibility |
| 20261201195411 | delivery_finance_ledger_review |
| 20261201195418 | delivery_routes_and_km_pricing |
| 20261201195421 | delivery_route_quotes_per_company |
| 20261201195800 | delivery_pricing_management |
| 20261201200425 | delivery_courier_schedule_guard |
| 20261201200806 | delivery_dispatch_background_worker |
| 20261201203503 | secure_partner_external_routes |
| 20261202071243 | allow_contractor_organization_registration |
| 20261202230922 | admin_user_directory |
| 20261202231401 | secure_dashboard_report_permissions |
| 20261203082150 | first_month_full_feature_trial |
| 20261205225139 | enable_admin_courier_location_history_rls |
| 20261212165342 | route_restaurant_delivery_by_company_coverage |
| 20261212171248 | harden_timeline_insert_audit_triggers |
| 20261212171447 | harden_timeline_insert_audit_triggers |
| 20261213112903 | revoke_unused_legacy_authenticated_rpc_access |
| 20261214042810 | restrict_public_service_request_visibility_to_providers |
| 20261216210616 | save_restaurant_food_order_handoff |


Additional whitespace-only matches restored:

| Production version | Migration |
|---|---|
| 20261127174219 | private_auth_profile_bootstrap |
| 20261127174558 | whatsapp_conversation_history |
| 20261202064450 | add_delivery_courier_by_email |
| 20261212234805 | add_core_marketplace_delivery_fk_indexes |
| 20261212234907 | combine_request_insert_membership_and_feature_gate |
| 20261213114449 | make_platform_courier_leave_requests_invoker |
| 20261213114546 | make_my_courier_support_tickets_invoker |
| 20261213114620 | make_my_platform_courier_payouts_invoker |
| 20261213114633 | make_my_platform_courier_wallet_entries_invoker |
| 20261213114703 | make_my_courier_shift_requests_invoker |
| 20261213120257 | harden_temp_courier_work_log_search_path |
| 20261213125552 | fix_provider_offer_rls_request_visibility |
| 20261213162433 | restrict_delivery_rpc_execution_to_authenticated |
| 20261227232834 | fail_closed_platform_feature_controls |


Additional token-equivalent hosted migrations restored:

| Production version | Migration |
|---|---|
| 20261129035352 | lock_used_platform_owner_bootstrap |
| 20261201203705 | delivery_partner_coverage_and_offer_flow |
| 20261201203754 | external_dispatch_quota_exemption |
| 20261201203824 | intercity_partner_coverage |
| 20261201203950 | atomic_external_request_creation |
| 20261201204045 | restrict_external_request_rpc |
| 20261201204229 | sequential_restaurant_partner_dispatch |
| 20261201204306 | remove_legacy_external_route_rpc |
| 20261201204659 | maaref_ai_reports |
| 20261201204832 | maaref_ai_customer_reports |
| 20261201204950 | maaref_courier_reports |
| 20261201205038 | correct_courier_report_statuses |
| 20261205233013 | notify_admins_on_courier_support_replies |
| 20261212174654 | restaurant_menu_price_options |
| 20261213114041 | secure_platform_courier_profile_self_read_invoker |
| 20261213114129 | make_organization_weekly_hours_invoker |
| 20261213114155 | make_restaurant_weekly_hours_invoker |
| 20261213114312 | make_my_platform_courier_hours_invoker |
| 20261213114421 | make_my_bus_support_threads_invoker |
| 20261213125007 | harden_temp_courier_and_bus_wallet_rpc_search_path |
| 20261213125147 | default_push_notifications_off_until_device_registered |
| 20261213154529 | protect_submitted_courier_handoff_proof_files |
| 20261213162141 | remove_legacy_restaurant_delivery_rpc_overload |
| 20261213173201 | fix_platform_courier_dispatch_acceptance_sequence |


Additional renamed-source migrations restored:

| Production version | Migration | Previous branch filename |
|---|---|---|
| 20261127174113 | authenticated_business_directory | 20261127191500_authenticated_business_directory.sql |
| 20261202235730 | secure_delivery_pickup_status_and_dispatch_guard | 20261203060000_secure_delivery_pickup_status_and_dispatch_guard.sql |
| 20261213150924 | move_courier_shift_review_to_private | 20261213150700_move_courier_shift_review_to_private.sql |
| 20261213151352 | move_courier_shift_list_to_private | 20261213150800_move_courier_shift_list_to_private.sql |
| 20261213151524 | secure_restaurant_food_delivery_request | 20261213151000_secure_restaurant_food_delivery_request.sql |
| 20261213170113 | count_closed_cases_in_support_resolution_metrics | 20261213180500_count_closed_cases_in_support_resolution_metrics.sql |
| 20261213170422 | fix_support_escalation_recipient_loop | 20261213181500_fix_support_escalation_recipient_loop.sql |



Additional hosted historical versions restored while preserving branch variants:

| Production version | Migration |
|---|---|
| 20261127174258 | offer_decision_workflow |
| 20261201203338 | restaurant_external_delivery_dispatch |
| 20261202230442 | platform_staff_permissions |
| 20261204095623 | admin_courier_control_center_tracking |
| 20261205213802 | fix_shared_courier_location_history_trigger |
| 20261205235650 | courier_support_chat_reliability_and_notifications |
| 20261212170605 | extend_request_timeline_business_delivery_events |
| 20261213123301 | allow_delivery_handoff_to_individual_requester |
| 20261213154817 | enforce_gps_verified_delivery_pickup |
| 20261213154851 | enforce_customer_geofence_on_handoff_proof |
| 20261213155517 | require_accurate_restaurant_pickup_gps |
| 20261213155651 | fix_delivery_handoff_customer_identity |
| 20261213155824 | reject_missing_delivery_gps_coordinates |
| 20261213155922 | keep_customer_dropoff_details_private_for_restaurants |
| 20261213162334 | require_accurate_gps_at_delivery_proof |
| 20261213174358 | add_maaref_exchange_growth_goals |
| 20261213174439 | refine_maaref_exchange_goal_progress |

The additional exact production dependencies restored:

| Production version | Migration |
|---|---|
| 20261127173746 | cloud_marketplace_onboarding_and_matching |
| 20261127174514 | whatsapp_inbox_foundation |
| 20261214145008 | restaurant_pickup_location_and_delivery_status_v1 |

## Disposable validation

The first 28-version exact restoration was replayed from an empty disposable Supabase database:

- Workflow run: [53121694336](https://github.com/mohamed01111881242-jpg/Mohammed-power-steel-/actions/runs/53121694336)
- Commit: `6bc36fc265e4c9738f9e0c2aa3c9f282515917dc`
- Result: **success**
- Expected migration versions: **339**
- Applied migration versions: **339**
- Required Maaref core tables/RPCs: passed
- Commercial schema/RPC security contract: passed

The experience workflow then exposed stale static-test paths that still referenced two pre-reconciliation filenames. The test references were updated to the canonical hosted filenames in commit `8fed111305faf6b69ae34985aeb587e1fd8f350d`; the corresponding PR run `53121973671` passed PostgreSQL parser, isolated integration tests, Playwright/Chromium, routing, offline browser smoke tests, and static experience checks.

## Remaining reconciliation work

1. Review the single same-name production migration excluded for numeric cron job ID and confirm the named-job forward replacement fully preserves intended behavior.
2. Recover or account for the 163 production versions with no plausible branch source. Two further missing versions have branch-order exceptions and one has the cron replacement described above.
3. Review the 2 token-equivalent production versions intentionally retained at branch-specific timestamps and the 104 branch-only migration versions; distinguish true forward migrations, alternate histories, and superseded files.
4. Extend runtime commercial authorization tests across tenant admin/member, reseller, platform owner, support L1/L2, unrelated authenticated user, and anon.
5. Compare security-critical function bodies and grants after the canonical replay.
6. Review PR #131 base-branch relationship and release promotion plan.

## New runtime role-matrix regression

Added `supabase/tests/commercial-tenant-role-matrix.test.sql` and wired it into the full disposable replay workflow. It tests:

- an authorized tenant owner with both restaurant and branch delegation can read their own branch dashboard;
- an owner in tenant A cannot read tenant B's branch dashboard;
- a tenant owner with `tenant.manage_restaurants` but without `tenant.manage_branches` cannot read the branch dashboard or create a branch.

The role-matrix run exposed missing dependencies `restaurant_pickup_locations` and `whatsapp_inbox`, plus the missing `organizations.is_listed` prerequisite. Their hosted migrations were restored in historical order. The current full replay [53127726980](https://github.com/mohamed01111881242-jpg/Mohammed-power-steel-/actions/runs/53127726980) passed with **367 expected / 367 applied** migrations, required Maaref core objects, the commercial security contract, and the expanded tenant/platform/reseller/support role-matrix test. The customer/courier experience workflow [53127726973](https://github.com/mohamed01111881242-jpg/Mohammed-power-steel-/actions/runs/53127726973) also passed. The notification-dispatch numeric-job migration was excluded and replaced by the named-job forward migration described above. The role matrix verifies: authorized tenant owner succeeds; cross-tenant access is denied; restaurant-only permission cannot manage branches; tenant member cannot manage branches even when both capabilities are granted; non-platform user cannot change reseller status; non-reseller cannot issue a tenant license; and non-support user cannot request support assistance.

5. Implement the courier partner-assist workflow as a separate feature: the courier requests assistance through support; support reviews and decides; a helper is not assigned automatically; the helper receives protected address details only after accepting; and the customer sees and approves the helper compensation before it is charged. The current schema/RPC inventory contains no dedicated courier partner-assist table or function. The existing commercial support-assist workflow is for support staff access to tenant workspaces and is not a substitute.



Further hosted migrations restored from the integration history:

| Production version | Migration | Treatment |
|---|---|---|
| 20261204055247 | create_platform_ad_campaigns | Exact hosted body restored |
| 20261204055542 | harden_platform_ad_event_rpc | Exact hosted body restored after its campaign/RPC prerequisite |
| 20261206121630 | propose_negotiated_agreement_rpc | Exact hosted body restored |
| 20261206121653 | harden_propose_negotiated_agreement_validation | Exact hosted body restored after the proposal RPC |
| 20261206135357 | harden_temp_courier_booking_list_search_path | Exact hosted body restored |
| 20261206135543 | harden_temp_courier_sos_rpc_search_path | Exact hosted body restored |
| 20261206140145 | allow_support_read_staff_to_open_courier_support_chat | Exact hosted body restored |
| 20261206140643 | snapshot_missing_frontend_rpc_definitions | Exact hosted body restored after private platform ad event RPC |

The hosted version `20261206135450_harden_platform_admin_and_temp_courier_rpc_search_paths` is retained as branch migration `20261213140975_harden_platform_admin_and_temp_courier_rpc_search_paths.sql`, after the snapshot and temp-courier function restoration. Its original position failed because `admin_list_temp_courier_bookings()` did not yet exist in the branch at that point.
## Notification dispatcher cron migration exception

The hosted migration `20261202231438_guard_notification_dispatch_secret` calls `cron.alter_job(job_id := 2)`. The live production database currently has job ID 2 named `maaref-notification-dispatch-every-minute`, but no earlier migration in the hosted ledger creates that job. A disposable replay therefore fails with `Job 2 does not exist or you don't own it`. The branch's later `20261203050000_guard_notification_dispatch_secret.sql` is the safe forward replacement: it finds or creates the job by stable name and never assumes a generated numeric ID. The unsafe hosted migration file was removed from the replay branch; the live cron job was not changed.

## Live production permission gap

Read-only inspection of the live production definitions for `public.commercial_tenant_create_branch` and `public.commercial_tenant_branch_dashboard` confirmed that neither currently checks `tenant.manage_branches` independently. The release branch contains the forward migration `20270101200000_commercial_require_branch_management_permission.sql`, which adds that delegated permission check while preserving tenant-row quota serialization. It has **not** been applied to production. Do not enable delegated branch-management access in production until the full migration reconciliation is complete and the forward migration is safely deployed.

## Release gate

The production migration-history mismatch is **reduced but not resolved**. The branch is not approved for production migration push, PR merge, or deployment. The food-order release flag remains disabled. Continue only after the remaining source provenance and role-matrix gates pass.
