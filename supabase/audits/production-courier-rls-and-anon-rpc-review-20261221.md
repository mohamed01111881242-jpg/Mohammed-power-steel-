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
