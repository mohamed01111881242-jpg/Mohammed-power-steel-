# Trigger-function source and dependency audit — 2026-12-21

## Scope and method
Read-only inspection of the live Supabase catalog for non-internal triggers attached to courier/delivery tables and the shared marketplace tables `service_requests`, `organizations`, and `memberships`. Retrieved trigger definitions, owning schema/function, function owner, SECURITY DEFINER flag, function settings, trigger enabled state, and raw function ACL. No production DDL, DML, grants, or policy changes were made.

This is a catalog/body-text dependency review, not a full PostgreSQL dependency graph. PL/pgSQL body references are not reliably represented in `pg_depend`; therefore body references were reviewed separately. Dynamic SQL and external scheduler/job invocation remain outside this pass.

## Inventory result
- 34 distinct trigger functions in the selected scope.
- All are owned by `postgres`.
- 32 are SECURITY DEFINER; 2 are SECURITY INVOKER (`private.guard_service_request_status` and `public.set_updated_at`).
- All SECURITY DEFINER functions observed in this scope have an empty `search_path` setting.
- All listed triggers were enabled in the live catalog (`tgenabled = O`).
- Most private helper functions have ACL `{postgres=X/postgres}`; some show default ACL. The exact raw ACL must be preserved per signature in any future recovery artifact; do not infer grants from the function schema alone.

## Trigger functions and source/dependency mapping

### Courier onboarding and attendance
- `private.claim_courier_registration_code_on_signup()` — trigger on `auth.users`; validates and consumes registration code, creates either company courier or platform courier profile/presence, updates code usage. Source verified in `20261206001459_courier_registration_codes_weekly_start_location_and_attendance.sql`. Dependencies include `courier_registration_codes`, `organizations`, `memberships`, `delivery_courier_profiles`, `delivery_courier_presence`, `platform_courier_profiles`, `platform_courier_presence`, and auth user metadata.
- `private.pause_courier_until_start_checkin()` — trigger on `courier_start_assignments`; clears same-day attendance after material assignment changes and pauses the applicable courier presence. Its body depends on `courier_start_attendance`, `delivery_courier_presence`, and `platform_courier_presence`. Exact original source file still needs confirmation.
- `private.guard_courier_start_attendance_before_availability()` — triggers on company and platform presence; checks assignment, scheduled start time, and attendance before availability can be enabled. Depends on `courier_start_assignments`, `courier_start_attendance`, and `private.courier_shift_start_time(...)`. Exact source migration not yet confirmed.
- `private.seed_platform_courier_hours()` — trigger on `platform_courier_profiles`; creates seven default operating-hour rows in `platform_courier_operating_hours`. Exact source migration not yet confirmed.
- `private.seed_delivery_courier_operating_hours()` — triggers on membership insert/update; creates company courier hours in `courier_operating_hours`, gated by a delivery-company organization. Exact source migration not yet confirmed.
- `private.seed_delivery_company_operating_hours()` — trigger on organizations; creates default organization hours for delivery companies. Exact source migration not yet confirmed.
- `private.disable_free_courier_when_joining_company()` — membership trigger enforcing separation between free/platform courier and company courier modes. Exact source migration not yet confirmed.

### Courier zones, monitoring, and administration
- `private.audit_courier_admin_table_change()` — 10 triggers across courier zone groups/members/zones, shift/start assignments, company courier profiles, and platform courier profile/leave/payout/wallet tables. Writes sanitized before/after snapshots to `platform_admin_audit_log`; excludes phone, vehicle plate, email, location coordinates, and display name from snapshots. Exact source migration not yet confirmed.
- `private.capture_courier_geo_monitoring()` — 2 triggers on company and platform presence. Resolves stale/zone-exit events and creates/updates `courier_monitoring_events`; reads zone groups, memberships, zones, and calls `private.courier_point_in_polygon(...)`. Source file for the complete function/trigger pair remains unconfirmed.
- `private.enforce_courier_operating_zone_assignment()` — 2 triggers on company/platform assignments; checks courier zone group membership, route pickup coordinates, and polygon inclusion. Depends on `courier_zone_group_members`, `courier_zone_groups`, `courier_operating_zones`, `delivery_route_details`, and `private.point_in_courier_polygon(...)`. Related zone-management DDL is verified in `20261206003428_courier_multi_zone_group_management.sql`; the complete trigger/function source is not yet verified.
- `public.capture_admin_courier_location_history()` — 2 triggers on company/platform presence; writes coordinates to `admin_courier_location_history`. Exact source migration not yet confirmed.
- `private.enforce_delivery_schedule_eligibility()` — trigger on company courier assignments; checks scheduled/eligible delivery windows. Exact source migration not yet confirmed.

### Dispatch, delivery, handoff, and finance
- `private.award_completed_courier_campaigns()` — trigger on company courier assignment delivered status; reads incentive campaigns and assignments, writes incentive awards and company courier wallet entries. Exact source migration not yet confirmed.
- `private.snapshot_delivery_fee_settlement()` — trigger on company assignment delivered status; reads request/offers and compensation contracts, writes fee settlements and courier wallet ledger entries. Exact source migration not yet confirmed.
- `private.create_delivery_finance_ledger_entries()` — trigger on delivery fee settlements; writes delivery finance ledger entries. Exact source migration not yet confirmed.
- `private.enforce_handoff_proof_customer_geofence()` — trigger on `delivery_handoff_proofs`; validates customer handoff geofence. Source table/function origin remains unresolved.
- `private.notify_maaref_courier_assignment()` — 2 triggers on company assignment insert/update; notification dispatch side effects. Exact source migration not yet confirmed.
- `private.audit_platform_finance_change()` — trigger on `delivery_finance_ledger`; writes finance change audit entries to `platform_admin_audit_log`. Exact source migration not yet confirmed.
- `private.audit_delivery_route_timeline()` — trigger on `delivery_route_details`; writes `service_request_timeline`. Exact source migration not yet confirmed.
- `private.sync_delivery_request_city_from_route()` — trigger on `delivery_route_details`; fills request city when empty. Exact source migration not yet confirmed.
- `public.enqueue_restaurant_delivery_companies_for_route()` — trigger on `delivery_route_details`; discovers eligible delivery companies and writes `restaurant_external_delivery_dispatch`. Exact source migration not yet confirmed.
- `public.invalidate_delivery_route_quotes_on_route_change()` — trigger on route details; blocks route edits after offers and deletes stale route quotes. Exact source migration not yet confirmed.
- `private.audit_restaurant_delivery_dispatch_timeline()` — trigger on `restaurant_external_delivery_dispatch`; writes timeline events. Exact source migration not yet confirmed.
- `public.enqueue_restaurant_external_delivery_partners()` — trigger on `service_requests`; queues restaurant delivery partners for delivery requests. Exact source migration not yet confirmed.
- `private.create_delivery_request_for_food_order()` — trigger on `service_requests`; current live function body is a no-op returning NEW. Do not assume it creates the delivery request; inspect the active food-order dispatch path separately.
- `private.enforce_courier_operating_zone_assignment()` also gates platform assignments, as described above.
- The platform dispatch function `public.dispatch_next_platform_courier(uuid)` is not a trigger function, but its zone-selection dependency was inspected in `20261206004138_platform_dispatch_respects_courier_operating_zones.sql`. That migration uses platform delivery assignment/attempt/event tables whose original creation source remains a separate blocker.

### Shared marketplace / subscription triggers in selected scope
- `private.assign_first_month_full_trial()` — organization insert trigger; depends on `subscription_plans` and `subscriptions`. Source is the first-month full-trial migration family; exact filename must be confirmed during a targeted source scan.
- `private.enforce_subscription_limits()` — membership and service-request triggers; depends on subscription entitlements/limits. Exact source migration not yet confirmed.
- `private.award_provider_points_on_completed_request()` — service request completion trigger; depends on provider reward config, offers, and reward points ledger. Exact source migration not yet confirmed.
- `private.notify_maaref_matching_providers()` and `private.notify_maaref_targeted_restaurant_food_order()` — service-request triggers; notification/matching side effects. Exact source migrations not yet confirmed.
- `public.capture_service_request_timeline()` — service-request trigger; writes request creation/status changes to `service_request_timeline`. Exact source migration not yet confirmed.
- `private.guard_service_request_status()` — SECURITY INVOKER trigger on service requests; status transition guard. Exact source migration not yet confirmed.
- `public.assign_membership_code()` — membership insert trigger; uses `extensions.gen_random_bytes` and memberships. Exact source migration not yet confirmed.
- `public.set_updated_at()` — timestamp triggers on organizations and service requests; baseline helper in `supabase/schema.sql` or later replacement should be checked against current live body.

## Source files verified in this pass
1. `20261206001459_courier_registration_codes_weekly_start_location_and_attendance.sql` contains the courier registration-code claim trigger and its supporting registration/start-point schema and RPCs.
2. `20261206003428_courier_multi_zone_group_management.sql` contains zone-group and operating-zone management DDL/RPCs.
3. `20261206004138_platform_dispatch_respects_courier_operating_zones.sql` contains the platform dispatch function's zone-aware candidate selection; it does not establish the missing foundational DDL for platform delivery assignments/attempts/events.
4. `20261206023000_courier_delivery_ratings.sql` was inspected as a nearby migration but does not establish the trigger-function origins listed above.

GitHub code-search API returned zero matches for selected exact function identifiers; this is not treated as proof that source does not exist. The previous recursive scan across 41 repository branches did not locate the missing platform-courier foundation migration files.

## Recovery blockers and required next checks
- Confirm exact source migrations for the remaining trigger functions by scanning candidate migration contents, not filenames alone.
- Resolve the source DDL for `courier_monitoring_events`, `delivery_handoff_proofs`, and `admin_courier_location_history`.
- Obtain authoritative original source for the 10 platform courier/platform delivery foundation tables. Current catalog snapshots are current-state evidence, not migration history.
- Build transitive closure for referenced relations, helper functions, extensions, trigger order, ACLs, and all policies before generating any replayable recovery migration.
- Preserve trigger timing/events, enabled state, function owner, SECURITY DEFINER/INVOKER, `search_path`, ACLs, and ordering exactly. Do not copy live function bodies into a new migration until source history and dependency closure are reconciled.

## Safety boundary
This report is read-only evidence. No production changes, no migration replay, no Supabase paid branch, no main-branch merge, and no manual GitHub Actions run were performed. The local replay preflight remains blocked; this report does not change that status.


## Source-file reconciliation addendum — targeted content scan

The following exact source definitions were confirmed by fetching and inspecting migration contents on `feature/maaref-commercial-platform` (not by filename inference):

| Live function / trigger family | Verified source file(s) | Result |
|---|---|---|
| `private.seed_delivery_company_operating_hours()` and `private.seed_delivery_courier_operating_hours()` | `20261204063243_seed_delivery_company_courier_default_hours.sql` | Both function definitions confirmed. |
| `public.capture_admin_courier_location_history()` | `20261204114500_admin_courier_control_center_tracking.sql`; later correction `20261205220000_fix_shared_courier_location_history_trigger.sql`; ACL restriction `20261206050000_restrict_courier_location_trigger_function.sql`; RLS hardening `20261206060000_enable_admin_courier_location_history_rls.sql` | Full evolution chain located. The first file creates `admin_courier_location_history`; the later fix handles the platform presence row without assuming an `organization_id` column. |
| `private.pause_courier_until_start_checkin()` and `private.guard_courier_start_attendance_before_availability()` | `20261206001919_courier_start_attendance_required_before_availability.sql`; replacement `20261206002534_invalidate_start_attendance_when_weekly_point_changes.sql` | Initial trigger definitions and later function replacement confirmed. |
| `private.enforce_courier_operating_zone_assignment()` | `20261206004030_enforce_courier_group_zones_for_delivery_assignment.sql` | Function definition confirmed; its referenced zone tables and polygon helper remain part of transitive closure. |
| `private.award_completed_courier_campaigns()` | `20261201240000_courier_leave_wallet_incentives.sql` | Exact function definition found. |
| `private.snapshot_delivery_fee_settlement()` | `20261201250000_courier_hours_compensation_settlement.sql` | Exact function definition found. |
| `private.create_delivery_finance_ledger_entries()` | `20261201270000_delivery_finance_ledger_review.sql` | Exact function definition found. |

### Important negative findings
- `20261206010000_courier_private_handoff_proofs.sql` does **not** create `public.delivery_handoff_proofs` and does **not** define `private.enforce_handoff_proof_customer_geofence()`. It defines `private.can_view_courier_handoff_photo()` and `public.submit_delivery_handoff_proof(...)`, plus private storage-bucket/access setup. Therefore the live handoff-proof table and its geofence trigger still lack a confirmed source in this pass.
- The inspected source candidates did not identify the original definitions for `private.capture_courier_geo_monitoring()`, `private.seed_platform_courier_hours()`, `private.disable_free_courier_when_joining_company()`, `private.audit_courier_admin_table_change()`, `private.notify_maaref_courier_assignment()`, or `private.audit_platform_finance_change()`. These remain unresolved rather than being attributed to a nearby migration.
- The exact source for `private.guard_courier_start_attendance_before_availability()` is confirmed, but its helper `private.courier_shift_start_time(...)` and weekly schedule evolution must be replayed in dependency order; `20261206001744_courier_start_reminders_follow_weekly_operating_hours.sql` is a relevant helper evolution candidate.
- The location-history table source is now identified, so it is no longer an unresolved table-creation item. This does not resolve the other missing foundation DDL.

### Updated recovery status
Confirmed source mappings have improved, but no replay-ready recovery package is authorized. Outstanding blockers include the 10 platform courier/platform delivery foundation table origins, the two unresolved handoff/monitoring table/function chains, and the still-unmapped trigger functions listed above. All source findings are limited to the checked development branch; they do not prove the same files match the production migration ledger unless the exact ledger versions and checksums are reconciled.


## Follow-up source-file matching — 2026-12-21

A second targeted content scan inspected 18 additional migration files. The following source matches are now verified by exact function-name occurrences in file contents (not inferred from filenames):

| Live trigger/function | Verified source file | Finding |
|---|---|---|
| `private.seed_delivery_company_operating_hours()` | `20261204063243_seed_delivery_company_courier_default_hours.sql` | Exact function definition found |
| `private.seed_delivery_courier_operating_hours()` | `20261204063243_seed_delivery_company_courier_default_hours.sql` | Exact function definition found |
| `public.capture_admin_courier_location_history()` | `20261204114500_admin_courier_control_center_tracking.sql` | Original table and function found; later revised by `20261205220000_fix_shared_courier_location_history_trigger.sql` and hardened by `20261206050000_restrict_courier_location_trigger_function.sql` |
| `private.pause_courier_until_start_checkin()` | `20261206001919_courier_start_attendance_required_before_availability.sql` | Exact function definition found; later revised by `20261206002534_invalidate_start_attendance_when_weekly_point_changes.sql` |
| `private.guard_courier_start_attendance_before_availability()` | `20261206001919_courier_start_attendance_required_before_availability.sql` | Exact function definition found |
| `private.enforce_courier_operating_zone_assignment()` | `20261206004030_enforce_courier_group_zones_for_delivery_assignment.sql` | Exact function definition found; related group/zone schema is in `20261206003428_courier_multi_zone_group_management.sql` |
| `private.award_completed_courier_campaigns()` | `20261201240000_courier_leave_wallet_incentives.sql` | Exact function definition and incentive table DDL found |
| `private.snapshot_delivery_fee_settlement()` | `20261201250000_courier_hours_compensation_settlement.sql` | Exact function definition and settlement/compensation table DDL found |
| `private.create_delivery_finance_ledger_entries()` | `20261201270000_delivery_finance_ledger_review.sql` | Exact function definition and delivery finance ledger DDL found |

Additional table-origin resolution:
- `public.admin_courier_location_history` is created in `20261204114500_admin_courier_control_center_tracking.sql`.
- `public.delivery_finance_ledger` is created in `20261201270000_delivery_finance_ledger_review.sql`.
- `public.delivery_fee_settlements` and `public.courier_compensation_contracts` are created in `20261201250000_courier_hours_compensation_settlement.sql`.
- `public.courier_incentive_campaigns` and `public.courier_incentive_awards` are created in `20261201240000_courier_leave_wallet_incentives.sql`.
- `public.restaurant_external_delivery_dispatch` is created in `20261202060000_restaurant_external_delivery_dispatch.sql`.
- `public.delivery_courier_presence` and `public.delivery_courier_assignments` are created in `20261201210000_delivery_courier_dispatch.sql`.
- `public.delivery_request_pickup_locations`, `public.delivery_dispatch_attempts`, `public.delivery_company_ledger`, and `public.courier_reliability_events` are created in `20261201220000_courier_dispatch_accountability.sql`.

Still unresolved after this scan:
- `private.capture_courier_geo_monitoring()`
- `private.seed_platform_courier_hours()`
- `private.disable_free_courier_when_joining_company()`
- `private.enforce_handoff_proof_customer_geofence()`
- `private.notify_maaref_courier_assignment()`
- `public.platform_courier_profiles`, `public.platform_courier_presence`, `public.platform_courier_response_metrics`, `public.platform_courier_operating_hours`, `public.platform_courier_leave_requests`, `public.platform_courier_wallet_ledger`, `public.platform_courier_payout_requests`, `public.platform_delivery_assignments`, `public.platform_delivery_dispatch_attempts`, and `public.platform_delivery_events`: original foundational CREATE TABLE source files remain absent from the repository branches already scanned.
- `public.courier_monitoring_events` and `public.delivery_handoff_proofs`: creation source not established. The migration `20261206010000_courier_private_handoff_proofs.sql` defines proof access/submission routines but the inspected file does not create `delivery_handoff_proofs`.

Search limitation: GitHub code search for exact identifiers returned no results because it searches the repository default branch, not necessarily the development branch. The positive source matches above come from direct fetches of files on `feature/maaref-commercial-platform`; negative matches are limited to the inspected candidate files and must not be treated as proof of global absence.

No production changes or replay were performed. Recovery remains blocked pending the unresolved source and dependency items above.


## Second follow-up: handoff, notification, and platform bootstrap candidates — 2026-12-21

A further content-level scan verified two more exact function origins:

- `private.enforce_handoff_proof_customer_geofence()` is defined in `20261213151500_enforce_customer_geofence_on_handoff_proof.sql`. The migration alters/guards the existing proof flow; it does not create the missing `delivery_handoff_proofs` table.
- `private.notify_maaref_courier_assignment()` is referenced/installed by `20261201213056_maaref_message_and_courier_notifications.sql`. This is an exact identifier match in the source migration. Its downstream notification delivery chain must also include `20261201212143_maaref_notification_center_and_delivery_channels.sql`, the later notification dispatch changes, and required pg_net/secret configuration migrations; do not replay the trigger in isolation.

Other dependency/source confirmations:
- `20261206001459_courier_registration_codes_weekly_start_location_and_attendance.sql` creates registration codes, start assignments, attendance, and reminder-log tables, and defines the signup claim routine. It references platform courier profile/presence objects but does not create the ten missing platform foundation tables.
- `20261206003428_courier_multi_zone_group_management.sql` creates `courier_zone_groups`, `courier_operating_zones`, and `courier_zone_group_members`; it defines the initial polygon helper and management RPCs.
- `20261206004138_platform_dispatch_respects_courier_operating_zones.sql` replaces the platform dispatch function with zone-aware selection but does not create the platform delivery assignment/attempt/event foundation.
- `20261206010000_courier_private_handoff_proofs.sql` defines proof submission and access functions but does not create `delivery_handoff_proofs`.
- `20261213151200_protect_submitted_courier_handoff_proof_files.sql` hardens proof-file access but does not create the proof table.
- `20261213151000_secure_restaurant_food_delivery_request.sql` defines the restaurant food-order delivery request RPC path; distinguish this from the live no-op legacy trigger `private.create_delivery_request_for_food_order()`.

Still unresolved after this targeted pass:
1. `private.capture_courier_geo_monitoring()` — no exact source found in the inspected candidates.
2. `private.seed_platform_courier_hours()` — no exact source found in the inspected candidates.
3. `private.disable_free_courier_when_joining_company()` — no exact source found in the inspected candidates.
4. Foundational CREATE TABLE sources for the ten platform courier/platform delivery tables remain absent from the branch source scan.
5. CREATE TABLE source for `courier_monitoring_events` remains unconfirmed.
6. CREATE TABLE source for `delivery_handoff_proofs` remains unconfirmed.

This pass narrows the unresolved trigger-function set from five to three. Negative findings are limited to inspected migration candidates; they are not proof of absence from private/external repositories or unavailable historical artifacts. No production change, migration replay, or manual workflow run was performed.


## Third follow-up: expanded migration-content scan — 2026-12-21

The development branch tree was fetched recursively again and reported 256 SQL migration files with `truncated=false`. Direct file-content checks were then run against the migration candidates in the 2026-12-01 through 2026-12-06 delivery/courier sequence, including the 2026-12-03/04/05/06 candidate set and the 2026-12-01/02 delivery sequence. Checks searched for the exact three unresolved trigger identifiers and authoritative `CREATE TABLE` statements for the 12 unresolved relations.

Result of this expanded pass:
- No exact definition/source match was found in the inspected candidate files for `private.capture_courier_geo_monitoring()`, `private.seed_platform_courier_hours()`, or `private.disable_free_courier_when_joining_company()`.
- No authoritative `CREATE TABLE` statement was found in those inspected candidate files for `courier_monitoring_events`, `delivery_handoff_proofs`, or any of the ten platform courier/platform delivery foundation tables.
- This does not establish global absence: the scan is limited to the candidate migration files directly fetched in this pass, not every SQL file in all branches, private repositories, external artifacts, or the production migration source archive.
- The duplicate migration-version issue and the historical baseline gap remain separate replay blockers; this content scan does not resolve them.

No source SQL was reconstructed from live catalog snapshots. No migration was renamed or created. No database was modified, no production SQL was run, and no workflow was manually dispatched. The recovery/replay decision remains **blocked** until authoritative source history and complete dependency closure are available.


## Fourth follow-up: branch comparison and Git commit provenance — 2026-12-21

Additional source-recovery checks were performed after the expanded migration scan:

- Recursive Git trees for `main`, `architecture/courier-admin-organization`, and `feat/complete-notification-event-coverage` were fetched successfully (`truncated=false`). They contain 220, 219, and 220 SQL migration files respectively. Their courier/delivery migration filename sets include the same later administration, attendance, dispatch-zone, and handoff migrations, but do not expose the missing foundational platform-courier migration filenames.
- Git commit search was run for `courier`, `platform courier`, `free courier`, `platform free courier`, `platform courier profile`, and related SQL/schema terms. It surfaced UI and later administration work, but no commit that supplies the missing foundation DDL.
- Commit `d3c6ad005adda81dc8f6f29733f4155f6153f87f` ("Track platform courier administration migration") adds `20261204061504_admin_courier_management_controls.sql`. Its function `admin_list_all_couriers()` reads `platform_courier_profiles`, `platform_courier_presence`, and `platform_delivery_assignments`; it does not create those tables.
- Commit `d68e8bcd1768a81c476a374c594d334d972c1a34` ("Add Maaref free courier registration and task workspace") changes `courier.html` only in the fetched commit diff; it is not a database foundation migration.
- Commit `6111037175b2fc37268a1784f82e9624ab74db3c` adds admin monitoring/UI integration and likewise does not establish the missing DDL source.

This provides further evidence that the checked repository history does not contain the authoritative platform-courier foundation migration source in the inspected refs. It still does not prove the source is absent from every historical commit, private repository, external artifact, or database backup. The production migration-ledger versions previously identified remain candidates for recovery, but their original SQL bodies have not been recovered.

Decision unchanged: do not synthesize migrations from current production snapshots and do not replay. No production mutation, no `main` update, and no manual workflow dispatch occurred.


## Fourth follow-up: alternate branch and repository-history check — 2026-12-21

The repository branch list currently returns 43 branches. In addition to the development branch, recursive SQL-path inventories were checked on the following branch tips: `main`, `integration/maaref-release`, `release/maaref-launch-2026-12-19`, `qa/maaref-release-validation`, `architecture/courier-admin-organization`, and `feature/maaref-admin-workspaces`. Their trees were complete (`truncated=false`). These branch tips contain later courier hardening migrations, but none exposed the seven missing 2026-12-03 foundational migration filenames or a replacement source path for the 12 unresolved table definitions.

A path-history query for each of the seven exact missing migration filenames returned no commits in this repository. GitHub PR search surfaced PR #21 ("Improve courier background performance"); its only changed file is `courier.html`, and its description explicitly states no database schema changes. It is not a source for the missing database baseline.

The linked GitHub installation search returned only this repository for the Maaref/project search terms; no second connected repository was available to inspect. This is an access-scope result, not proof that no external/private repository or backup exists.

Updated recovery conclusion:
- The missing 2026-12-03 foundation files are not recoverable from the inspected branch tips or their exact-path commit history in this repository.
- No substitute DDL should be inferred from current production snapshots.
- The next safe recovery source must be an authoritative external artifact (for example, the original migration archive, a database backup containing migration source files, or the original repository/branch if access is granted).
- No schema, data, production configuration, or branch other than `feature/maaref-commercial-platform` was modified. No migration replay or manual workflow dispatch occurred.


## Fifth follow-up: pull-request and dated commit-history review — 2026-12-21

A further provenance pass reviewed GitHub pull requests created from 2026-12-02 through 2026-12-05 and searched commit history for courier, platform, free-courier, dispatch, migration, schema, wallet, and payout terms.

Findings:
- The repository pull-request search returned no PRs in the requested date window. This is limited to the connected repository and GitHub search result scope.
- The dated commit search surfaced the free-courier registration/workspace commit `d68e8bcd1768a81c476a374c594d334d972c1a34`. Its fetched diff changes `courier.html` only; it does not contain SQL or table DDL.
- The dated commit search surfaced the work-schedule and wallet UI commits `f897dccb5ef1d5335c25da10094447f2293edd09` and `ebd7938f84735b234b74045f9608ca2ea3d9336e`; their fetched diffs also change `courier.html` only.
- Commit `d3c6ad005adda81dc8f6f29733f4155f6153f87f` adds `20261204061504_admin_courier_management_controls.sql`. The fetched SQL defines administrative listing/status RPCs and grants, but reads the already-existing `platform_courier_profiles`, `platform_courier_presence`, and `platform_delivery_assignments`; it contains no CREATE TABLE for the missing foundation.
- Commit `17bbcf774a5cd050fcbbb38e0bddd1695698b97c` adds a dashboard-report permission migration, and `5623a9022fa8d5ed450dfe38400123af0e6dbfd3` adds a delivery pickup-status/dispatch-guard RPC. Neither supplies the platform-courier foundation tables.
- Search terms targeting the known foundational migration names and concepts did not surface an original commit containing their SQL bodies. Search is not a complete substitute for a full Git object/commit graph export, so this remains a bounded negative finding.

Updated conclusion:
- The additional PR/commit-history review did not recover the authoritative source for the seven foundational 2026-12-03 platform-courier migrations or the 12 unresolved relation definitions.
- The later administrative migration is downstream evidence of dependency on the missing platform tables, not a valid replacement for their creation source.
- Recovery remains blocked. Obtain the original migration archive, the historical commit objects/source branch, or an authorized database backup/artifact containing the original SQL before preparing any replayable baseline.
- No production SQL/DDL/DML, grants, policies, migration replay, main-branch change, or manual workflow dispatch was performed.
