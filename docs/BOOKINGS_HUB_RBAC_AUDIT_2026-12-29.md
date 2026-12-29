# Bookings Hub RBAC Audit — 2026-12-29

## Scope
Review the unified bookings customer entry page, the read-only bookings administration dashboard, and the adjacent bus administration endpoints for privilege boundaries between platform owner, delegated platform staff, support agents, drivers, and customers.

## Findings

### 1. Customer bookings hub
- `bookings.html` is a navigation surface only.
- It links to the existing bus and temporary-courier flows.
- Sports facilities are explicitly marked as under development; future medical, education, hall, vehicle-service, home-service, and workspace sections are disabled.
- No booking creation, cancellation, pricing, or settlement mutation is performed by this page.

### 2. Unified bookings admin page
- `bookings-admin.html` gates dashboard rendering behind Supabase sign-in and session restoration.
- It calls `admin_list_temp_courier_bookings()` for the temporary-courier summary.
- Bus summary reads are gated by `admin_check_platform_permission('transport.read')`; the page does not expose mutation controls for bookings, fares, or settlements.
- Live catalog inspection confirms `admin_list_temp_courier_bookings()` is `SECURITY DEFINER`, `search_path=''`, executable by `authenticated`, and currently checks only `auth.uid() IS NOT NULL` plus an exact JWT email match. It does **not** call `private.is_platform_admin()`. The latter additionally checks membership in `public.platform_admins`. This is a legacy identity guard that should be normalized to the helper in a reviewed migration; no production change was applied. The RPC returns requester/courier IDs and accepted amounts, so its guard remains a security-sensitive review item.

### 3. Bus administration boundary
- The bus admin UI checks `transport.read` and `transport.manage` before showing management controls.
- Reviewed database functions `bus_admin_list_drivers()`, `bus_admin_set_driver_status()`, `bus_admin_list_fare_rules()`, `bus_admin_upsert_fare_rule()`, `bus_admin_list_cases()`, and `bus_admin_update_case()` enforce `private.is_platform_admin()` inside the database function.
- Bus support administration functions `admin_list_bus_support_threads()` and `admin_reply_bus_support_thread()` also enforce `private.is_platform_admin()`.
- Live RLS also includes `bus_staff_read_drivers`, `bus_staff_read_bookings`, and `bus_staff_read_cases`, each gated by `admin_check_platform_permission('transport.read')`; support-ticket permission alone does not satisfy this predicate. Participant/owner policies remain in place. A hardening migration revokes direct browser-role writes (including TRUNCATE) on public `bus_*` tables.
- Consequence: delegated staff may see a read/manage affordance in the UI if granted transport permissions, but the reviewed owner-only RPCs still reject them. This is fail-closed, not a privilege escalation; delegated bus administration is not yet consistently implemented.

### 4. Support-agent isolation
- The support-agent policy adopted in PR #79 grants ordinary agents only assigned-ticket reads and public replies; internal notes, state changes, transfer, release, escalation, and closure remain supervisor/owner-only.
- The reviewed bus administration endpoints do not authorize based on `support.read`; they require the platform-owner predicate.
- The reviewed bus booking table policy does not grant access to support agents merely because they can read support tickets.
- The reviewed platform staff permission allow-list does not include transport permissions in the migration inspected; this prevents ordinary support permissions from becoming bus-admin access.

## Unresolved verification gates
1. Run the newly added disposable PostgreSQL owner-guard workflow. It tests both denial of an email-only spoofed identity and successful access for an owner UID registered in `platform_admins`.
2. Live catalog inspection confirms the bus wallet/rewards RPCs are `SECURITY DEFINER`, `search_path=''`, and gate reads/writes with `transport.read` / `transport.manage`. This is separate from support permissions. Keep financial controls out of any generic support role and test a `finance.read`-only staff account against these RPCs.
3. Compare candidate migrations and the complete live function/table ACL catalog; repository migrations alone do not prove production state.
4. Run isolated SQL negative tests for support agent, delegated staff with unrelated permissions (including `finance.read`), customer, driver, and platform owner. No production accounts or records should be modified for these tests.
5. Run a real browser acceptance test against a disposable/staging environment. No staging environment or test accounts were available in this review.

## Safety decision
No production migrations, account changes, data writes, PR merges, or deployment actions were performed. The current evidence supports a fail-closed posture for the reviewed bus admin RPCs, but does not justify declaring the full bookings authorization audit complete until the owner-guard workflow passes and the remaining role-matrix/browser acceptance tests pass.


## Candidate fix and test (2026-12-29)
- Added `supabase/migrations/20261229133000_harden_temp_courier_admin_list_owner_guard.sql` to use the canonical `private.is_platform_admin()` check.
- Added `supabase/tests/temp-courier-admin-owner-guard.sql` and `.github/workflows/temp-courier-admin-owner-guard.yml` for disposable PostgreSQL negative/positive coverage.
- The corrected disposable test passed in workflow run [52423873586](https://github.com/mohamed01111881242-jpg/Mohammed-power-steel-/actions/runs/52423873586) on commit `03af74a5b7daf7c148bf17525d0c61f9aa26811a`: the email-only spoof was denied and the registered platform owner was allowed. An earlier run failed only because the test file initially contained doubled psql directive backslashes; that test formatting was corrected and the subsequent run passed.
- Candidate migration is on the PR branch only; it has not been applied to production.

## Live Supabase security advisor snapshot
- The project security advisor reported 73 informational `RLS enabled without policies` findings (these tables are deny-by-default for API roles, but each should be reviewed for intended access); one anonymous-executable `SECURITY DEFINER` public storefront RPC; and leaked-password protection disabled.
- The advisor also listed numerous authenticated-executable `SECURITY DEFINER` RPCs. That warning alone is not proof of a vulnerability; each function needs a body-level authorization review. This bookings audit reviewed only the named booking/bus/support functions above, not every application RPC.
- No global advisor remediation was applied as part of this bookings/support scope.


## Extended live SECURITY DEFINER catalog snapshot (read-only, 2026-12-29)
- Queried the live catalog for `public` and `private` SECURITY DEFINER functions. Every returned function had an explicit `search_path` setting; no SECURITY DEFINER function was found with an unset search path in this snapshot.
- The `private` schema has no `USAGE` grant for `anon`, while `authenticated` has schema usage. Therefore the small set of private trigger helpers with default EXECUTE grants to anon is not directly callable by anon through schema resolution. Trigger-returning functions are not RPC endpoints.
- The public storefront RPC `commercial_public_tenant_storefront(text,text)` is intentionally executable by anon and is `SECURITY DEFINER` with an empty search path. It returns only the active tenant's public branding and listed restaurant/menu fields after checking public-enabled branding, verified domain or slug, active license and entitlements. This remains a public-surface endpoint and should receive dedicated slug/domain enumeration, payload-size, and rate-limit review; no grant or function changes were made.
- `private.record_platform_ad_event(uuid,text,uuid)` is also anon-executable but the private schema is not exposed to anon, so it is not directly invocable via PostgREST under the current schema privileges.
- This was a read-only catalog review. No function ACLs, schema grants, rows, or production configuration were changed.
