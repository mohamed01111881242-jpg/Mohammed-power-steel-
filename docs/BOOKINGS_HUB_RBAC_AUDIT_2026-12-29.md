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
- The source migration defining `admin_list_temp_courier_bookings()` was not located in the reviewed migration set. Its exact SECURITY DEFINER/INVOKER mode, owner check, grants, and backing-table RLS therefore remain unverified. Do not treat this RPC as approved for production until its definition and live catalog privileges are confirmed.

### 3. Bus administration boundary
- The bus admin UI checks `transport.read` and `transport.manage` before showing management controls.
- Reviewed database functions `bus_admin_list_drivers()`, `bus_admin_set_driver_status()`, `bus_admin_list_fare_rules()`, `bus_admin_upsert_fare_rule()`, `bus_admin_list_cases()`, and `bus_admin_update_case()` enforce `private.is_platform_admin()` inside the database function.
- Bus support administration functions `admin_list_bus_support_threads()` and `admin_reply_bus_support_thread()` also enforce `private.is_platform_admin()`.
- Bus tables have RLS; the reviewed policies restrict driver-profile, trip, and booking reads to the record owner/participant or platform admin. A later hardening migration revokes direct browser-role writes (including TRUNCATE) on public `bus_*` tables.
- Consequence: delegated staff may see a read/manage affordance in the UI if granted transport permissions, but the reviewed owner-only RPCs still reject them. This is fail-closed, not a privilege escalation; delegated bus administration is not yet consistently implemented.

### 4. Support-agent isolation
- The support-agent policy adopted in PR #79 grants ordinary agents only assigned-ticket reads and public replies; internal notes, state changes, transfer, release, escalation, and closure remain supervisor/owner-only.
- The reviewed bus administration endpoints do not authorize based on `support.read`; they require the platform-owner predicate.
- The reviewed bus booking table policy does not grant access to support agents merely because they can read support tickets.
- The reviewed platform staff permission allow-list does not include transport permissions in the migration inspected; this prevents ordinary support permissions from becoming bus-admin access.

## Unresolved verification gates
1. Locate and inspect the authoritative definition of `admin_list_temp_courier_bookings()` and all functions it calls; verify `proconfig/search_path`, SECURITY mode, EXECUTE grants, explicit owner/permission checks, and underlying RLS.
2. Locate and inspect definitions of `bus_admin_wallet_overview()`, `bus_admin_set_wallet_commission()`, `bus_admin_record_driver_payment()`, and `bus_admin_set_driver_rewards_config()`; the UI exposes financial operations to the platform-owner path, but the function bodies were not present in the reviewed migration files.
3. Compare the candidate migrations and function catalog against the live Supabase project. Repository migrations alone do not prove production state.
4. Run isolated SQL negative tests for support agent, delegated staff with unrelated permissions (including `finance.read`), customer, driver, and platform owner. No production accounts or records should be modified for these tests.
5. Run a real browser acceptance test against a disposable/staging environment. No staging environment or test accounts were available in this review.

## Safety decision
No production migrations, account changes, data writes, PR merges, or deployment actions were performed. The current evidence supports a fail-closed posture for the reviewed bus admin RPCs, but does not justify declaring the full bookings authorization audit complete until the unresolved RPC definitions and live catalog are verified.
