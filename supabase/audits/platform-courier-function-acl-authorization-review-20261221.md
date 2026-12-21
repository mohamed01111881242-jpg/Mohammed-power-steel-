# Platform courier function ACL and authorization static review — 2026-12-21

## Scope
Static review of the 37 function definitions in `supabase/audits/platform-courier-live-function-trigger-snapshot-20261221.sql`, using the saved catalog ACL annotations and function bodies. This is a source/snapshot review only. No live function calls, role impersonation, SQL execution, data reads, or production changes were performed.

## ACL inventory (37 functions)
- 29 functions have an explicit catalog ACL entry containing `authenticated=X`.
- 3 public functions are explicitly service-role-only in the saved ACL:
  - `public.dispatch_next_platform_courier(uuid)`
  - `public.list_platform_delivery_fees()`
  - `public.process_platform_free_courier_dispatches()`
- 2 private trigger functions have explicit postgres-only ACL entries:
  - `private.audit_courier_admin_table_change()`
  - `private.capture_courier_geo_monitoring()`
- 3 private trigger functions are annotated `(default ACL)`; the saved snapshot does not expose their effective role grants. They must not be classified as postgres-only until default privileges and effective ACLs are verified:
  - `private.enforce_courier_operating_zone_assignment()`
  - `private.guard_courier_start_attendance_before_availability()`
  - `private.seed_platform_courier_hours()`
- No function in the saved 37-function snapshot has an explicit `anon=X` ACL entry.
- 32 functions include `service_role=X` (the 29 authenticated functions plus the 3 service-role-only functions).

These are catalog snapshot annotations, not a substitute for effective privilege checks under the actual roles. The three default-ACL entries remain unresolved.

## Execution mode and search_path observations
- 31/37 functions are marked SECURITY DEFINER; 6 are SECURITY INVOKER.
- 36 functions show an empty search_path setting.
- `public.update_platform_delivery_status(uuid,text)` is SECURITY DEFINER but its saved setting is `search_path=public, auth, private, pg_temp`. This is a hardening review item. Do not change it from this report alone; first inspect the authoritative migration and confirm schema CREATE privileges and every unqualified reference.
- The five private functions are trigger/helper routines, not browser-facing APIs. Their effective EXECUTE grants must be verified before any local replay or UI wiring.

## Authorization indicators in the 37 bodies
- The administrative RPC group visibly calls `public.admin_check_platform_permission(...)` before privileged courier/finance operations, including admin courier lists/reviews, wallet posting, dispatch override, and fee review/listing.
- The self-service courier RPC group generally obtains identity from `auth.uid()` and uses caller-owned courier profile, assignment, wallet, leave, payout, or hours records. The static scan detected identity checks, but does not prove every predicate is correct or that cross-tenant edge cases are blocked.
- The service-role-only dispatch/worker routines are not intended for direct browser invocation.
- Function-to-function references include private notification, dispatch, schedule, and polygon helpers. Their overload resolution and transitive privileges still need review.

## Remaining blockers
1. Recover authoritative original DDL/migration history for the ten `platform_courier_*` / `platform_delivery_*` tables; the catalog snapshot is not a migration.
2. Recover authoritative CREATE TABLE sources for `courier_monitoring_events` and `delivery_handoff_proofs`; both are present in the live catalog but their creation sources were not found in the checked migration candidates.
3. Resolve effective ACLs for the three `(default ACL)` private functions and inspect default privileges by owner/schema.
4. Review the non-empty search_path SECURITY DEFINER function and every SECURITY DEFINER body/trigger dependency.
5. Complete a disposable local replay baseline, then test anon, authenticated non-owner, platform owner, and service_role permissions without production data.

## Decision
**Not ready for replay or owner-console write integration.** The saved ACL inventory is useful: no explicit anon EXECUTE grants were seen, and admin routines visibly contain permission-check calls. However, 29 authenticated EXECUTE grants, 3 unresolved default ACLs, SECURITY DEFINER helpers, a non-empty search_path exception, missing authoritative table migrations, and untested role behavior mean this is not sufficient evidence to connect write controls or claim the courier subsystem is operational.

No production objects, grants, policies, migrations, data, or settings were changed. No workflow was manually dispatched, and `main` was not modified.
