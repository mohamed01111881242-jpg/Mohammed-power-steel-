# Isolated sports-bookings implementation review (2026-12-28)

## Branch boundary
This branch starts directly from current `main` at `3d9091f9631e8c356e6dfb6f7091eef9ea02c45a`.
It intentionally does not inherit the 263-commit sports/bus feature branch or its unrelated recurring-commute migrations.
No production database was changed.

## Candidate source reviewed
The candidate sports foundation is currently on PR #50:
- `sports.html`
- `sports-owner.html`
- `supabase/migrations/20261226130000_sports_facility_booking_core.sql`
- `supabase/migrations/20261226140000_sports_booking_notifications.sql`
- sports PostgreSQL smoke, concurrency, notification, and static tests.

## Blocking integration findings

1. **The sports core has no central feature gate.** The booking RPC and availability RPC currently do not call `platform_feature_is_enabled`. Owner/admin facility and court management is also exposed through direct RLS policies, so simply adding a check to the customer booking RPC would not fully disable sector setup/management.
2. **Main's migration tree is incomplete for the existing feature-control table.** Current `main` contains `20261228090000_fail_closed_platform_feature_controls.sql`, but the original table-creation migration `20261206021918_add_owner_operational_feature_controls.sql` is present only as a replay fixture, not as a normal migration. A clean replay therefore needs the exact original migration restored from an approved source before adding a sports key. Do not invent a replacement schema.
3. **The sports notification migration depends on `private.queue_maaref_notification`.** That function was not found by the main-branch code search. Do not copy/apply the notification migration until its authoritative implementation and queue table are located and verified against main.
4. **The existing sports CI is not a full main migration replay.** It bootstraps a small synthetic schema and applies the sports core migration in isolation. It does not prove the complete main migration chain plus sports integration.
5. **The candidate sports UI and its static tests are coupled to the wider PR #50 branch.** Copy only after checking imports, links, and all referenced RPC names against the isolated SQL contract.

## Required safe implementation sequence

- Restore the exact feature-control table migration from the already verified source (same SHA previously checked: `5a2363bf706537d74196b26a3fa957c316485471`) as a normal migration on this branch, then apply the fail-closed migration in replay order.
- Add `sports_bookings` with an explicit disabled initial state. Keep unknown keys fail-closed.
- Gate new facility/court onboarding and customer availability/booking creation while disabled. Preserve owner/customer read access to their own existing bookings and preserve customer cancellation and owner handling of existing bookings; do not strand active commitments.
- Verify all direct RLS write paths and every SECURITY DEFINER RPC, not just the obvious booking function.
- Rework notification integration only after locating the production queue function and testing deduplication/tenant scoping.
- Run a clean PostgreSQL 16 replay of the complete main migration chain plus the isolated additions, followed by sports smoke, two-session overlap race, tenant/owner isolation, off/on behavior, cancellation-while-disabled, and notification tests.

## Work completed on this isolated branch

- Restored the exact original feature-control migration from the verified main replay fixture to its normal migration path:
  `supabase/migrations/20261206021918_add_owner_operational_feature_controls.sql`.
  Source and restored content SHA: `5a2363bf706537d74196b26a3fa957c316485471`.
- Added `20261228100000_add_sports_bookings_feature_control.sql`, registering `sports_bookings` as disabled by default.
- Added `supabase/tests/sports-bookings-feature-control.sql` to verify the new key starts disabled, unknown keys remain disabled, and explicit enabling is recognized.

## Current status

The feature key is registered on this branch, but it is **not yet wired into sports RPCs or direct table write policies**. Do not treat the sports sector as safely switchable yet. The next implementation unit is a complete review and enforcement patch for every sports write path, while preserving reads/cancellations and handling existing bookings when disabled.

No sports UI files or notification migration have been copied. No PR has been opened, no merge has occurred, no workflow has been run, and no production database or deployment has been changed.

## Enforcement implementation added (2026-12-28)
- Restored the reviewed sports core migration from PR #50 as an isolated branch migration; no PR #50 history was merged.
- Added `sports_bookings` feature key disabled by default.
- Added a BEFORE INSERT trigger on `sports_bookings` that rejects new booking rows while the feature is disabled. This also protects the table if another privileged RPC path is added later.
- Replaced `sports_get_court_availability(uuid,date)` using the exact source function body, changing only its public availability predicate to require `platform_feature_is_enabled('sports_bookings')`.
- Added 15 command-specific restrictive policies (INSERT/UPDATE/DELETE on five owner-managed setup tables). SELECT policies remain unchanged. Platform admins are exempt from these management-write restrictions.
- Existing list/cancel/owner booking lifecycle and admin approval RPC grants are intentionally unchanged.
- Added a disposable full-chain workflow at `.github/workflows/sports-bookings-isolated-replay.yml`, based on the reviewed main replay workflow. It removes the duplicate feature-control bootstrap copy, adjusts the expected migration/fixture count to `230|277`, and runs the sports regression SQL after the fail-closed control test.
- Expanded the SQL regression to create rollback-only auth/facility/court fixtures; verify booking insert rejection while disabled; verify availability is empty while disabled and restored when enabled; verify existing customer cancellation and owner review still work while disabled; verify owner reads remain available while setup writes are blocked; and verify lifecycle/admin RPC grants and all 15 command-specific policies.
- The workflow is scoped to this isolated branch and its migration/test files. The latest verification for commit `c95349842812d62cd1ba90da4dcc314ceba0e4d6` completed successfully on disposable infrastructure:
  - Full migration replay and all sports feature-gate/lifecycle SQL checks passed.
  - Notification queue recipient and deduplication checks passed.
  - Independent PostgreSQL-session sports booking concurrency test passed.
  - Chromium acceptance for `sports.html` and `sports-owner.html` passed, including customer booking, owner review, and customer cancellation.
  - Partner delivery regression and concurrency checks passed.
  - Cloudflare static build and Maaref JavaScript validation passed.
  - An additional `pull_request` replay is still running; it is not required to reinterpret the completed successful `push` run.
- Cloudflare created a branch preview only; no production deployment or production database write occurred.
- PR #75 remains open and draft. The sports feature remains disabled by default. No merge or production migration was performed.
