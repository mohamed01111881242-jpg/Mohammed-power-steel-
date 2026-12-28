# Sports bookings isolated implementation review — 2026-12-28

## Isolation and release boundary

- PR: #75 — `feat/sports-bookings-isolated-2026-12-28` → `main`.
- Base SHA: `3d9091f9631e8c356e6dfb6f7091eef9ea02c45a`.
- Verified head SHA: `a192b2a006999f6e08f1c7506694547a459eb4a8`.
- The branch is isolated; it does not merge the unrelated 263-commit sports/bus branch.
- No production database migration or write was performed.
- `sports_bookings` is registered disabled by default. Do not enable it or merge this PR without a separate final review and approval.
- Cloudflare created a branch Preview for this SHA only; this is not a production release.

## Implementation

- Restored the exact reviewed feature-control migration from the approved replay fixture:
  `supabase/migrations/20261206021918_add_owner_operational_feature_controls.sql`.
  Its verified source/content SHA is `5a2363bf706537d74196b26a3fa957c316485471`.
- Added `20261228100000_add_sports_bookings_feature_control.sql`; the key starts false and unknown feature keys remain fail-closed.
- Added the sports facilities, courts, hours, pricing, blackout, booking and booking-event schema with server-authoritative booking RPCs.
- Added a BEFORE INSERT trigger on `sports_bookings` that rejects new booking rows while the feature is off.
- Gated public availability on `platform_feature_is_enabled('sports_bookings')`.
- Added 15 command-specific restrictive policies for INSERT/UPDATE/DELETE on five owner-managed setup tables. Existing SELECT policies remain in place; platform admins can still perform management writes while the feature is off.
- Existing booking reads, customer cancellation, owner review and admin approval RPC grants remain available while the sector is disabled.
- Notification integration uses the verified private notification queue function and tests recipient selection plus queue deduplication. The tests prove enqueue behavior, not actual Push/WhatsApp delivery.

## Latest CI evidence — SHA `a192b2a006999f6e08f1c7506694547a459eb4a8`

The isolated full-chain replay workflow completed successfully on disposable PostgreSQL/Supabase:

- Replayed the main migration chain plus candidate migrations.
- Verified 231 canonical migrations and 47 disposable bootstrap entries.
- Verified fail-closed platform feature controls.
- Verified real Auth signup/login, courier invitations and tenant isolation.
- Verified two authenticated provider sessions in Chromium.
- Verified sports feature-off behavior, availability suppression, and preservation of existing booking lifecycle actions.
- Verified notification recipients, queue insertion and deduplication.
- Verified independent PostgreSQL-session sports booking concurrency: one booking wins and the overlapping request is rejected.
- Verified customer and owner browser flows in Chromium for `sports.html` and `sports-owner.html`.
- Verified membership-role escalation guards and restaurant delivery-partner RPC permissions/tenant isolation.
- Verified partner priority, SLA contract and lock order.
- Verified the three-minute partner deadline and scheduler permissions.
- Verified runtime SLA activation/expiry.
- Passed 10 rounds of real concurrent partner responses and the exactly-one-winner acceptance race.
- Stopped the disposable local Supabase stack successfully.

The deterministic SLA regression pauses the 15-second partner SLA cron job only inside its disposable test database before resetting the fixture. It does not modify the production scheduler.

## Remaining acceptance gaps

- The admin approval/review flow exists, but the full administration workflow and all management CRUD paths are not yet covered by browser acceptance.
- The owner interface can create facilities/courts, configure hours/prices/blackouts, disable a price and process bookings; complete edit/delete/list workflows for every configuration object still need review and acceptance coverage.
- Notification tests verify queueing only, not actual Push or WhatsApp delivery.
- No Android APK installation, device login, background notifications, or field operation test has been performed.
- No real payment collection is implemented or tested.

## Current release status

PR #75 remains open, Draft, and unmerged. CI passed for the verified SHA, but the remaining UI CRUD/admin acceptance and Android/field checks mean this is not a production-ready release. Keep the feature disabled and do not apply migrations to production.
