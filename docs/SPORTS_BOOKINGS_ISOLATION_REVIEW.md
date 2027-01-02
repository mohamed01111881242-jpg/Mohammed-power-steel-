# Sports sector release readiness — 2027-01-01

## Current integration state

- PR #132 merged into `main` on 2027-01-01 at 11:33 UTC. The earlier 2026-12-28 note about the isolated sports branch being unmerged is historical and must not be used as current release status.
- The sports booking core, owner/customer pages, fail-closed `sports_bookings` feature control, and isolated replay workflow are now present on `main`.
- Latest recorded isolated sports replay: GitHub Actions run 53168954214, completed successfully on 2027-01-01.
- The successful run proves disposable local PostgreSQL/Supabase and Chromium acceptance only. It does not prove production migrations, real push/WhatsApp delivery, payment collection, Android device operation, or field operations.
- Keep the public feature disabled until all release gates below pass. Do not apply migrations or write production data as part of this review.

## Ordered completion plan

### P0 — Release blockers for the existing court-booking product
1. **Platform operations visibility** — read-only cross-facility booking queue, enforced by an admin-only RPC, plus browser coverage. (Implemented on this branch; pending CI rerun.)
2. **On-site cash collection** — customer pays the facility manager on arrival; no online payment is required to confirm a booking. The customer pays the facility manager on arrival. The manager may record the actual cash collection once the confirmed booking has reached its scheduled start time (or after a completed booking); collection cannot be recorded before the start time. The rate is platform-admin configurable and snapshots onto each collection; Maaref's commission is a receivable from the facility manager and is settled separately to Maaref. Duplicate collection and over-settlement are rejected. The initial rate is 0% until management sets the facility's rate; no percentage is assumed.
3. **Notification delivery** — verify actual push delivery on Android and the configured WhatsApp provider, including retries, deduplication, delivery failures and recipient privacy. Existing tests prove queue insertion/deduplication only.
4. **Android device acceptance** — install the production-like APK on a real Android device; test login, search, booking, owner approval/rejection, cancellation, foreground/background push and deep links.
5. **Operational acceptance** — execute a controlled real-world test with a test facility, owner and customer, including no-show, cancellation, rejected booking, maintenance blackout and support escalation.
6. **Production release safety** — reconcile production migration history against the exact main chain, verify backup/restore, RLS and feature-off behaviour, then approve a separate migration/release plan. No production write until reconciliation is signed off.

### P1 — Complete the booking product
7. Admin reporting and filters: date, city, facility, status, booking volume and gross booking value.
8. Owner/customer support paths, clear cancellation rules, contact details and dispute handling.
9. Better customer/owner mobile UX, accessibility, loading/empty/error states and network-retry behaviour.
10. Monitoring and audit review for booking transitions and notification failures.

### P2 — Sports community (separate feature, must not delay P0)
11. Teams and captain/member roles.
12. QR invitation and join approval.
13. Open matches and player recruitment.
14. Leagues/tournaments, fixtures, standings, results and referee operations.
15. Player profiles, ratings, local groups and sports community.

## Production-side read-only check — 2027-01-01

- The Supabase project configured by the current sports pages has no sports booking tables and no `sports_bookings` feature-control row in production. The production migration history also does not contain the sports booking migrations from this branch.
- The production `maaref_push_subscriptions` table currently has 0 registered devices. Real push delivery therefore cannot be accepted yet.
- These checks were read-only. No production migrations, table writes, feature toggles or deployment changes were made.

## Production read-only recheck — 2027-01-02

- The active `al-maaref-platform` project reports 420 migration-history entries; its latest recorded version is `20261229232140`. This differs from the repository's 241 canonical migration files and requires a complete version/body reconciliation before any production migration plan.
- A read-only catalog query found no base tables with `sports` in the table name and no feature-control row whose stored data references sports.
- `maaref_push_subscriptions` contains 0 rows, so real push delivery remains untestable against registered production devices.
- These checks were SELECT-only. No production schema, data, permissions, Auth settings, flags, or deployment were changed.

## Latest PR #137 changes — 2027-01-01

- New booking requests enter `support_review`; support must contact and confirm the player before the venue receives the request.
- Support queue now shows the player's submitted full name, email and phone. The booking RPC rejects missing or malformed player contact details, and support cannot forward an incomplete legacy request.
- Court-time exclusion now covers `requested`, `support_review`, `owner_confirmation_pending` and `confirmed`, preventing overlapping requests while support or the venue reviews them.
- The platform owner can set the free-cancellation window (default 24 hours, configurable from 0 to 720). The value is snapshotted when the venue confirms a booking; later policy edits do not rewrite already-confirmed bookings. Late cancellations are marked for operations only; no automatic fee or penalty is applied.
- Admin booking monitoring now returns cash-collection and commission fields and provides date, city and status filters plus a live count/value/collection/commission summary.
- Added disposable SQL/browser coverage for contact validation, support-first notifications, booking overlap protection, cancellation snapshots, late-cancellation marking, admin policy permissions, admin financial fields and filters.
- These changes remain on the feature branch / Draft PR #137. They have not been merged, deployed, or applied to production. Latest branch-head CI passed on commit `c87c3f4dadac2627455f1ffb6aa9c519893b19bd`: run `53211467588` (full migration replay), `53211467621` (isolated sports replay), `53211467603` (JavaScript validation), and `53211467575` (Workers static dry-run). These results cover disposable CI only; production and field gates remain open.

## Implemented on this branch

- Added an on-site cash collection record, recorded by the facility owner only after the customer has paid at the venue and the confirmed booking has reached its scheduled start time.
- Added platform-admin commission-rate controls per facility (default 0% until explicitly configured), with the rate snapshotted when cash collection is recorded.
- Added an admin-only commission receivables view and settlement recording; duplicate booking collections, duplicate idempotency keys and settlements above the outstanding balance are rejected.
- Updated the owner/admin UI to record venue cash received and monitor/settle Maaref commission.

- Added `sports_admin_list_bookings()`: platform-admin-only, read-only RPC, capped at 200 newest bookings, returns booking/facility/court/city/owner/customer IDs, times, amount, currency and status.
- Added a platform-admin booking monitor to `sports-owner.html`. It does not expose the queue to facility owners and does not mutate bookings or money.
- Added browser coverage for admin visibility and denial to a non-admin owner.
- Added browser acceptance coverage for cross-facility admin visibility and non-admin denial.

## Release status

**Not production-ready.** The collection and commission code is implemented on this branch, but real-world cash/commission acceptance, real push/WhatsApp delivery, Android device acceptance, field operation and production migration reconciliation remain blockers. The feature stays disabled until all P0 gates are completed and separately approved.
