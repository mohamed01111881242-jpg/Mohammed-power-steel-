# Delivery and restaurant promotion audit — 2026-12-26

## Purpose
This is a documentation-only audit branch based on the current `main` commit. It does not change application code, database objects, production data, deployment settings, or GitHub Actions behavior.

## Refs inspected
- Target base: `main` at `cc26ec4468f1118b519de0ccdb29317c1a0f29d4`
- Source branch: `reconcile/main-dev-safety-2026-12-24`
- Scope: migration filenames matching delivery, restaurant, route, service request, handoff, or pickup.

## Finding
The source branch contains **87** delivery/restaurant-related migrations in this scope that are absent by filename from `main`. This is a dependency gap, not a safe list to copy wholesale. The filenames must be inspected for dependencies, replacement migrations, schema assumptions, grants, RLS policies, and function overloads before selecting a promotion set.

## Missing migrations by scope

### Restaurant and menu foundation (43)
- `20261127214952_add_restaurants_and_delivery_accounts.sql`
- `20261127215046_restaurant_menus_and_delivery_coverage.sql`
- `20261201195221_restaurant_menu_addons.sql`
- `20261201195324_target_food_orders_to_selected_restaurant.sql`
- `20261201195401_restaurant_delivery_partners.sql`
- `20261201203338_restaurant_external_delivery_dispatch.sql`
- `20261201204229_sequential_restaurant_partner_dispatch.sql`
- `20261212165342_route_restaurant_delivery_by_company_coverage.sql`
- `20261212174654_restaurant_menu_price_options.sql`
- `20261212204342_restaurant_requests_courier_only_when_ready.sql`
- `20261212204829_restaurant_food_order_handoff_and_linked_dispatch.sql`
- `20261212205750_target_food_orders_to_selected_restaurant.sql`
- `20261213114155_make_restaurant_weekly_hours_invoker.sql`
- `20261213143635_restaurant_order_items_snapshots.sql`
- `20261213143836_targeted_restaurant_order_matching.sql`
- `20261213151504_20261213150900_fix_restaurant_delivery_partner_handoff.sql`
- `20261213151524_20261213151000_secure_restaurant_food_delivery_request.sql`
- `20261213155517_require_accurate_restaurant_pickup_gps.sql`
- `20261213155922_keep_customer_dropoff_details_private_for_restaurants.sql`
- `20261213162141_remove_legacy_restaurant_delivery_rpc_overload.sql`
- `20261214084519_restaurant_order_operations_and_dashboard.sql`
- `20261214102719_restaurant_customer_progress_and_dashboard_metrics.sql`
- `20261214102734_require_accepted_restaurant_order_for_customer_progress.sql`
- `20261214102845_include_restaurant_reference_in_customer_order_progress.sql`
- `20261214145008_restaurant_pickup_location_and_delivery_status_v1.sql`
- `20261214145202_repair_restaurant_delivery_partner_dispatch_v1.sql`
- `20261214145223_restaurant_delivery_company_partner_options_v1.sql`
- `20261214145539_admin_restaurant_delivery_dispatch_control_v1.sql`
- `20261214145948_restaurant_delivery_partner_first_dispatch_v2.sql`
- `20261214150001_restaurant_partner_reject_fallback_dispatch_v1.sql`
- `20261214150021_restaurant_delivery_status_company_partner_visibility_v1.sql`
- `20261214150114_admin_restaurant_delivery_partner_monitor_v1.sql`
- `20261214150232_restaurant_partner_coverage_state_precision_v1.sql`
- `20261214170916_deduplicate_restaurant_partner_dispatch_trigger_v1.sql`
- `20261214171030_restaurant_delivery_status_include_company_partners_v1.sql`
- `20261214171346_reopen_cancelled_restaurant_delivery_task_v1.sql`
- `20261216210616_save_restaurant_food_order_handoff.sql`
- `20261219195018_commercial_tenant_restaurant_branches.sql`
- `20261225190000_prevent_duplicate_targeted_restaurant_order_notifications.sql`
- `20261225210000_restore_restaurant_delivery_partner_manager_rpc_grants.sql`
- `20261226003200_enforce_restaurant_partner_priority_in_response_rpc.sql`
- `20261226010000_restaurant_delivery_partner_three_minute_sla.sql`
- `20261226020000_serialize_restaurant_delivery_partner_responses.sql`

### Delivery dispatch, partners and coverage (64)
- `20261127214952_add_restaurants_and_delivery_accounts.sql`
- `20261127215046_restaurant_menus_and_delivery_coverage.sql`
- `20261201195309_link_food_orders_to_delivery_requests.sql`
- `20261201195329_secure_delivery_handoff_details.sql`
- `20261201195332_delivery_courier_dispatch.sql`
- `20261201195401_restaurant_delivery_partners.sql`
- `20261201195411_delivery_finance_ledger_review.sql`
- `20261201195418_delivery_routes_and_km_pricing.sql`
- `20261201195421_delivery_route_quotes_per_company.sql`
- `20261201195500_restrict_delivery_price_calculation_to_service_role.sql`
- `20261201195800_delivery_pricing_management.sql`
- `20261201200425_delivery_courier_schedule_guard.sql`
- `20261201200806_delivery_dispatch_background_worker.sql`
- `20261201203338_restaurant_external_delivery_dispatch.sql`
- `20261201203503_secure_partner_external_routes.sql`
- `20261201203705_delivery_partner_coverage_and_offer_flow.sql`
- `20261201204229_sequential_restaurant_partner_dispatch.sql`
- `20261202064450_add_delivery_courier_by_email.sql`
- `20261202235730_20261203060000_secure_delivery_pickup_status_and_dispatch_guard.sql`
- `20261203113919_delivery_courier_company_join_workflow.sql`
- `20261203114004_delivery_courier_application_profile_fields.sql`
- `20261203131716_normalize_delivery_request_city_matching.sql`
- `20261203132549_delivery_company_30m_reassignment_and_90m_expiry.sql`
- `20261203132745_restrict_delivery_timer_worker_execution.sql`
- `20261203132938_refine_delivery_timeout_notifications.sql`
- `20261203232239_secure_platform_courier_data_and_route.sql`
- `20261203233053_require_complete_parcel_route_before_free_dispatch.sql`
- `20261203233408_complete_request_after_free_courier_delivery.sql`
- `20261204005113_delivery_handoff_otp_proof_and_status_guard.sql`
- `20261206091221_add_delivery_supervisor_operations_tools.sql`
- `20261212165342_route_restaurant_delivery_by_company_coverage.sql`
- `20261212170605_extend_request_timeline_business_delivery_events.sql`
- `20261212204342_restaurant_requests_courier_only_when_ready.sql`
- `20261212204829_restaurant_food_order_handoff_and_linked_dispatch.sql`
- `20261212205015_food_order_delivery_city_for_checkout.sql`
- `20261212234805_add_core_marketplace_delivery_fk_indexes.sql`
- `20261213123301_allow_delivery_handoff_to_individual_requester.sql`
- `20261213151504_20261213150900_fix_restaurant_delivery_partner_handoff.sql`
- `20261213151524_20261213151000_secure_restaurant_food_delivery_request.sql`
- `20261213154529_protect_submitted_courier_handoff_proof_files.sql`
- `20261213154817_enforce_gps_verified_delivery_pickup.sql`
- `20261213155018_enforce_gps_verified_platform_delivery_pickup.sql`
- `20261213155651_fix_delivery_handoff_customer_identity.sql`
- `20261213155824_reject_missing_delivery_gps_coordinates.sql`
- `20261213162141_remove_legacy_restaurant_delivery_rpc_overload.sql`
- `20261213162334_require_accurate_gps_at_delivery_proof.sql`
- `20261213162433_restrict_delivery_rpc_execution_to_authenticated.sql`
- `20261214145008_restaurant_pickup_location_and_delivery_status_v1.sql`
- `20261214145202_repair_restaurant_delivery_partner_dispatch_v1.sql`
- `20261214145223_restaurant_delivery_company_partner_options_v1.sql`
- `20261214145539_admin_restaurant_delivery_dispatch_control_v1.sql`
- `20261214145948_restaurant_delivery_partner_first_dispatch_v2.sql`
- `20261214150001_restaurant_partner_reject_fallback_dispatch_v1.sql`
- `20261214150021_restaurant_delivery_status_company_partner_visibility_v1.sql`
- `20261214150114_admin_restaurant_delivery_partner_monitor_v1.sql`
- `20261214150232_restaurant_partner_coverage_state_precision_v1.sql`
- `20261214170916_deduplicate_restaurant_partner_dispatch_trigger_v1.sql`
- `20261214171030_restaurant_delivery_status_include_company_partners_v1.sql`
- `20261214171346_reopen_cancelled_restaurant_delivery_task_v1.sql`
- `20261219195015_commercial_tenant_delivery_workspace.sql`
- `20261225210000_restore_restaurant_delivery_partner_manager_rpc_grants.sql`
- `20261226003200_enforce_restaurant_partner_priority_in_response_rpc.sql`
- `20261226010000_restaurant_delivery_partner_three_minute_sla.sql`
- `20261226020000_serialize_restaurant_delivery_partner_responses.sql`

### Request lifecycle, routes and handoff (26)
- `20261201195329_secure_delivery_handoff_details.sql`
- `20261201195418_delivery_routes_and_km_pricing.sql`
- `20261201195421_delivery_route_quotes_per_company.sql`
- `20261201203503_secure_partner_external_routes.sql`
- `20261201204306_remove_legacy_external_route_rpc.sql`
- `20261202235730_20261203060000_secure_delivery_pickup_status_and_dispatch_guard.sql`
- `20261203232239_secure_platform_courier_data_and_route.sql`
- `20261203233053_require_complete_parcel_route_before_free_dispatch.sql`
- `20261204005113_delivery_handoff_otp_proof_and_status_guard.sql`
- `20261212165342_route_restaurant_delivery_by_company_coverage.sql`
- `20261212170259_service_request_timeline_audit.sql`
- `20261212204829_restaurant_food_order_handoff_and_linked_dispatch.sql`
- `20261213123301_allow_delivery_handoff_to_individual_requester.sql`
- `20261213151504_20261213150900_fix_restaurant_delivery_partner_handoff.sql`
- `20261213154529_protect_submitted_courier_handoff_proof_files.sql`
- `20261213154817_enforce_gps_verified_delivery_pickup.sql`
- `20261213154851_enforce_customer_geofence_on_handoff_proof.sql`
- `20261213155018_enforce_gps_verified_platform_delivery_pickup.sql`
- `20261213155517_require_accurate_restaurant_pickup_gps.sql`
- `20261213155651_fix_delivery_handoff_customer_identity.sql`
- `20261213164921_20261213171500_auto_route_support_cases_to_least_loaded_agent.sql`
- `20261213165055_20261213172500_route_support_to_platform_admin_when_no_agents.sql`
- `20261213165731_20261213175500_route_support_only_to_authorized_platform_owner.sql`
- `20261214042810_restrict_public_service_request_visibility_to_providers.sql`
- `20261214145008_restaurant_pickup_location_and_delivery_status_v1.sql`
- `20261216210616_save_restaurant_food_order_handoff.sql`

## Critical dependency chain established by source inspection
- Restaurant/delivery account types and request-type constraints depend on the existing `organizations`, `memberships`, and `service_requests` schema.
- Restaurant menu and delivery-area foundation introduces `restaurant_menu_items` and `delivery_service_areas`.
- Courier dispatch introduces `delivery_courier_presence`, `delivery_courier_assignments`, and `delivery_assignment_events`, and references `offers`, `memberships`, `service_requests`, `private.has_org_role`, and `private.is_org_member`.
- Partner preferences introduce `restaurant_delivery_partners`.
- External partner dispatch depends on route/handoff/pickup details and delivery coverage, plus existing request and organization data.
- Sequential dispatch and the three-minute SLA depend on `restaurant_external_delivery_dispatch`, `delivery_coverage_areas`, `delivery_route_details`, `delivery_request_pickup_locations`, `delivery_handoff_details`, `delivery_courier_assignments`, `platform_delivery_assignments`, and the existing response RPC.
- The final response-serialization migration establishes the parent-request-before-dispatch-child lock order. It must be promoted together with the exact SLA and base response implementation it wraps.

## Promotion decision
**BLOCKED — no production promotion in this audit.**

The missing files span the foundational schema, routing, handoff privacy, dispatch lifecycle, partner queue, security hardening, and later repairs. A small promotion containing only the SLA/serialization migrations or PR #45 tests would reference absent schema/functions. Copying the entire set without a dependency-aware replay would also be unsafe.

## Required next gate
1. Compare the full ordered migration history on both refs, not only filename matches.
2. Trace every referenced table, function, trigger, enum/check constraint, policy, grant, and cron job to its introducing migration.
3. Detect later replacement/repair migrations and preserve their ordering.
4. Build a main-based promotion branch containing the reviewed dependency closure only.
5. Replay the full resulting chain on disposable PostgreSQL seeded from current main; run Auth/RLS/tenant isolation, delivery workflow, SLA, deadlock, and concurrent acceptance tests.
6. Open a draft PR for review. No merge or deploy without explicit approval.

## Safety statement
No production database was accessed or changed. No migration was applied to production. No Pages or Edge Function deployment was triggered. No branch was merged to `main` by this audit.


## Expanded dependency trace — source-file inspection

The following source files were fetched from `reconcile/main-dev-safety-2026-12-24` and inspected directly. This is a dependency trace, not a promotion approval.

| Source migration | Definitions / key objects | Direct dependencies observed |
|---|---|---|
| `20261127214952_add_restaurants_and_delivery_accounts.sql` | Alters organization account-type and service-request type checks; replaces `create_organization_with_owner` | Existing `organizations`, `service_requests`, `memberships`, and `auth.uid()` |
| `20261127215046_restaurant_menus_and_delivery_coverage.sql` | Creates `restaurant_menu_items`, `delivery_service_areas`, indexes, RLS policies and grants | `organizations`, `memberships`, `gen_random_uuid()`, authenticated/anon roles |
| `20261201195332_delivery_courier_dispatch.sql` | Creates courier presence, assignments and assignment events; defines courier listing, presence, assignment, response, status and handoff RPCs | `organizations`, `service_requests`, `offers`, `memberships`, `auth.users`, `private.has_org_role`, `private.is_org_member`, `delivery_handoff_details` |
| `20261201195401_restaurant_delivery_partners.sql` | Creates `restaurant_delivery_partners`; defines partner directory/list/save/remove RPCs | `organizations`, `private.has_org_role`, authenticated identity |
| `20261201203338_restaurant_external_delivery_dispatch.sql` | Creates `restaurant_external_delivery_dispatch`; defines enqueue, list, respond and restaurant-status RPCs | `restaurant_delivery_partners`, `organizations`, `service_requests`, `offers`, `delivery_handoff_details`, `delivery_request_pickup_locations`, `delivery_route_quotes`, `private.has_org_role` |
| `20261201204229_sequential_restaurant_partner_dispatch.sql` | Replaces partner-list/status RPCs with sequential queue and coverage logic | `restaurant_external_delivery_dispatch`, `delivery_coverage_areas`, `delivery_route_details`, `delivery_request_pickup_locations`, `delivery_handoff_details`, `service_requests`, `private.has_org_role` |
| `20261226010000_restaurant_delivery_partner_three_minute_sla.sql` | Adds turn/deadline columns and expired state; moves existing response RPC into private schema and wraps it; creates SLA listing RPC and cron schedule | Existing external dispatch table and response RPC; `service_requests`; `delivery_coverage_areas`; `delivery_route_details`; `delivery_courier_assignments`; `platform_delivery_assignments`; pickup/handoff tables; `private.has_org_role`; `cron` |
| `20261226020000_serialize_restaurant_delivery_partner_responses.sql` | Replaces public response wrapper to lock parent request before dispatch child | Exact private implementation `private.respond_external_delivery_request_without_sla`, SLA refresher, `service_requests`, external dispatch table |

### Ordering and repair migrations that must not be skipped

The source audit's filename inventory identifies these later/adjacent migrations as part of the same behavior and security chain:
- `20261213162141_remove_legacy_restaurant_delivery_rpc_overload.sql` — removes an obsolete RPC overload; must be considered when checking function signatures and grants.
- `20261225210000_restore_restaurant_delivery_partner_manager_rpc_grants.sql` — restores manager RPC grants and must be replayed in its original order.
- `20261226003200_enforce_restaurant_partner_priority_in_response_rpc.sql` — enforces priority inside the response RPC before the SLA wrapper is applied.
- `20261226010000_restaurant_delivery_partner_three_minute_sla.sql` — wraps the priority-aware response implementation.
- `20261226020000_serialize_restaurant_delivery_partner_responses.sql` — adds the parent-first lock order around that wrapper.

### Newly confirmed promotion blockers

1. The external-dispatch migration directly references `delivery_route_quotes`, while the route/quote foundation is a separate migration (`20261201195421_delivery_route_quotes_per_company.sql`) and has its own route/pricing prerequisites.
2. Sequential dispatch requires both pickup/handoff data and normalized route/coverage data; those are introduced and hardened across multiple migrations, not in the partner-dispatch file itself.
3. The SLA migration moves an existing public function into the `private` schema and renames it. Promotion must prove the schema exists, the exact function signature exists at that point in history, and its execute grants are correctly restricted/restored.
4. The SLA logic references both company-courier and platform-courier assignment tables. Both assignment lifecycles must exist before the SLA migration is replayed.
5. The serialization fix is only valid after the exact SLA/private wrapper exists. It must not be cherry-picked independently.
6. Filename presence alone is insufficient: the migration chain must preserve original timestamp order and include later repairs, security hardening, trigger deduplication, and RPC overload cleanup.

### Evidence captured

- The eight source migrations above were successfully fetched from the development branch and inspected; their Git blob SHAs are retained in the Git history.
- The report remains based on `main` and contains documentation only.
- No SQL was executed against production or any connected production database. No production migration, deployment, merge, or release was performed.


## Expanded route, handoff and response-RPC trace

Additional source migrations were fetched and inspected to resolve the transitive prerequisites:

| Source migration | Objects introduced / changed | Dependency implications |
|---|---|---|
| `20261201195329_secure_delivery_handoff_details.sql` | Creates `delivery_handoff_details`; defines `save_delivery_handoff` and `get_delivery_handoff`; locks table behind security-definer RPCs | Requires `service_requests`, `offers`, `organizations`, `private.is_org_member`; contains customer/provider access checks and private address/phone/coordinate disclosure |
| `20261201195418_delivery_routes_and_km_pricing.sql` | Creates `delivery_route_details`, `delivery_pricing_rules`; defines route, pricing and courier route RPCs | Requires `service_requests`, `auth.users`, `organizations`, `delivery_courier_assignments`, `delivery_request_pickup_locations`, `delivery_handoff_details`, `private.has_org_role`, `private.is_platform_admin` |
| `20261201195421_delivery_route_quotes_per_company.sql` | Creates `delivery_route_quotes`; adds FK column to `offers`; installs route-change and offer-validation triggers | Requires `service_requests`, `organizations`, `delivery_pricing_rules`, `delivery_route_details`, `offers`; its trigger functions must be present before later response RPCs depend on company quotes |
| `20261201203503_secure_partner_external_routes.sql` | Defines external restaurant delivery request creation and route-detail persistence | Requires `service_requests`, `organizations`, `delivery_handoff_details`, `delivery_request_pickup_locations`, `delivery_route_details`, `private.has_org_role` |
| `20261226003200_enforce_restaurant_partner_priority_in_response_rpc.sql` | Replaces authoritative `respond_external_delivery_request`; locks parent request and partner queue in deterministic priority order | Requires `restaurant_external_delivery_dispatch`, `delivery_route_quotes`, `delivery_coverage_areas`, `delivery_route_details`, `offers`, `private.dispatch_ready_restaurant_food_order`, `private.has_org_role` |

### Security and correctness constraints surfaced

- Handoff details are intentionally inaccessible through direct table grants; access is mediated by authenticated security-definer RPCs. The privacy and authorization migrations must be promoted as a unit with the calling workflows.
- Route and quote correctness is enforced by database triggers: route changes invalidate quotes, and offer quote IDs must match both the delivery request and provider company. Omitting these trigger migrations would make the response RPC's quote validation incomplete.
- The priority response RPC itself locks the parent request and the queue in deterministic priority order, checks coverage at both ends of intercity routes, preserves free-Maaref-courier-first behavior, requires a valid unexpired company quote, creates the accepted offer, and cancels remaining pending partner rows.
- The SLA wrapper and serialization fix must therefore wrap this exact priority-aware implementation, not an earlier response function version. A promotion must prove that the `ALTER FUNCTION ... SET SCHEMA private` operation targets the intended final signature and that the private function remains non-executable by public/anon/authenticated roles.
- The source filename for the partner coverage/offer-flow migration in the inventory is `20261201203705_delivery_partner_coverage_and_offer_flow.sql` (not an inferred or shortened timestamp).

These findings increase the known dependency closure; they do not yet establish that the complete chain is ready to replay on a main-based disposable database.


## Repository-wide migration inventory correction (2026-12-26)

A complete GitHub Contents API inventory of the two migration directories was performed (not a sample):
- Development branch: **424** SQL migration files.
- Current `main`: **220` SQL migration files.
- Development filenames absent from `main`: **331`.
- Of those missing filenames, **241` match the broader restaurant/delivery dependency vocabulary (restaurant, delivery, courier, route, handoff, food_order, pickup, partner, offer, service_request, notification, support, membership, subscription, organization, permission, auth, finance, wallet).

This supersedes the earlier preliminary count of 87 missing files in the report. The earlier count was not a complete directory inventory; the corrected full inventory is 331 missing filenames. The count is filename-based and does not by itself prove all 331 are required for restaurant delivery.

### Relevant missing migration filenames (inventory only; original timestamp order)

- `20261127172534_subscription_foundation.sql`
- `20261127172551_tighten_function_permissions.sql`
- `20261127174113_authenticated_public_business_directory.sql`
- `20261127174219_private_auth_profile_bootstrap.sql`
- `20261127174258_offer_decision_workflow.sql`
- `20261127214952_add_restaurants_and_delivery_accounts.sql`
- `20261127215046_restaurant_menus_and_delivery_coverage.sql`
- `20261128005440_tighten_negotiation_message_permissions.sql`
- `20261128012753_platform_finance_ledger.sql`
- `20261201195221_restaurant_menu_addons.sql`
- `20261201195309_link_food_orders_to_delivery_requests.sql`
- `20261201195324_target_food_orders_to_selected_restaurant.sql`
- `20261201195329_secure_delivery_handoff_details.sql`
- `20261201195332_delivery_courier_dispatch.sql`
- `20261201195357_courier_dispatch_accountability.sql`
- `20261201195401_restaurant_delivery_partners.sql`
- `20261201195403_courier_leave_wallet_incentives.sql`
- `20261201195406_courier_hours_compensation_settlement.sql`
- `20261201195408_courier_schedule_eligibility.sql`
- `20261201195411_delivery_finance_ledger_review.sql`
- `20261201195418_delivery_routes_and_km_pricing.sql`
- `20261201195421_delivery_route_quotes_per_company.sql`
- `20261201195500_restrict_delivery_price_calculation_to_service_role.sql`
- `20261201195800_delivery_pricing_management.sql`
- `20261201200425_delivery_courier_schedule_guard.sql`
- `20261201200806_delivery_dispatch_background_worker.sql`
- `20261201203338_restaurant_external_delivery_dispatch.sql`
- `20261201203503_secure_partner_external_routes.sql`
- `20261201203705_delivery_partner_coverage_and_offer_flow.sql`
- `20261201203824_intercity_partner_coverage.sql`
- `20261201204229_sequential_restaurant_partner_dispatch.sql`
- `20261201204306_remove_legacy_external_route_rpc.sql`
- `20261201204950_maaref_courier_reports.sql`
- `20261201205038_correct_courier_report_statuses.sql`
- `20261202064450_add_delivery_courier_by_email.sql`
- `20261202071243_allow_contractor_organization_registration.sql`
- `20261202230442_platform_staff_permissions.sql`
- `20261202231401_secure_dashboard_report_permissions.sql`
- `20261202231438_guard_notification_dispatch_secret.sql`
- `20261202235730_20261203060000_secure_delivery_pickup_status_and_dispatch_guard.sql`
- `20261203110107_owner_organization_control_center.sql`
- `20261203113919_delivery_courier_company_join_workflow.sql`
- `20261203114004_delivery_courier_application_profile_fields.sql`
- `20261203114040_retire_direct_courier_email_add.sql`
- `20261203114211_employee_membership_codes_and_general_job_applications.sql`
- `20261203114238_include_all_non_customer_organizations_in_job_market.sql`
- `20261203122240_fix_membership_code_crypto_schema.sql`
- `20261203122539_courier_company_profiles_and_status_controls.sql`
- `20261203122708_enforce_suspended_courier_availability.sql`
- `20261203123123_reliable_courier_company_membership_lookup.sql`
- `20261203131716_normalize_delivery_request_city_matching.sql`
- `20261203132549_delivery_company_30m_reassignment_and_90m_expiry.sql`
- `20261203132745_restrict_delivery_timer_worker_execution.sql`
- `20261203132938_refine_delivery_timeout_notifications.sql`
- `20261203232105_add_platform_free_courier_dispatch.sql`
- `20261203232125_platform_courier_profile_and_task_rpcs.sql`
- `20261203232135_prevent_company_and_platform_courier_overlap.sql`
- `20261203232239_secure_platform_courier_data_and_route.sql`
- `20261203232455_prioritize_company_fallback_before_free_courier.sql`
- `20261203232612_free_courier_hours_and_leave_controls.sql`
- `20261203232641_include_free_courier_leave_in_shift_eligibility.sql`
- `20261203232649_allow_free_courier_active_task_after_shift.sql`
- `20261203232728_prevent_simultaneous_company_and_free_courier.sql`
- `20261203232745_free_courier_wallet_and_payouts.sql`
- `20261203232908_limit_free_courier_pending_offers.sql`
- `20261203232914_keep_location_for_pending_free_offer.sql`
- `20261203232950_admin_monitor_free_courier_assignments.sql`
- `20261203233020_count_offered_free_courier_tasks_in_admin.sql`
- `20261203233053_require_complete_parcel_route_before_free_dispatch.sql`
- `20261203233143_exclude_pending_entries_from_available_wallet_balance.sql`
- `20261203233207_require_approved_free_courier_for_shift.sql`
- `20261203233231_serialize_free_courier_payout_requests.sql`
- `20261203233408_complete_request_after_free_courier_delivery.sql`
- `20261203233423_protect_accepted_free_courier_assignment.sql`
- `20261203233444_isolate_free_dispatch_lane_from_company_offers.sql`
- `20261203233452_advance_expired_free_courier_offers.sql`
- `20261203233518_sync_parcel_destination_city_for_free_courier_matching.sql`
- `20261204001917_maaref_temporary_courier_booking.sql`
- `20261204002007_maaref_temp_courier_attendance.sql`
- `20261204002037_maaref_temp_courier_attendance_guardrails.sql`
- `20261204002635_maaref_temp_courier_daily_shift_consistency.sql`
- `20261204002803_maaref_temp_courier_booking_duration_validation.sql`
- `20261204002834_maaref_temp_courier_attendance_daily_v2.sql`
- `20261204002901_secure_temp_courier_individual_requester_checks.sql`
- `20261204003024_maaref_temp_courier_work_log_history.sql`
- `20261204003210_temp_courier_source_precedence_company_membership.sql`
- `20261204003301_temp_courier_daily_wage_total_settlement.sql`
- `20261204003405_maaref_temp_courier_sos_alert.sql`
- `20261204004259_provision_company_courier_profile_on_acceptance.sql`
- `20261204004538_temp_courier_duration_consistency_constraint.sql`
- `20261204004735_temp_courier_service_area_filter_and_application_alerts.sql`
- `20261204004822_temp_courier_booking_notifications_by_service_area.sql`
- `20261204005113_delivery_handoff_otp_proof_and_status_guard.sql`
- `20261204095623_admin_courier_control_center_tracking.sql`
- `20261205213802_fix_shared_courier_location_history_trigger.sql`
- `20261205225139_enable_admin_courier_location_history_rls.sql`
- `20261205233013_notify_admins_on_courier_support_replies.sql`
- `20261205235650_courier_support_chat_reliability_and_notifications.sql`
- `20261206020321_expand_scoped_platform_staff_permissions.sql`
- `20261206022010_enforce_scoped_bus_and_city_staff_permissions.sql`
- `20261206024308_enforce_staff_support_and_safety_permissions.sql`
- `20261206024334_allow_courier_staff_read_tools.sql`
- `20261206024614_enable_realtime_staff_support_chat.sql`
- `20261206090859_enforce_courier_and_finance_staff_permissions.sql`
- `20261206090920_audit_courier_staff_management_changes.sql`
- `20261206091055_restrict_courier_wallet_details_to_finance_staff.sql`
- `20261206091221_add_delivery_supervisor_operations_tools.sql`
- `20261206091433_expand_allowed_platform_staff_permissions.sql`
- `20261206091553_add_finance_supervisor_dashboard.sql`
- `20261206091748_add_subscription_and_operations_report_tools.sql`
- `20261206091828_add_finance_scoped_wallet_recipient_lookup.sql`
- `20261206091925_audit_courier_roster_zone_and_shift_changes.sql`
- `20261206101100_bus_driver_wallet_platform_dues.sql`
- `20261206101154_bus_wallet_admin_controls.sql`
- `20261206101316_bus_wallet_payment_balance_guard.sql`
- `20261206135357_harden_temp_courier_booking_list_search_path.sql`
- `20261206135450_harden_platform_admin_and_temp_courier_rpc_search_paths.sql`
- `20261206135543_harden_temp_courier_sos_rpc_search_path.sql`
- `20261206140145_allow_support_read_staff_to_open_courier_support_chat.sql`
- `20261212165342_route_restaurant_delivery_by_company_coverage.sql`
- `20261212170259_service_request_timeline_audit.sql`
- `20261212170605_extend_request_timeline_business_delivery_events.sql`
- `20261212174654_restaurant_menu_price_options.sql`
- `20261212204342_restaurant_requests_courier_only_when_ready.sql`
- `20261212204829_restaurant_food_order_handoff_and_linked_dispatch.sql`
- `20261212205015_food_order_delivery_city_for_checkout.sql`
- `20261212205750_target_food_orders_to_selected_restaurant.sql`
- `20261212234805_add_core_marketplace_delivery_fk_indexes.sql`
- `20261212234907_combine_request_insert_membership_and_feature_gate.sql`
- `20261213000827_restrict_direct_courier_shift_helper_execution.sql`
- `20261213040152_restrict_anonymous_access_to_private_authorization_helpers.sql`
- `20261213040204_grant_authenticated_conversation_access_helper.sql`
- `20261213112903_revoke_unused_legacy_authenticated_rpc_access.sql`
- `20261213114041_secure_platform_courier_profile_self_read_invoker.sql`
- `20261213114129_make_organization_weekly_hours_invoker.sql`
- `20261213114155_make_restaurant_weekly_hours_invoker.sql`
- `20261213114312_make_my_platform_courier_hours_invoker.sql`
- `20261213114421_make_my_bus_support_threads_invoker.sql`
- `20261213114449_make_platform_courier_leave_requests_invoker.sql`
- `20261213114546_make_my_courier_support_tickets_invoker.sql`
- `20261213114620_make_my_platform_courier_payouts_invoker.sql`
- `20261213114633_make_my_platform_courier_wallet_entries_invoker.sql`
- `20261213114703_make_my_courier_shift_requests_invoker.sql`
- `20261213120257_harden_temp_courier_work_log_search_path.sql`
- `20261213123301_allow_delivery_handoff_to_individual_requester.sql`
- `20261213125007_harden_temp_courier_and_bus_wallet_rpc_search_path.sql`
- `20261213125147_default_push_notifications_off_until_device_registered.sql`
- `20261213125552_fix_provider_offer_rls_request_visibility.sql`
- `20261213143635_restaurant_order_items_snapshots.sql`
- `20261213143836_targeted_restaurant_order_matching.sql`
- `20261213150924_20261213150700_move_courier_shift_review_to_private.sql`
- `20261213151352_20261213150800_move_courier_shift_list_to_private.sql`
- `20261213151504_20261213150900_fix_restaurant_delivery_partner_handoff.sql`
- `20261213151524_20261213151000_secure_restaurant_food_delivery_request.sql`
- `20261213154529_protect_submitted_courier_handoff_proof_files.sql`
- `20261213154817_enforce_gps_verified_delivery_pickup.sql`
- `20261213154851_enforce_customer_geofence_on_handoff_proof.sql`
- `20261213155018_enforce_gps_verified_platform_delivery_pickup.sql`
- `20261213155517_require_accurate_restaurant_pickup_gps.sql`
- `20261213155651_fix_delivery_handoff_customer_identity.sql`
- `20261213155824_reject_missing_delivery_gps_coordinates.sql`
- `20261213155922_keep_customer_dropoff_details_private_for_restaurants.sql`
- `20261213162141_remove_legacy_restaurant_delivery_rpc_overload.sql`
- `20261213162334_require_accurate_gps_at_delivery_proof.sql`
- `20261213162433_restrict_delivery_rpc_execution_to_authenticated.sql`
- `20261213164259_20261213170000_unified_support_ticketing_and_assignment.sql`
- `20261213164425_20261213170500_support_agent_directory_and_reply_guard.sql`
- `20261213164855_20261213171000_allow_support_agents_to_view_team_directory.sql`
- `20261213164921_20261213171500_auto_route_support_cases_to_least_loaded_agent.sql`
- `20261213165055_20261213172500_route_support_to_platform_admin_when_no_agents.sql`
- `20261213165214_20261213173000_support_departments_sla_and_escalation.sql`
- `20261213165236_20261213173500_support_assignment_history_and_quality_metrics.sql`
- `20261213165406_20261213174000_use_supported_notification_category_for_support.sql`
- `20261213165420_20261213174100_fix_support_case_notification_category.sql`
- `20261213165526_20261213174500_schedule_support_sla_escalation.sql`
- `20261213165609_20261213175000_treat_support_manage_as_read_permission.sql`
- `20261213165731_20261213175500_route_support_only_to_authorized_platform_owner.sql`
- `20261213170030_20261213180000_notify_requesters_and_agents_of_support_replies.sql`
- `20261213170113_20261213180500_count_closed_cases_in_support_resolution_metrics.sql`
- `20261213170246_20261213181000_distinguish_support_agents_from_platform_owner.sql`
- `20261213170422_20261213181500_fix_support_escalation_recipient_loop.sql`
- `20261213171220_20261213183000_link_support_cases_to_authorized_orders.sql`
- `20261213171357_20261213183200_show_linked_order_in_support_console.sql`
- `20261213171451_20261213183300_allow_couriers_to_link_assigned_deliveries_to_support.sql`
- `20261213173201_fix_platform_courier_dispatch_acceptance_sequence.sql`
- `20261214011624_restrict_ambassador_tables_to_authenticated.sql`
- `20261214042810_restrict_public_service_request_visibility_to_providers.sql`
- `20261214060436_bus_driver_offer_actions_and_timeout_worker.sql`
- `20261214074753_courier_geo_monitoring_and_alerts.sql`
- `20261214074907_schedule_courier_connection_watch.sql`
- `20261214082629_admin_notification_center.sql`
- `20261214082720_notification_batch_isolation.sql`
- `20261214082729_fix_notification_recipient_search.sql`
- `20261214082805_restrict_admin_notification_links.sql`
- `20261214082825_use_supported_admin_notification_category.sql`
- `20261214082914_admin_notification_history.sql`
- `20261214084519_restaurant_order_operations_and_dashboard.sql`
- `20261214102719_restaurant_customer_progress_and_dashboard_metrics.sql`
- `20261214102734_require_accepted_restaurant_order_for_customer_progress.sql`
- `20261214102845_include_restaurant_reference_in_customer_order_progress.sql`
- `20261214124844_add_food_order_stage_sla_monitor.sql`
- `20261214144312_provider_reward_points_wallet_v1.sql`
- `20261214145008_restaurant_pickup_location_and_delivery_status_v1.sql`
- `20261214145202_repair_restaurant_delivery_partner_dispatch_v1.sql`
- `20261214145223_restaurant_delivery_company_partner_options_v1.sql`
- `20261214145539_admin_restaurant_delivery_dispatch_control_v1.sql`
- `20261214145948_restaurant_delivery_partner_first_dispatch_v2.sql`
- `20261214150001_restaurant_partner_reject_fallback_dispatch_v1.sql`
- `20261214150021_restaurant_delivery_status_company_partner_visibility_v1.sql`
- `20261214150114_admin_restaurant_delivery_partner_monitor_v1.sql`
- `20261214150232_restaurant_partner_coverage_state_precision_v1.sql`
- `20261214170916_deduplicate_restaurant_partner_dispatch_trigger_v1.sql`
- `20261214171030_restaurant_delivery_status_include_company_partners_v1.sql`
- `20261214171346_reopen_cancelled_restaurant_delivery_task_v1.sql`
- `20261214224709_free_courier_first_sequential_dispatch_and_response_score.sql`
- `20261214224753_enforce_free_courier_priority_before_company_acceptance.sql`
- `20261214224816_score_courier_response_time_on_acceptance.sql`
- `20261214224851_score_all_courier_response_decisions_by_time.sql`
- `20261216210616_save_restaurant_food_order_handoff.sql`
- `20261219194901_commercial_tenant_memberships.sql`
- `20261219194941_commercial_finance_history_and_dashboards.sql`
- `20261219194951_commercial_reseller_permissions_and_audit.sql`
- `20261219194958_commercial_tenant_team_permissions.sql`
- `20261219195015_commercial_tenant_delivery_workspace.sql`
- `20261219195018_commercial_tenant_restaurant_branches.sql`
- `20261219195107_commercial_company_support_desk.sql`
- `20261219195112_commercial_support_notifications_and_company_cases.sql`
- `20261219195115_commercial_support_permission_hardening.sql`
- `20261219195117_fix_commercial_support_scoped_staff_lookup.sql`
- `20261219195120_commercial_support_company_target_directory.sql`
- `20261219195122_commercial_support_critical_owner_alerts.sql`
- `20261219195125_commercial_support_assist_and_unassigned_alerts.sql`
- `20261219195128_commercial_support_l2_scope_and_team_privacy.sql`
- `20261225181048_restrict_anon_admin_notification_rpcs_20261225.sql`
- `20261225190000_prevent_duplicate_targeted_restaurant_order_notifications.sql`
- `20261225193000_separate_notification_management_permission.sql`
- `20261225200000_use_canonical_platform_admin_for_temp_courier_rpcs.sql`
- `20261225210000_restore_restaurant_delivery_partner_manager_rpc_grants.sql`
- `20261226003200_enforce_restaurant_partner_priority_in_response_rpc.sql`
- `20261226010000_restaurant_delivery_partner_three_minute_sla.sql`
- `20261226020000_serialize_restaurant_delivery_partner_responses.sql`

### Promotion consequence

The development branch is not a small feature branch relative to `main`: its migration history is materially different. Do not transplant the full directory or use a broad merge. The next promotion artifact must be a dependency-closed, timestamp-ordered, main-based bundle with each included migration justified and all referenced prerequisites verified. The 331-file inventory is a warning about divergence, not a directive to port every file.

## Semantic comparison batch — main vs development (2026-12-26)

Direct source-file comparisons were performed for the following paired migrations. Whitespace/comments were normalized for comparison; this is source equivalence evidence, not a substitute for database replay.

| Development migration | Existing main counterpart | Comparison result |
|---|---|---|
| `20261201203503_secure_partner_external_routes.sql` | `20261202061000_secure_partner_external_routes.sql` | Byte-for-byte identical |
| `20261212165342_route_restaurant_delivery_by_company_coverage.sql` | `20261212170000_route_restaurant_delivery_by_company_coverage.sql` | Byte-for-byte identical |
| `20261201203705_delivery_partner_coverage_and_offer_flow.sql` | `20261202062000_delivery_partner_coverage_and_offer_flow.sql` | Identical after whitespace/comment normalization |
| `20261201204229_sequential_restaurant_partner_dispatch.sql` | `20261202067000_sequential_restaurant_partner_dispatch.sql` | Identical after whitespace/comment normalization |
| `20261201203338_restaurant_external_delivery_dispatch.sql` | `20261202060000_restaurant_external_delivery_dispatch.sql` | Identical after whitespace normalization; observed difference is formatting whitespace only |

These five pairs are therefore not missing features and should not be recopied into main.

### Foundational migrations are not interchangeable by filename

Two other pairs were compared and are not identical:
- `20261127214952_add_restaurants_and_delivery_accounts.sql` vs `20261130130000_enable_restaurant_and_delivery_sectors.sql`: main's version includes explicit null rejection for account type, SQLSTATE 42501 for unauthenticated access, and `SECURITY INVOKER`; the development copy is older/different. Keep the current main version; do not overwrite it with the development copy.
- `20261127215046_restaurant_menus_and_delivery_coverage.sql` vs `20261130180000_restaurant_menu_and_delivery_areas.sql`: main's version has a different menu schema and additional delivery-area definitions/constraints. It is not a drop-in replacement. Preserve main's schema and compare later menu changes as incremental alterations only.

### New behavior absent from the main migration inventory

The following development migrations have no corresponding later-timestamped migration in the current main inventory and represent the current candidate delta:
1. `20261226003200_enforce_restaurant_partner_priority_in_response_rpc.sql` — authoritative RPC enforces partner priority, pickup/dropoff coverage, free-Maaref-courier-first behavior, valid route quote, and queue advancement.
2. `20261226010000_restaurant_delivery_partner_three_minute_sla.sql` — adds turn/deadline fields and expired state, preserves the priority-aware RPC under a private name, creates the SLA wrapper/list RPC, and schedules the 15-second refresher.
3. `20261226020000_serialize_restaurant_delivery_partner_responses.sql` — enforces parent-request-before-dispatch-child locking around the SLA wrapper.

These three must be treated as one ordered unit. The SLA migration renames the existing public response RPC into `private.respond_external_delivery_request_without_sla`; therefore it must follow the priority RPC migration. The serialization migration then replaces the public wrapper and must follow the SLA migration.

### Promotion status after this batch

- The 331 number remains the count of development-only filenames, not missing functionality.
- At least five key delivery/coverage/dispatch filename gaps have now been proven equivalent to main and must be excluded from any copy list.
- Two foundational filename gaps map to different, already-present main implementations and must not be copied over main.
- The three priority/SLA/serialization migrations are the only newly confirmed candidate behavior in this batch; they remain unpromoted pending a main-based disposable replay, including dependency and lock/concurrency tests.
- No SQL was applied, no production database was touched, and no deployment or merge occurred.

### Report correction notice

The earlier sections of this document contain the preliminary scoped statement that 87 migrations were missing. That number is superseded by the complete directory inventory correction later in this report: 331 development-only filenames. The 87 figure must not be used as the full inventory count.