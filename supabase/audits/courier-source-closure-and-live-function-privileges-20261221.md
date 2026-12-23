# Courier source closure and live function privilege verification — 2026-12-21

## Work completed
This follow-up combines targeted migration-source review with read-only PostgreSQL catalog metadata checks. It does not read business rows, invoke application RPCs, execute DDL, change grants, or modify production objects.

## Step 1 — targeted source review
Inspected the delivery handoff, courier dispatch, location-history, zone-management, and hardening migrations, including:
- `20261206010000_courier_private_handoff_proofs.sql`
- `20261201200000_secure_delivery_handoff_details.sql`
- `20261201210000_delivery_courier_dispatch.sql`
- `20261204114500_admin_courier_control_center_tracking.sql`
- `20261206003428_courier_multi_zone_group_management.sql`
- `20261206003810_courier_zone_boundary_tolerance_and_polygon_validation.sql`
- `20261206004030_enforce_courier_group_zones_for_delivery_assignment.sql`
- `20261213151200_protect_submitted_courier_handoff_proof_files.sql`
- `20261213151500_enforce_customer_geofence_on_handoff_proof.sql`
- `20261213152100_require_accurate_gps_at_delivery_proof.sql`

The handoff-proof migrations consume and alter `public.delivery_handoff_proofs`, insert into it, and attach a trigger to it, but the inspected migration source set does not create the table. The initial 20261206010000 migration creates helper/function behavior referencing the table, not its base DDL. This is not a recovered creation source.

The courier geo-monitoring trigger function references `public.courier_monitoring_events`; no CREATE TABLE statement for that relation was found in the targeted source candidates. Existing branch/history sweep and catalog completeness report continue to treat it as unresolved. Do not treat a current live catalog snapshot as original migration history.

## Step 2 — targeted code search
Searched the repository code index for:
- `courier_monitoring_events`
- `delivery_handoff_proofs`
- `CREATE TABLE public.courier_monitoring_events`
- `CREATE TABLE public.delivery_handoff_proofs`

The search returned no indexed results. This is only corroborative: GitHub code search indexing/default-branch coverage can be incomplete and does not replace a complete feature-branch source scan.

## Step 3 — live effective function privilege check (catalog metadata only)
A read-only query of `pg_proc`, `pg_namespace`, `has_function_privilege`, and function ACL metadata checked the 37 platform courier functions. It confirmed:
- The three private trigger/helper functions previously labelled `(default ACL)` have effective EXECUTE=true for `anon`, `authenticated`, and `service_role`:
  - `private.enforce_courier_operating_zone_assignment()`
  - `private.guard_courier_start_attendance_before_availability()`
  - `private.seed_platform_courier_hours()`
- Two other private functions have explicit postgres-only ACLs and no EXECUTE for the three application roles.
- All 32 public courier functions in the checked set have `anon_execute=false`.
- The three service-role-only public functions correctly show `authenticated_execute=false` and `service_role_execute=true`.
- The remaining public functions in the set show authenticated execution as reflected in their explicit ACLs.

## Step 4 — schema usage and default privilege review
Read-only catalog checks found:
- `private` schema USAGE: anon=false, authenticated=true, service_role=true.
- `public` schema USAGE: anon/authenticated/service_role=true.
- Default function ACL entries in `public` for the postgres and supabase_admin owners include EXECUTE for anon and authenticated.
- The three private functions above have no explicit per-function ACL (`proacl IS NULL`), and the effective privilege query confirms the inherited/default EXECUTE rights.

The lack of `private` schema USAGE for anon currently blocks anonymous callers from resolving objects in that schema. However, authenticated callers do have private-schema USAGE and effective EXECUTE on the three trigger functions. They are trigger-returning functions and cannot normally be invoked as ordinary SQL functions, but their grants are still broader than a least-privilege trigger-only posture. Do not change grants without reviewing ownership/default privileges and all trigger dependencies.

## Step 5 — decision and required remediation path
This is a concrete security finding, not just an unknown: three SECURITY DEFINER private trigger functions are executable by authenticated users due to default privileges, even though they are intended for trigger execution. The next safe change should be prepared as a reviewed migration that explicitly revokes EXECUTE from PUBLIC, anon, and authenticated for those exact trigger functions, while retaining the necessary trigger operation (trigger invocation itself does not require callers to have EXECUTE as an application role). Before applying anything, verify function owners, trigger attachment, and whether any other database routine legitimately calls them directly.

The two table-creation sources remain unresolved:
- `public.courier_monitoring_events`
- `public.delivery_handoff_proofs`

Do not fabricate DDL from a catalog snapshot or apply a reconstruction migration until a complete approved schema-recovery plan captures types, constraints, indexes, RLS, policies, grants, ownership, triggers, and transitive dependencies.

## Operational status
- Production: catalog metadata only; no rows or application RPCs accessed; no changes.
- UI: no owner-console wiring or operational UI test performed.
- Local replay: not run; historical baseline blockers remain.
- Branch: report only; `main` unchanged; no manual workflow dispatch.

**Conclusion: do not connect courier/admin write controls yet.** The live ACL check found a concrete least-privilege issue that must be remediated in a reviewed isolated migration before role-based runtime testing.
