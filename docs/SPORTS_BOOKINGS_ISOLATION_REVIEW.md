# Sports bookings isolated implementation review — 2026-12-28

## Isolation and release boundary

- PR: #75 — `feat/sports-bookings-isolated-2026-12-28` → `main`.
- Base SHA: `3d9091f9631e8c356e6dfb6f7091eef9ea02c45a`.
- Latest application-code commit verified in this review: `402030d5ffba49f69d873e3cf322bf8156c0dc49` (owner facility/court edit and activation controls).
- The branch is isolated; it does not merge the unrelated 263-commit sports/bus branch.
- No production database migration or write was performed.
- `sports_bookings` is registered disabled by default. Do not enable it or merge this PR without a separate final review and approval.
- Cloudflare created a branch Preview for `0ebb17bef8f0c215204a851b309284a51cfbf8b0` only; this is not a production release.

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

## Latest fully verified CI evidence — workflow run `52408669315` (commit `402030d5ffba49f69d873e3cf322bf8156c0`)

The isolated full-chain replay workflow completed successfully on disposable PostgreSQL/Supabase:

- Replayed the current main migration chain plus candidate migrations on disposable local Supabase/PostgreSQL.
- Verified 231 main-plus-sports migrations and 47 disposable bootstrap-version entries.
- Verified fail-closed platform feature controls.
- Verified real Auth signup/login, courier invitations and tenant isolation.
- Verified two authenticated provider sessions in Chromium.
- Verified sports feature-off behavior, availability suppression, and preservation of existing booking lifecycle actions.
- Verified notification recipients, queue insertion and deduplication.
- Verified independent PostgreSQL-session sports booking concurrency: one booking wins and the overlapping request is rejected.
- Verified customer and owner browser flows in Chromium for `sports.html` and `sports-owner.html`, including facility approval/revocation/re-approval, owner facility/court edit and activation toggles, hours edit/delete/recreate, price edit/enable/disable, blackout create/delete, customer booking, owner confirmation, and customer cancellation.
- Verified membership-role escalation guards and restaurant delivery-partner RPC permissions/tenant isolation.
- Verified partner priority, SLA contract and lock order.
- Verified the three-minute partner deadline and scheduler permissions.
- Verified runtime SLA activation/expiry.
- Passed 10 rounds of real concurrent partner responses and the exactly-one-winner acceptance race.
- Stopped the disposable local Supabase stack successfully.

The deterministic SLA regression pauses the 15-second partner SLA cron job only inside its disposable test database before resetting the fixture. It does not modify the production scheduler.

## Remaining acceptance gaps

- Platform-admin browser coverage proves facility approval, revocation, and re-approval; a broader admin operations dashboard and its additional CRUD workflows remain outside this acceptance suite.
- Owner browser coverage now includes facility/court edit and activation, hours edit/delete/recreate, price edit/toggle, blackout create/delete, and booking lifecycle. Review any additional management controls before release.
- Notification tests verify recipient selection, queue insertion, and deduplication only; actual Push/WhatsApp delivery is not proven by this workflow.
- No Android APK installation, device login, background-notification delivery, or real-world field operation test has been performed.
- No real payment collection is implemented or tested.

## Current branch comparison and release boundary

- The sports branch is 68 commits ahead of `main` and 3 commits behind it. The three main-only commits include unrelated owner-login workflow changes and the Egypt geographic-catalog importer; they have not been merged into the sports branch.
- The latest successful workflow run `52408669315` completed all listed jobs, including the disposable full migration replay, sports feature-off lifecycle, notification queue checks, independent-session concurrency stress, Chromium customer/owner acceptance, and the existing provider/restaurant/SLA regression suites.
- The browser test uses disposable local Supabase and test accounts; it does not validate production accounts or production notification providers.
- No production database was contacted for writes. A branch Preview is not a production release.

## CI log observations

- The successful workflow log contains a transient container-registry `Rate exceeded` message; the job recovered and all required steps completed successfully.
- Non-blocking maintenance warnings remain: GitHub Actions dependencies still target Node.js 20, and test dependencies emit Node deprecation notices for `punycode` and legacy `url.parse()` behavior.
- These warnings did not fail the recorded run, but the workflow actions and affected dependency chain should be upgraded in a separate maintenance pass.

## Current release status

PR #75 was previously recorded as open, Draft, and unmerged; its live state was not re-queried in this pass. CI passed for the latest verified sports commit, but the branch divergence, Android/field checks, and real Push/WhatsApp delivery checks remain release gates. Keep the feature disabled and do not apply migrations to production.
