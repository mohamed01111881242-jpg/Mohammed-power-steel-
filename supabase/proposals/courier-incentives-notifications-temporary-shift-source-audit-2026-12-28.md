# Courier incentives, scheduled notifications, temporary peak shifts — source audit
Date: 2026-12-28
Branch: feat/automatic-egypt-city-boundaries-2026-12-28
Status: read-only source audit; proposal only; no production changes.

## Confirmed existing notification foundation
Read-only inspection of the branch confirms:
- `maaref_notifications` stores user-facing in-app notifications with a unique `(user_id,event_key)` constraint.
- `maaref_notification_preferences` stores in-app, push and WhatsApp preferences.
- `maaref_push_subscriptions` stores registered device endpoints and encryption keys.
- `maaref_notification_jobs` stores per-notification channel jobs with pending/processing/sent/skipped/failed states, attempts, retry time and unique `(notification_id,channel)`.
- `private.queue_maaref_notification(...)` inserts the in-app notification idempotently; a trigger also enqueues delivery jobs for direct notification inserts.
- `supabase/functions/maaref-notification-dispatcher/index.ts` claims pending jobs, sends Web Push to registered subscriptions, removes expired (404/410) subscriptions, skips push if disabled or no device is registered, and retries transient failures with backoff up to five attempts.

## Important delivery limitation
The dispatcher processes only jobs whose status is `pending` and whose `next_attempt_at` is due. The inspected source does not itself establish a campaign scheduler that creates advance-notice notifications at campaign publication and start time. No claim is made that push reaches every targeted courier: delivery depends on a registered device subscription, user preferences, configured VAPID secrets and an active dispatcher invocation. In-app records can remain available even when push is skipped or unavailable.

## Existing shift/reward mechanisms are not the requested feature
- `courier_shift_requests` supports one-off extra-shift or swap requests with admin review. It is not a temporary peak-shift session, does not expose a voluntary campaign invitation/start flow, and does not create a 5 EGP per-completed-order reward.
- `courier_admin_reward_campaigns` / four-tier reward mechanics are a distinct reward workflow. The inspected reward campaign creation path is group-scoped (one group parameter), and existing awards are calculated/reviewed under that workflow. Do not repurpose it for scheduled per-order incentives or temporary-shift rewards.
- Existing group memberships, group supervisor assignments, regular shift start point/radius/time, and effective dates must remain untouched.

## Checkout total source remains unresolved
- `restaurant-checkout.html` renders a browser-side cart sum for customer preview.
- On submit it calls `create_food_order_atomic_v2` with item identifiers, quantities, variant names and add-on names; it does not pass the browser-computed total as an authoritative amount.
- The inspected item snapshot migration stores item snapshots/line totals, but does not by itself prove the final checkout total including all applicable adjustments is stored as an immutable order-total snapshot.
- The exact definition/source of `create_food_order_atomic_v2` and its persisted final total was not located in the reviewed migration set. Do not derive a courier-facing total by summing item rows or trust the browser cart total.

## Implementation gates before schema or UI work
1. Locate and inspect the exact `create_food_order_atomic_v2` definition and final checkout amount persistence; verify discounts, add-ons, delivery fee treatment, taxes and other adjustments.
2. Trace every dispatcher trigger/invocation path and verify whether pg_cron, Edge Function scheduling, or another worker reliably drains pending jobs. Test delayed campaigns and retry behavior in an isolated environment.
3. Design a versioned platform campaign model that can target multiple eligible Maaref platform groups and/or approved zones without company-courier leakage; deduplicate recipients across overlapping groups.
4. Create advance notices at campaign publication/activation, independent of shift state; optionally create a second start-time notice. Version material edits/cancellations and issue update notices without changing already-earned awards.
5. Design a separate voluntary, time-bounded temporary-shift invitation/session. Validate eligibility and current group/supervisor scope; prevent overlapping sessions; preserve all regular shift assignments.
6. Credit the specified 5 EGP only for server-confirmed completed eligible deliveries inside the active temporary session, with a unique idempotency key and a separate earning entry.
7. Keep configurable per-order incentives, four-tier performance rewards, temporary-shift rewards and company-contract compensation as separate policy and ledger concepts.
8. Add isolated PostgreSQL tests for off-shift notification targeting, multiple/overlapping groups, missing push subscription, retries, edits/cancellation, session opt-in/window boundaries, duplicate completion, and unchanged regular shift assignments.

## Safety
This is documentation only. No production database reads or writes were performed in this step; no DDL, migration, data write, main merge, or deployment was performed. No CI result is asserted.
