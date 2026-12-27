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
