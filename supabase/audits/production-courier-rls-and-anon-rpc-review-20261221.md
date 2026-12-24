# Production catalog review — courier RLS and anonymous RPC surface

Date: 2026-12-21

Scope: read-only catalog inspection of Supabase project `llkxjglbxxsrhagjfhqx`. No table data was read or changed. No DDL, DML, grants, policies, RPCs, secrets, or production settings were modified.

## Executive result

This is a static catalog review, not an authorization test under real `anon` / `authenticated` sessions. It is not approval to connect owner-console CRUD.

## Courier platform tables

All ten inspected relations have RLS enabled. None has FORCE ROW LEVEL SECURITY enabled.

| Table | Policies found | Observed policy |
|---|---:|---|
| platform_courier_profiles | 1 | authenticated self SELECT |
| platform_courier_presence | 1 | authenticated self SELECT |
| platform_courier_response_metrics | 0 | none |
| platform_courier_operating_hours | 1 | authenticated self SELECT |
| platform_courier_leave_requests | 1 | authenticated self SELECT |
| platform_courier_wallet_ledger | 1 | authenticated self SELECT |
| platform_courier_payout_requests | 1 | authenticated self SELECT |
| platform_delivery_assignments | 1 | authenticated SELECT gated by delivery.read |
| platform_delivery_dispatch_attempts | 0 | none |
| platform_delivery_events | 0 | none |

The policy-less tables do not currently show direct table grants to `anon` or `authenticated`; inspected direct table grants were limited to `service_role`. The three policy-less tables therefore remain restricted by the observed privilege surface, but require a complete effective-privilege and RPC dependency review before any change.

Column-level grants observed:
- `authenticated`: SELECT on limited columns of profiles, presence, operating_hours, leave_requests, wallet_ledger, and payout_requests.
- `authenticated`: no column grants appeared for response_metrics or the three platform_delivery_* relations.
- `service_role`: operational column privileges across the inspected tables.
- `anon`: no column grants appeared for these ten tables.

Important: `FORCE ROW LEVEL SECURITY = false` means table owners can bypass RLS. This is not itself proof of an exposed endpoint; owner/service execution paths and SECURITY DEFINER functions must be reviewed separately.

## Four SECURITY DEFINER functions with anon EXECUTE

Catalog ACLs show `anon` EXECUTE on:
1. `public.admin_list_notification_batches()`
2. `public.admin_search_notification_recipients(text)`
3. `public.admin_send_platform_notification(...)`
4. `public.commercial_public_tenant_storefront(text,text)`

The first three function bodies explicitly call `private.has_platform_permission('reports.read')` and raise an authorization exception if it returns false. The helper is SECURITY DEFINER with an empty search_path and checks either the platform-admin predicate or an active staff row matching `auth.uid()` with the requested permission. The admin predicate also requires the configured admin email claim and a matching platform-admin row.

The storefront RPC is a separate public-facing path: it requires exactly one slug or host, requires an active tenant and public-enabled branding, requires verified custom domain for host lookups, and checks active product/license entitlements before returning listed restaurant/menu data. Its anon EXECUTE grant appears consistent with a public storefront use case, subject to validation of the returned fields and host/slug routing.

These findings do **not** prove anonymous access to admin data: function ACLs show callability, while the inspected function bodies show permission checks. However, no live impersonated-role invocation or negative authorization test was performed. Do not remove grants or alter functions on production based only on this static review.

## Permission helper

- `private.has_platform_permission(text)`: SECURITY DEFINER, owner postgres, empty search_path; checks `private.is_platform_admin()` or active `platform_admin_staff` membership with the requested permission.
- `private.is_platform_admin()`: SECURITY DEFINER, owner postgres, empty search_path; checks the configured admin email claim and a matching `platform_admins.user_id`.
- `public.admin_check_platform_permission(text)`: SECURITY INVOKER wrapper, empty search_path; delegates to the private helper.

The helper's owner, ACLs, dependent table policies, and execution context still need a complete authorization test in an isolated environment.

## Triggers observed on courier relations

Triggers include admin-change audit triggers on profiles, leave requests, payout requests, and wallet ledger; presence location/geo-monitoring and attendance guards; profile hours seeding; and operating-zone enforcement on platform delivery assignments. Trigger function definitions and all transitive dependencies must be captured in the eventual replay baseline.

## Required next steps — fail closed

1. Recover authoritative CREATE TABLE / ALTER / constraint / index / trigger / function sources for all ten platform courier relations; do not reconstruct DDL from partial catalog snapshots.
2. Inventory every RPC and trigger function that reads or writes the three policy-less relations and confirm its EXECUTE ACL, SECURITY mode, owner, search_path, and authorization predicate.
3. In a disposable local/free isolated database, test anon, ordinary authenticated, courier-self, unrelated courier, staff without permission, staff with read permission, and platform-admin cases. Include negative tests for cross-courier reads and attempts to mutate protected columns.
4. Only after the isolated tests pass, prepare least-privilege policy/grant changes on the development branch. No production changes are authorized by this report.
5. Keep owner-console data access read-only until the isolation tests and migration baseline are complete.

## Explicit limitations

- No production data rows were queried.
- No `SET ROLE` or authenticated-session impersonation test was run.
- No production grants, RLS policies, functions, triggers, or schema were changed.
- This report is not a full schema export and is not replay-ready.


## Follow-up: RPC dependency review for policy-less relations

A source-text inventory of database functions referencing `platform_courier_response_metrics`, `platform_delivery_dispatch_attempts`, or `platform_delivery_events` found these relevant execution paths:

- `private.dispatch_ready_restaurant_food_order(uuid)`: SECURITY DEFINER, empty search_path, EXECUTE ACL observed only for postgres. It writes response metrics, dispatch attempts, and delivery events as part of restaurant-ready dispatch.
- `public.dispatch_next_platform_courier(uuid)`: SECURITY DEFINER, empty search_path, EXECUTE ACL observed only for postgres and service_role. It manages free-courier dispatch attempts/events.
- `public.process_platform_free_courier_dispatches()`: SECURITY DEFINER, empty search_path, EXECUTE ACL observed only for postgres and service_role; body also checks service_role/current database owner context.
- `public.respond_to_platform_delivery_offer(uuid,text)`: SECURITY DEFINER, empty search_path, callable by authenticated; body requires auth.uid(), verifies assignment belongs to the caller, validates offer state/expiry, then updates attempts, metrics, assignment and event records.
- `public.confirm_platform_delivery_pickup_location(uuid,...)`: SECURITY DEFINER, empty search_path, callable by authenticated; body requires login, validates GPS bounds/accuracy, verifies assignment ownership and expected status, and checks proximity before recording pickup.
- `public.update_platform_delivery_status(uuid,text)`: SECURITY DEFINER, search_path is `public, auth, private, pg_temp`; body requires login, verifies assignment ownership and transition order, blocks direct picked-up transition, and requires handoff proof before delivered. Because this function does not use an empty search_path, it needs an explicit hardening review even though its table references are schema-qualified in the inspected body.
- `public.submit_delivery_handoff_proof(...)`: SECURITY DEFINER, search_path is `public, auth, private, extensions, storage, pg_temp`; body requires login, verifies assigned courier identity and assignment state, validates proof photo path/bucket, confirmation-code hash, signature and GPS, then records delivery proof/event. This non-empty search_path is also a hardening review item.
- `public.admin_list_delivery_operations()` and `public.admin_list_platform_delivery_assignments()`: SECURITY DEFINER, callable by authenticated; both check the relevant `delivery.read` permission before returning operational data.
- `public.list_my_platform_delivery_tasks()`: SECURITY DEFINER, callable by authenticated; inspected query filters assignments and dispatch attempts by `auth.uid()`.

### Interpretation

The three policy-less relations are not directly granted to authenticated users at table level in the inspected catalog. They are accessed through SECURITY DEFINER routines, several of which enforce caller identity or platform permissions. This is a plausible intentional service/RPC access pattern, not proof of a vulnerability.

Two routines have non-empty search_path settings and should be reviewed before owner-console integration:
1. `public.update_platform_delivery_status`
2. `public.submit_delivery_handoff_proof`

The source-text inventory is not a complete dependency graph: dynamic SQL, indirect helper calls, triggers, and extension behavior may add dependencies. It also does not prove runtime behavior under actual JWT roles. Isolated negative tests remain mandatory.


## Follow-up: live schema inventory, trigger chain, and migration-source reconciliation

### Catalog inventory recovered

A second read-only catalog pass recovered the live column names/types/defaults, primary and foreign keys, check constraints, indexes, RLS flags, triggers, and trigger-function definitions for the ten platform-courier relations. This is a catalog snapshot only; it is not a canonical replay script and does not preserve all object creation ordering or external dependencies.

All ten relations are ordinary tables owned by the production catalog's table owner context; RLS is enabled and FORCE RLS is false on each.

### Trigger chain observed

The following user-defined triggers were found on the ten relations:

- `platform_courier_profiles`: `audit_courier_admin_change` → `private.audit_courier_admin_table_change()`; `seed_platform_courier_hours` → hours seeding helper.
- `platform_courier_presence`: `capture_free_courier_location_history` → `public.capture_admin_courier_location_history()`; `trg_capture_platform_courier_geo_monitoring` → `private.capture_courier_geo_monitoring()`; `trg_guard_platform_start_attendance` → `private.guard_courier_start_attendance_before_availability()`.
- `platform_courier_leave_requests`: `audit_courier_admin_change` → `private.audit_courier_admin_table_change()`.
- `platform_courier_payout_requests`: `audit_courier_admin_change` → `private.audit_courier_admin_table_change()`.
- `platform_courier_wallet_ledger`: `audit_courier_admin_change` → `private.audit_courier_admin_table_change()`.
- `platform_delivery_assignments`: operating-zone enforcement trigger → zone guard helper.

The inspected trigger helpers are SECURITY DEFINER and use an empty search_path. The audit trigger helper writes to `public.platform_admin_audit_log`; the geo-monitoring helper reads/writes `public.courier_monitoring_events`, zone-group membership, and operating-zone tables; the attendance guard reads `public.courier_start_assignments` and `public.courier_start_attendance`. These are additional required baseline dependencies. The location-history trigger writes to `public.admin_courier_location_history`.

### Critical repository-vs-production migration mismatch

The live Supabase migration ledger contains the platform free-courier foundation sequence, including:
- `20261203232105` — `platform_free_courier_dispatch`
- `20261203232125` — `platform_courier_profile_and_task_rpcs`
- `20261203232135` — `prevent_company_and_platform_courier_overlap`
- `20261203232239` — `secure_platform_courier_data_and_route`
- `20261203232455` — `prioritize_company_fallback_before_free_courier`
- `20261203232612` — `free_courier_hours_and_leave_controls`
- `20261203232745` — `free_courier_wallet_and_payouts`
- followed by further dispatch, shift, wallet, and courier lifecycle migrations.

However, a recursive Git tree inspection of `feature/maaref-commercial-platform` found only seven files under `supabase/migrations/20261203*`, none of which is the platform free-courier foundation sequence above. No file path in the branch tree matched `platform_courier`, `platform_delivery`, or `free_courier` as a creation migration; the matching paths were audits and later hardening migrations only.

This confirms the source-origin gap is not merely an incomplete local grep: the applied production migration ledger and the development branch's migration directory do not contain a matching recoverable source history for the platform-courier foundation. The catalog can describe the live objects, but it cannot safely recreate their original DDL, grants, policies, trigger order, and function dependencies.

### Decision: replay remains blocked

Do not manufacture a baseline from catalog metadata, and do not enable Supabase migrations or change the preflight guard. The correct next requirement is to recover the authoritative original migration files from the environment/repository that applied the production ledger, or obtain a complete schema-only dump from an authorized source that includes all relevant schemas, functions, triggers, policies, grants, and extensions.

Until that source is recovered:
- no isolated database replay can be certified;
- no authenticated/anon impersonation tests can be considered meaningful against an incomplete schema;
- no owner-console write integration is approved;
- production remains unchanged.

### Test plan once authoritative source is recovered

Run in a disposable local/free environment only, with synthetic identities and no production rows:
1. Replay bootstrap and migrations in exact applied order; stop on the first error.
2. Verify schema object counts and compare table/column/constraint/index/trigger/function signatures with the catalog snapshot.
3. Test roles: anon, ordinary authenticated, courier-self, unrelated courier, staff lacking permission, staff with read permission, staff with manage permission, platform admin, and service_role.
4. Test denied paths: cross-courier reads, direct writes to profile review/location/financial columns, expired or foreign courier offer decisions, invalid status transitions, pickup outside geofence, and handoff without valid code/proof.
5. Test permitted paths: self-only reads, assigned-courier offer decisions, permission-scoped admin reads, and explicitly authorized admin operations.
6. Capture SQLSTATE and expected/actual outcomes; any unexpected success blocks integration.


## Follow-up: authoritative production ledger vs every recoverable repository source checked

On 2026-12-21, the production migration ledger was queried directly (read-only) for all `20261203*` entries and all names containing platform/free courier. It returned the full 2026-12-03 platform-courier foundation block, including these key entries:

| Version | Applied migration name |
|---|---|
| 20261203232105 | add_platform_free_courier_dispatch |
| 20261203232125 | platform_courier_profile_and_task_rpcs |
| 20261203232135 | prevent_company_and_platform_courier_overlap |
| 20261203232239 | secure_platform_courier_data_and_route |
| 20261203232455 | prioritize_company_fallback_before_free_courier |
| 20261203232612 | free_courier_hours_and_leave_controls |
| 20261203232641 | include_free_courier_leave_in_shift_eligibility |
| 20261203232649 | allow_free_courier_active_task_after_shift |
| 20261203232728 | prevent_simultaneous_company_and_free_courier |
| 20261203232745 | free_courier_wallet_and_payouts |
| 20261203232908 | limit_free_courier_pending_offers |
| 20261203232914 | keep_location_for_pending_free_offer |
| 20261203232950 | admin_monitor_free_courier_assignments |
| 20261203233020 | count_offered_free_courier_tasks_in_admin |
| 20261203233053 | require_complete_parcel_route_before_free_dispatch |
| 20261203233143 | exclude_pending_entries_from_available_wallet_balance |
| 20261203233207 | require_approved_free_courier_for_shift |
| 20261203233231 | serialize_free_courier_payout_requests |
| 20261203233317 | allow_active_task_tracking_during_suspension |
| 20261203233408 | complete_request_after_free_courier_delivery |
| 20261203233423 | protect_accepted_free_courier_assignment |
| 20261203233444 | isolate_free_dispatch_lane_from_company_offers |
| 20261203233452 | advance_expired_free_courier_offers |
| 20261203233518 | sync_parcel_destination_city_for_free_courier_matching |

Later applied hardening entries include:
- 20261206002028 allow_platform_admin_company_courier_invite_codes
- 20261206004138 platform_dispatch_respects_courier_operating_zones
- 20261206135450 harden_platform_admin_and_temp_courier_rpc_search_paths
- 20261213114041 secure_platform_courier_profile_self_read_invoker
- 20261213114312 make_my_platform_courier_hours_invoker
- 20261213114449 make_platform_courier_leave_requests_invoker
- 20261213114620 make_my_platform_courier_payouts_invoker
- 20261213114633 make_my_platform_courier_wallet_entries_invoker
- 20261213173201 fix_platform_courier_dispatch_acceptance_sequence
- 20261214224709 free_courier_first_sequential_dispatch_and_response_score
- 20261214224753 enforce_free_courier_priority_before_company_acceptance

### Recovery search completed

The repository's recursive Git trees were checked for the development branch, `main`, release branch, QA branch, admin-workspaces branch, and architecture/courier-admin-organization branch. None contains the original 2026-12-03 foundation migration files. The branches that contain courier migrations contain only later hardening/fix migrations.

GitHub code search for the exact applied migration names returned no source-file matches. GitHub commit-history queries for the expected migration file paths also returned no commits, so the original SQL files are not recoverable from the checked repository history under those paths.

One integration branch tree request could not be validated because the supplied branch reference did not resolve to a commit SHA; this does not change the finding for the successfully checked refs.

### What this establishes

The applied migration ledger is authoritative evidence that these migrations were applied in production. It is not a substitute for the SQL bodies. The original DDL cannot be reconstructed safely from migration names, live table metadata, or later patch migrations.

### Recovery route — no paid branch, no production changes

The remaining safe route is to obtain an authorized schema-only export or original migration bundle from the source environment/CI artifact that applied these migrations. It must include at least:
- table and sequence definitions;
- all constraints, indexes, generated/default expressions;
- functions and procedures, including private schema helpers;
- triggers and trigger functions;
- RLS policies, table/column grants, function EXECUTE ACLs;
- required extensions and dependent schemas;
- exact migration ordering and any non-transactional steps.

A TypeScript type generation or table catalog listing is not an adequate substitute for this SQL source bundle.

No paid Supabase branch was created. No schema export was run against server-side files, no production DDL/DML was executed, and no database settings were changed.


## Follow-up: deeper recovery from the live PostgreSQL catalogs (read-only)

The earlier conclusion that no original dump file was found remains correct, but a useful recovery source is available directly through the connected read-only Supabase SQL interface. I queried PostgreSQL catalogs and preserved the current live definitions as two audit snapshots on the development branch:

1. `supabase/audits/platform-courier-live-catalog-snapshot-20261221.sql`
   - Commit: `bc8bc45241fd8cfd783f132613c8dfe04a1ee316`
   - Contains current DDL for all ten platform-courier/platform-delivery tables: 10 CREATE TABLE statements, 50 constraints, 6 non-constraint indexes, RLS enablement on all ten, the 7 current policies, authenticated column-level SELECT grants on six tables, and service_role table grants.
   - This is a catalog-derived current-state snapshot, not the original migration history and not standalone replay-ready.

2. `supabase/audits/platform-courier-live-function-trigger-snapshot-20261221.sql`
   - Commit: `c27050fc27100eb9410759f6bdb73e394313e16`
   - Contains 37 current function definitions and 9 current trigger definitions for the ten tables. Function owner, raw catalog ACL, and function settings are recorded as comments.
   - This is also a current-state snapshot, not a replay-ready migration. It does not yet translate ACL comments into verified GRANT/REVOKE statements.

### Validation performed on the saved artifacts

Both files were fetched back from the development branch after creation. Verified counts:
- Table snapshot: 10 CREATE TABLE, 50 constraints, 6 secondary indexes, 7 policies.
- Function/trigger snapshot: 37 distinct function definitions and 9 triggers.
- The SQL snapshot contains no application row data.

### Important correction to the recovery strategy

We no longer need to stop at “provide a dump file.” We can recover a substantial portion of the missing current-state schema from live catalogs using SELECT-only queries, without modifying production or requiring a paid Supabase branch.

However, these snapshots are not yet sufficient to replay the courier subsystem safely. Remaining work before creating a recovery migration:
- reconstruct exact function EXECUTE ACLs from catalog ACL entries (not just comments);
- verify dependency closure for every function and trigger, including referenced tables and private helpers;
- capture relevant views, extensions, sequences, and dependent objects;
- compare the catalog snapshot against all existing migration definitions and production migration versions;
- create a new consolidated recovery migration only after dependency order and current-vs-historical semantics are reviewed;
- run the local disposable replay and negative RLS/ACL tests before enabling owner-console writes.

No production DDL/DML was run. All Supabase queries in this follow-up were SELECT-only. No manual workflow was dispatched or rerun, no paid branch was created, and no merge to main occurred.


### Exhaustive path-name scan across repository branches

A second recursive-tree scan checked every repository branch returned by GitHub's branch listing (41 branches) and searched the entire tree, not just `supabase/migrations`, for paths containing platform-courier, courier-platform, free-courier, or platform-dispatch identifiers. The only pre-existing matching paths were the later hardening migrations already listed above; no hidden copy of the missing 2026-12-03 foundation SQL was found elsewhere in those branch trees. The current development branch additionally contains the two newly created live-catalog snapshots.

This confirms that the exact original source files are not present under alternate matching paths in any of the 41 enumerated branch trees. It does not prove that no private external CI artifact or inaccessible repository exists.

## Follow-up: exact private-function EXECUTE ACL and trigger reachability review

A read-only PostgreSQL catalog query expanded function ACLs with `aclexplode`, checked effective schema USAGE, and joined trigger functions to their live trigger bindings.

### Scope and counts

The name-based courier/delivery/dispatch/attendance/audit function scan returned 176 distinct functions, of which 155 are SECURITY DEFINER. This broad inventory is intentionally wider than the 37-function platform-courier snapshot; it should not be mistaken for a count of only the ten platform-courier table dependencies.

Across that broad inventory, 10 functions inherit or hold PUBLIC EXECUTE:
- 9 are in schema `private` and return `trigger`;
- 1 is `private.point_in_courier_polygon(double precision,double precision,jsonb)`, an ordinary boolean helper.

The live schema privilege check returned:
- `anon`: no USAGE on `private`;
- `authenticated`: USAGE on `private`;
- `service_role`: USAGE on `private`.

Consequently, the PUBLIC EXECUTE ACLs do not by themselves make these private-schema routines callable by anon through normal schema-qualified access, because anon lacks schema USAGE. Authenticated users do have private-schema USAGE, so the inherited PUBLIC EXECUTE entries are effective for authenticated on the helper and on trigger-function signatures. PostgreSQL trigger-returning functions cannot be invoked as ordinary RPC functions; they are executed through their attached triggers. This is an ACL least-privilege cleanup item, not proof of an exploitable endpoint.

### The 9 trigger functions with PUBLIC EXECUTE

Catalog joins confirmed live enabled triggers for:
- `private.award_completed_courier_campaigns()` on `public.delivery_courier_assignments`;
- `private.claim_courier_registration_code_on_signup()` on `auth.users`;
- `private.disable_free_courier_when_joining_company()` on `public.memberships`;
- `private.enforce_courier_operating_zone_assignment()` on both company and platform delivery assignment tables;
- `private.enforce_handoff_proof_customer_geofence()` on `public.delivery_handoff_proofs`;
- `private.guard_courier_start_attendance_before_availability()` on company and platform courier presence;
- `private.pause_courier_until_start_checkin()` on `public.courier_start_assignments`;
- `private.seed_delivery_courier_operating_hours()` on `public.memberships`;
- `private.seed_platform_courier_hours()` on `public.platform_courier_profiles`.

All nine are SECURITY DEFINER with an empty search_path. The tenth PUBLIC-executable function, `private.point_in_courier_polygon(...)`, is SECURITY INVOKER, immutable, and has an empty search_path; its body performs geometric calculations over supplied JSON coordinates.

### Decision and remediation boundary

Do not change production ACLs based on this review alone. Before any isolated recovery migration is authored:
1. Compare these exact ACLs with the source migration history when recovered, to determine whether PUBLIC EXECUTE is accidental or intentional.
2. In a disposable local database, test whether ordinary authenticated clients can call the boolean helper and confirm trigger functions reject direct invocation with PostgreSQL's expected trigger-only error.
3. Review each trigger's owning table privileges and write policies; trigger execution is controlled by table operations and trigger binding, not by direct RPC invocation.
4. If the source intent confirms these functions should be trigger-only, prepare explicit `REVOKE EXECUTE ... FROM PUBLIC, anon, authenticated` statements in the isolated recovery candidate, while preserving owner/service execution and required trigger behavior. Do not apply them to production from this report.

### Limitations

This pass used SELECT-only catalog queries. No function ACL, schema privilege, trigger, policy, or table was changed. It did not impersonate authenticated sessions, invoke any RPC, or prove runtime authorization. The function-name scan is a targeted inventory heuristic and not a complete dependency graph; PL/pgSQL bodies, indirect calls, dynamic SQL, and extension dependencies still require closure review.


## Follow-up: 37-function direct dependency closure inventory

A read-only source-text scan matched all 37 function names in the saved live function snapshot to live `pg_proc` entries (37/37). Their schema-qualified bodies reference 30 distinct public relations, 11 schema-qualified helper/function names, Supabase Auth (`auth.uid()`, `auth.users`), Storage (`storage.objects`), and `extensions.digest`.

A separate dependency report records the full 30-relation inventory and source mapping:
- `supabase/audits/platform-courier-function-dependency-closure-20261221.md`
- Commit: `72c9518792e96d5d26c973729c7b788709d248e6`
- Verified fetched artifact SHA: `9ae302786d832e7103bd34dc00c8e5b365ef20a1`

### Source mappings confirmed

The candidate migration source scan confirmed table creation for:
- company courier assignments: `20261201210000_delivery_courier_dispatch.sql`;
- route details: `20261202010000_delivery_routes_and_km_pricing.sql`;
- handoff details: `20261201200000_secure_delivery_handoff_details.sql`;
- finance ledger: `20261201270000_delivery_finance_ledger_review.sql`;
- restaurant external dispatch: `20261202060000_restaurant_external_delivery_dispatch.sql`;
- courier zones and zone membership: `20261206003428_courier_multi_zone_group_management.sql`;
- start assignments and attendance: `20261206001459_courier_registration_codes_weekly_start_location_and_attendance.sql`;
- company ledger and pickup locations: `20261201220000_courier_dispatch_accountability.sql`;
- platform admin audit log: `20261203010000_admin_organization_moderation_and_audit.sql`;
- courier shift requests: `20261206040000_courier_shift_requests.sql`.

### Remaining source gaps

- The ten platform-courier/platform-delivery tables still lack their original creation migration source in the checked branch set; only current live catalog snapshots exist.
- The targeted candidate source scan did not find CREATE TABLE sources for `courier_monitoring_events` or `delivery_handoff_proofs`.
- These objects must not be recreated from partial snapshots or inferred from later hardening migrations.

### Decision

The dependency closure is materially improved but remains incomplete. No consolidated recovery migration is authorized yet. The scanner is based on schema-qualified source text and is not a complete dependency graph: dynamic SQL, unqualified names, overload resolution, trigger side effects, and extension internals still need review.

No production objects or permissions were changed; the Supabase queries were SELECT-only. No paid branch, manual workflow, or merge to `main` was used.
