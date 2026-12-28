# Six-track courier incentive readiness audit
Date: 2026-12-28
Branch: feat/automatic-egypt-city-boundaries-2026-12-28
Status: source audit and implementation gates only. No executable migration or production change.

## Executive result
Six parallel source tracks were inspected. Existing infrastructure can support parts of the feature, but the exact atomic food-order creation function and a reliable scheduled invocation for the notification dispatcher remain unproven from the branch files reviewed. The six tracks are therefore not ready for production implementation. The next safe step is to recover the missing canonical function/migration sources and validate the whole migration history in disposable PostgreSQL.

## Track 1 — food order creation and authoritative checkout total
Observed:
- `restaurant-checkout.html` computes `cartTotal()` for browser display, but the submit RPC `create_food_order_atomic_v2` receives an idempotency key, customer/restaurant IDs, contact/dropoff fields, item identifiers, quantities, variants and add-on names. It does not receive the browser-computed total.
- The checkout UI preserves an idempotency key across ambiguous network retries.
- `restaurant_order_items` snapshots preserve item-level names, quantities, unit prices, extras and line totals.
Unproven/blocking:
- The exact canonical SQL definition of `create_food_order_atomic_v2` was not found in the reviewed migration files. The located replay-bootstrap fixture file does not contain the function definition.
- No reviewed source proves a persisted immutable final checkout total including all applicable delivery fees, discounts, taxes, service charges and adjustments.
Decision:
- Do not use the browser cart sum or a sum of item rows as the courier's authoritative total. Do not implement the courier total display until the exact server function and final total snapshot are recovered.

## Track 2 — delivery completion and atomic award hook
Observed:
- Company deliveries use `delivery_courier_assignments`, with status, pickup and delivered timestamps.
- Platform/direct deliveries use the separate `platform_delivery_assignments` path.
- The four-tier reward migration uses a status transition to delivered and computes awards through a distinct review/ledger process.
- Existing delivery handoff and GPS-proof migrations are security-sensitive and must remain in force.
Unproven/blocking:
- The exact authoritative platform delivery completion RPC/transaction and its full write set were not established in this batch.
- It is not yet proven that a new incentive award can be inserted atomically with the trusted final completion transition without bypassing handoff proof, GPS, privacy or accounting controls.
Decision:
- Do not add an award trigger to a guessed status update. Recover the exact completion function, all status transitions and existing ledger triggers first.

## Track 3 — platform courier earnings ledger
Observed:
- Platform earnings use `platform_courier_wallet_ledger`, distinct from company courier ledgers.
- Four-tier reward awards have a dedicated reward reference/uniqueness path and a separate admin review/credit workflow.
- Historical per-order earnings query reads existing ledger entries; it is not an offer-time net-profit quote.
Accounting boundaries:
- Keep custody debt, remittance debt and earnings as separate balances/books.
- Temporary-shift 5 EGP and configurable per-order incentives require distinct earning types, policy snapshots, source references and uniqueness keys.
- Company contract 85/10/5 split must not be applied to direct/independent Maaref couriers.
Blocking:
- Confirm ledger constraints, posting/reversal rules and the exact completion transaction before adding new credit rows.
- The 7 EGP/km versus active 8/12 EGP/km rule conflict remains unresolved; no net-profit amount may be fabricated.

## Track 4 — notifications, scheduler and retries
Observed:
- `maaref_notifications` has a unique `(user_id,event_key)` identity.
- Notification jobs have per-channel uniqueness, pending/processing/sent/skipped/failed states, attempts and `next_attempt_at`.
- The Edge dispatcher claims due pending jobs, sends Web Push to registered subscriptions, skips disabled/missing subscriptions, removes expired endpoints and retries transient failures with bounded backoff.
- A trigger enqueues channel jobs when notifications are inserted directly.
- `pg_cron` is enabled in the delivery dispatch worker migration, which schedules expired delivery-offer processing every 15 seconds.
Unproven/blocking:
- The inspected cron schedule is for delivery-offer expiry, not for invoking the notification dispatcher.
- The `pg_net` migration only enables the extension; it does not establish a recurring dispatcher invocation.
- No reviewed migration proves a scheduled worker that materializes campaign notices at publish/start time and reliably drains notification jobs.
Decision:
- A campaign scheduler/outbox worker is a required separate component. Advance in-app notices must be committed for the frozen target audience at publication independent of shift state; push delivery is a separate best-effort channel whose delivery status must remain observable.
- Do not claim every targeted courier receives push until subscriptions, preferences, VAPID configuration and a real worker invocation are verified.

## Track 5 — multi-group campaign targeting and four-tier separation
Observed:
- Existing four-tier rewards are an independent campaign/award mechanism.
- The current campaign creation API inspected is group-scoped, not a multi-group campaign contract.
- Existing notification idempotency supports per-user event keys.
Required design:
- Resolve approved direct/platform couriers only; exclude company-source couriers.
- Freeze target membership at publish time and deduplicate across overlapping groups/zones.
- Use a unique identity per campaign + policy version + recipient + notice type.
- Send advance notice immediately at publish, even when the courier is off shift; optional start-time reminder is a separate event.
- Version edits, pause and cancellation; preserve prior notice/audit history.
- Keep per-order incentive, four-tier performance reward, temporary-shift reward and company-contract compensation as separate policies and awards.
Blocking:
- Do not repurpose the existing four-tier campaign RPC or its group_id-only interface for multi-group per-order incentives.

## Track 6 — voluntary temporary peak shift
Observed:
- `courier_shift_requests` supports extra-shift/swap requests with administrative review.
- Existing platform schedule eligibility treats approved extra shifts as schedule exceptions, but this is not the requested campaign-bound voluntary session with a 5 EGP reward.
- Separate migrations explicitly preserve group shift start point and supervisor assignments.
Required design:
- Separate invitation and session records; invitation never activates a shift.
- Courier explicitly accepts and starts; server validates approved platform membership, supervisor/group scope, invitation window and no overlapping temporary session.
- Session start/end and policy version are immutable audit facts.
- Credit 5 EGP only after server-confirmed delivery completion inside the active session, once per delivery/session.
- Do not alter regular schedule, regular attendance, assigned start point/radius, group membership or supervisor.
Blocking:
- Do not reuse `courier_shift_requests` as the session table or change regular shift hours to emulate a temporary peak shift.

## Six-track acceptance gates
1. Recover exact canonical `create_food_order_atomic_v2` source and prove the immutable server checkout total.
2. Recover exact platform completion RPC and its full atomic write path, including handoff/GPS proof.
3. Verify ledger constraints, unique earning references, reversal mechanics and no cross-contamination of custody/remittance books.
4. Prove notification dispatcher schedule/invocation, campaign due-notice scheduler, outbox atomicity, retry and operational alerting.
5. Prove multi-group platform-only target resolution, recipient deduplication, policy version snapshots and isolation from four-tier/company campaigns.
6. Prove voluntary temporary session state transitions, overlap prevention, supervisor scope, 5 EGP award idempotency and preservation of all regular shift fields.

## Disposable PostgreSQL test plan
Use original migrations only; do not invent missing schema. Test:
- Replay all canonical migrations in order in an isolated database.
- Food checkout retry with same idempotency key, changed cart with reused key, and concurrent duplicate submits.
- Correct final total with variants/add-ons/discounts/fees and immutable order snapshot.
- Trusted completion retries and rollback with ledger/award/outbox atomicity.
- Off-shift and shift-ended audience notification creation; overlapping group/zone deduplication; platform/company source separation.
- Dispatcher not invoked, delayed invocation catch-up, missing push subscription, disabled preference, expired endpoint, transient failure, terminal failure and retry idempotency.
- Campaign edit/pause/cancel/start notice behavior across policy versions.
- Concurrent temporary-session starts, overlap attempts, early end, time-window boundaries and exact 5 EGP award only for completed deliveries in session.
- Snapshot regular shift schedule, group membership, supervisor, start point and radius before/after tests and assert no changes.
- Verify four-tier awards, company 85/10/5 accounting, custody debt and remittance debt remain unchanged.

## Safety boundary
This commit contains documentation only. No production database access/write, no migration execution, no DDL, no data mutation, no main merge and no deployment. CI is not claimed. Implementation is blocked on missing canonical source evidence.
