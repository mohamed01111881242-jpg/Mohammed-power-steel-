# Platform courier campaigns and voluntary temporary shifts — design contract
Date: 2026-12-28
Branch: feat/automatic-egypt-city-boundaries-2026-12-28
Status: design contract only; not an executable migration or implementation.

## Scope and separation
This contract covers three independent platform-courier earning mechanisms:
1. Configurable per-completed-order incentive.
2. Existing four-tier performance reward campaign.
3. Temporary peak-shift reward: 5 EGP per eligible completed order while a voluntary temporary session is active.

These must have distinct policy types, eligibility snapshots, award idempotency keys, audit events and earning-entry references. Company delivery-contract compensation remains separate. Never merge these amounts into custody or remittance debt.

## Campaign lifecycle
Recommended lifecycle: draft -> scheduled -> active -> paused -> ended, with cancelled as a terminal pre-start/early-stop state.
- Draft/scheduled edits create immutable policy versions; a published version is never rewritten in place.
- Start/end are timestamptz values and evaluated by the database/server clock.
- Targeting supports one or many existing platform courier groups and approved operating zones.
- Resolve the audience from active, approved platform/direct courier membership at the defined publication snapshot. Exclude company-source groups and company couriers.
- Deduplicate by courier user id across overlapping groups/zones. Preserve a separate target-resolution snapshot for audit.
- Targeting must not mutate group membership, supervisor assignment, regular shift times, start points, radius or effective dates.
- Budget/eligibility exhaustion must stop new awards atomically and leave a traceable reason.

## Advance-notification contract
Publication of a scheduled campaign creates one durable in-app notification per resolved courier immediately, regardless of shift state. The notice states the campaign, reward/incentive terms and scheduled start/end.
- Use a stable idempotency identity containing campaign id, policy version, courier id and notice type.
- A configurable start-time notice is a separate notice type and is generated at campaign start.
- Material edits, pause and cancellation create versioned update notices to the affected audience; do not delete prior notifications.
- Notification creation and campaign publication must be atomic, or use a transactional outbox so a partial publish cannot silently omit notices.
- Existing dispatcher sends only due pending jobs when invoked. A separate reliable scheduler/worker must materialize due campaign notices and invoke/drain the dispatcher. Do not assume the dispatcher itself schedules future campaigns.
- Track notification record creation separately from channel delivery. Push depends on registered subscription, consent/preferences, VAPID configuration and dispatcher availability. Missing push must not erase the in-app notice; expose skipped/failed status for operations.
- Retry is safe and idempotent. Expired push endpoints may be removed; transient failures retry with bounded backoff and alertable terminal failure.

## Voluntary temporary-shift contract
A temporary-shift invitation/session is a new entity, not a mutation of the regular shift or a reuse of one-off shift requests.
Suggested states:
- invitation: offered -> accepted/declined/expired/cancelled
- session: not_started -> active -> completed/expired/cancelled
Rules:
- Admin selects eligible existing platform group(s)/couriers, supervisor scope, invitation window, session start/end window, capacity if needed, and whether the 5 EGP reward is enabled.
- Courier explicitly accepts/starts; receiving an invitation never activates a session or puts the courier online.
- Server validates current approval, group membership, operational scope, supervisor linkage, invitation validity and no overlapping active temporary session.
- Record accepted_by, accepted_at, started_at, ended_at, policy version and supervisor/group snapshot.
- Session is an additive temporary authorization/availability window. Do not alter regular shift schedule, assigned start point/radius, group membership, supervisor or regular attendance records.
- A temporary session must not extend beyond the campaign/session window. Early end/cancel prevents new eligible orders after the effective end.
- A completed delivery qualifies only if server completion time is within the active session interval and the courier/session/delivery relationship is validated by the trusted assignment path.
- Credit exactly 5 EGP once per eligible delivery, after server-confirmed completion, using a unique session+delivery award key and the correct platform courier earnings ledger. No credit for offer, acceptance, start alone, failed/cancelled delivery, out-of-window completion or duplicate completion.
- Reversals/corrections are append-only compensating entries and idempotent.

## Required server operations (contracts, not existing RPC claims)
- Admin create/version/publish/pause/cancel campaign with platform-courier management authorization.
- Resolve and preview eligible recipient count before publish; publish freezes a target snapshot.
- Generate due advance/start/update notices idempotently.
- Courier accept/decline/start/end a temporary session under own authenticated identity.
- Supervisor review only where the existing assigned supervisor is explicitly required by policy.
- Completion hook snapshots matching incentive policy/session eligibility and creates a single award atomically with the accepted completion transition.
- Admin audit/list operations show policy version, target snapshot, recipient counts, notification outcomes, session states and award totals.

## Atomicity and idempotency requirements
- Campaign publication + target snapshot + advance-notice outbox rows must be atomic.
- A campaign recipient appearing in multiple selected groups/zones receives one notice per notice type/version.
- Concurrent start requests cannot create overlapping sessions.
- Completion retry cannot duplicate a temporary-shift or per-order award.
- The order completion transaction must not partially update delivery state, courier earning ledger, award record and notification outbox.
- A policy edit applies prospectively only. Each eligible delivery retains the exact policy/session version evaluated for it.
- Enforce database uniqueness for all award and notification idempotency identities; do not rely on UI disabling or client-generated keys.

## Blocking evidence before implementation
1. Recover the exact source definition of `create_food_order_atomic_v2` and prove where the final checkout total (including item variants/add-ons, discounts, fees and adjustments) is persisted. Current item snapshots alone are insufficient evidence.
2. Recover the full notification schema/trigger migration and prove the production scheduling/invocation path for the dispatcher (cron, scheduled function or worker), including secrets/configuration and retry recovery.
3. Recover the trusted delivery-completion transaction and platform courier ledger constraints before attaching award writes.
4. Confirm direct/independent courier eligibility and the 7 versus active 8/12 EGP/km pricing conflict before calculating courier net earnings. Do not display a guessed net amount.
5. Build and run disposable PostgreSQL tests using original migrations; do not fabricate missing schema or migrations.

## Minimum isolated test matrix
- Off-shift, not-started and shift-ended couriers receive persisted advance notices.
- Multi-group and overlapping group/zone targets produce one notice per courier/version/type.
- Company-source members are excluded from platform campaigns.
- Missing push subscription/preferences/VAPID does not remove in-app notice; failures/retries/terminal states are observable.
- Scheduler delayed invocation catches up due notices without duplicates.
- Edit/pause/cancel/start-time notices follow policy version and effective time.
- Courier cannot start before/after invitation window or outside assigned group/supervisor scope.
- Concurrent starts and overlapping sessions are rejected.
- Regular shift assignment, start point, supervisor and membership remain byte-for-byte unchanged.
- 5 EGP is awarded only for eligible completed orders inside the active session, once, with correct platform ledger; no award outside window or for failed/cancelled orders.
- Completion and award retry/rollback are atomic; corrections are append-only.
- Existing four-tier rewards, company 85/10/5 contract and custody/remittance books remain unaffected.

## Safety boundary
No production DDL/data writes, no production migrations, no production scheduler invocation, no main merge, and no deployment. This document is a design contract only. It does not claim that scheduled campaign notifications or temporary shifts are implemented or operational.
