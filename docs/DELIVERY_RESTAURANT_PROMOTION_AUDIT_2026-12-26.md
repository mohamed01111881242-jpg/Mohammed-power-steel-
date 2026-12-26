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
