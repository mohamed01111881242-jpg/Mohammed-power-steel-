# Notification delivery ledger — design gate (not a migration)

Date: 2026-12-29  
Status: proposal only; **not deployed and not wired into the dispatcher**.

## Why this is needed

The current queue has one row per notification/channel, while one Push job can fan out to multiple device subscriptions. The queue's current unique key is `(notification_id, channel)`; the subscription table is unique on `(user_id, endpoint)`. Therefore the job-level state cannot record which individual device accepted a Push. A retry after a partial fan-out can repeat a Push already accepted by another device.

A read-only production inspection also confirmed:
- `maaref_notification_jobs.channel` permits only `push` and `whatsapp`.
- `maaref_notification_jobs.status` permits `pending`, `processing`, `sent`, `skipped`, and `failed`.
- `maaref_notifications` has a unique `(user_id, event_key)` constraint.
- `maaref_push_subscriptions` has a unique `(user_id, endpoint)` constraint.
- The existing Push subscription table has user-scoped authenticated CRUD policies; the jobs table has an admin-read policy; notifications have own-row read/update policies.

## Proposed ledger identity

One durable row per destination:
- `notification_id`
- `channel`
- `destination_hash`: SHA-256 of a canonical endpoint identity (for Push, the endpoint URL; for WhatsApp, normalized E.164 phone). Do not store raw endpoint URLs or phone numbers in this ledger.
- Unique constraint: `(notification_id, channel, destination_hash)`.
- `status`: `pending | sending | sent | failed | unknown`.
- `attempts`, `next_attempt_at`, `lease_until`, `sent_at`, `provider_message_id`, `last_error`, timestamps.

Keep it in a non-exposed `private` schema if project conventions and grants allow; otherwise enable RLS and grant no access to `anon` or `authenticated`. The Edge Function's service-role client is the only intended writer/reader. Do not add end-user policies to the ledger.

## State machine and honest delivery guarantee

1. Create destination rows idempotently using the unique key.
2. Claim each due `pending` destination with a conditional update to `sending` and a bounded lease.
3. On provider acknowledgement, persist `sent` and provider message ID.
4. On a definite provider rejection, retry with bounded backoff, then mark `failed`.
5. If the worker dies or times out after handing the request to the provider, mark the expired `sending` row `unknown` for reconciliation; **do not automatically resend an ambiguous request**.

This prevents automatic duplicate attempts after an ambiguous timeout, but it may leave a delivery unresolved. It is not exactly-once delivery. Web Push does not provide a general idempotency key that can close the gap between provider acceptance and database commit. WhatsApp provider message IDs help audit accepted messages, but do not make the database/provider transaction atomic.

## Migration and rollout gates

Before creating a real migration:
- Generate it with the Supabase CLI migration workflow; this document is not executable SQL.
- Confirm the `private` schema privileges, RLS posture, service-role access, and Data API exposure.
- Add constraints and indexes, plus retention/cleanup for old ledger rows.
- Add transactional RPCs for enqueue/claim/complete/fail/reconcile, with explicit concurrency tests.
- Change the dispatcher to fan out from the ledger, not directly from subscriptions.
- Test partial success, duplicate workers, 404/410 subscription deletion, provider timeout, and DB write failure against disposable PostgreSQL and fake providers.
- Run Supabase security advisors and full migration replay.
- Deploy only after separate approval; test recipients and Android background behavior are a separate gate.

## Current status

No production table, migration, RLS policy, Edge Function, cron, preference, or provider was changed. The accompanying Node tests are a reference-model simulation only; they do not exercise Supabase or a real provider.


## Disposable PostgreSQL test harness (2026-12-29)

The repository now includes a PostgreSQL 16-only fixture and regression harness:
- `supabase/tests/notification-delivery-ledger-postgres-fixture.sql` creates an isolated `private` schema, a destination-scoped unique key, a SHA-256 digest check, a claim RPC, and synthetic Push destinations. It is test fixture SQL, **not** a production migration.
- `supabase/tests/notification-delivery-ledger-postgres-assertions.sql` verifies duplicate-key rejection, partial fan-out isolation, retry ceiling, ambiguous expired lease quarantine, private-schema/table access boundaries, RLS enabled, and absence of raw endpoint/phone columns.
- `supabase/tests/notification-delivery-ledger-postgres.sh` starts two independent PostgreSQL sessions against the same seeded row and asserts that exactly one worker wins the atomic claim.
- The GitHub Actions workflow runs both the existing 24 Node contract/reference-model tests and this disposable PostgreSQL harness on push/PR. It does not contact Supabase production or any notification provider.

The first PostgreSQL run exposed a **test harness fixture bug**, not a product defect: the concurrency script passed the seeded notification ID where the claim RPC expects the ledger row primary key. The fixture now supplies a deterministic ledger primary key and the script claims that exact row. The corrected run is tracked separately; do not treat the initial failed run as a successful concurrency test.

## Remaining gates

- Obtain a green run of the corrected PostgreSQL harness and inspect its logs.
- Add a migration only through the repository's Supabase CLI workflow after confirming the CLI is available and the schema/grant design is approved.
- Test dispatcher integration with a fake provider and simulated database-write failure before any provider-backed rollout.
- Run Supabase security advisors and full disposable migration replay.
- Keep the production dispatcher, schema, cron and notification providers unchanged until separately approved.

## Destination orchestration contract tests (2026-12-29)

Added `delivery-ledger-runtime.mjs` as a dependency-injected orchestration boundary, plus `notification-delivery-ledger-runtime.test.mjs`. It specifies the adapter behavior expected from a future durable ledger:
- Provider accepted, then `markSent` database write fails: call `markUnknown` with `providerAccepted: true`; do not schedule an automatic resend.
- Network timeout or other ambiguous provider outcome: quarantine as `unknown`.
- Explicit `definitelyRejected` provider response: delegate a bounded retry decision to the adapter with `maxAttempts`.
- Push 404/410: remove the expired subscription and mark that destination terminal.
- Partial fan-out: retain already-sent destination state and retry only a destination whose adapter state returned to `pending`.

This is an executable orchestration contract with fake adapters, **not yet connected to the production dispatcher or a real ledger table**. The persistence adapter still must implement atomic claims and durable transitions in PostgreSQL. The new module does not itself provide a cross-system exactly-once guarantee.

 
## PostgreSQL acknowledgement-failure regression (2026-12-29)

The disposable fixture now includes destination-scoped `mark_notification_delivery_sent` and `mark_notification_delivery_unknown` transitions. Its assertion suite injects a deterministic trigger failure into the sent acknowledgement after a destination has been claimed, verifies the failed update leaves the durable state at `sending`, and then verifies the explicit quarantine transition moves it to `unknown`. This validates the database transition contract in disposable PostgreSQL only; it is not wired to the hosted dispatcher or production schema.


## Adapter failure isolation (2026-12-29)

The orchestration contract now counts persistence/ledger adapter failures separately as `ledgerErrors`. A failed claim or failed state transition for one destination does not prevent independent destinations from being processed. This does **not** mean the failed destination is safe to retry: if provider acceptance may have happened and both the sent acknowledgement and unknown-state write fail, the destination remains unresolved and requires reconciliation. No automatic resend is attempted by this runtime. Two Node regression tests cover claim failure isolation and failed unknown-state persistence after provider acceptance.

A further regression test covers failure to persist a definite provider rejection: the adapter error is counted in `ledgerErrors`, and processing continues for later destinations. The unresolved rejected destination is not silently reported as a successful retry-state write.


## Production dispatcher integration review (2026-12-29)

A source review of `supabase/functions/maaref-notification-dispatcher/index.ts` confirms that the production path still uses job-scoped `maaref_notification_jobs` state. Push fan-out happens before the job-level `sent` update. If the provider accepts one or more device deliveries and the later database acknowledgement fails, the outer catch currently attempts to return the job to `pending` (or `failed` at the attempt ceiling). A later retry can therefore repeat a Push already accepted by a device. The new destination-ledger runtime does not yet intercept this path.

**Rollout blocker:** do not claim duplicate-safe delivery or deploy the runtime until a real destination ledger migration, transactional Supabase adapter, dispatcher integration, and production-schema migration replay have been reviewed and tested. This review intentionally makes no change to the production dispatcher or Supabase project.


## Interim job-level duplicate-risk guard (2026-12-29)

Until the destination ledger is implemented, the dispatcher now distinguishes errors before provider handoff from provider outcomes:
- Database/preference/configuration errors before calling a provider remain eligible for bounded retry.
- Explicit provider 4xx rejections (excluding timeout/conflict/early-data responses) are marked as definite rejections and remain eligible for bounded retry.
- A network timeout, 5xx response, or a database acknowledgement failure after provider handoff is marked terminal at the job level with an ambiguity/reconciliation note. The worker does not automatically resend that whole job.

This is a **temporary fail-closed mitigation**, not a replacement for the destination ledger. For Push fan-out, a terminal job can leave later devices in the same fan-out undelivered after an earlier device accepted; manual reconciliation is required. If the database itself cannot persist the terminal failure state, the existing processing-lease recovery may still return the job to pending. A durable per-destination ledger and transactional state transitions are required to close that failure window. The mitigation must not be described as exactly-once delivery.


## Service-role RPC adapter contract (2026-12-29)

Added `delivery-ledger-adapter.mjs` as the Supabase RPC persistence boundary. It:
- Canonicalizes Push endpoints as HTTPS URLs and WhatsApp recipients as E.164 digits.
- Hashes destination identities with SHA-256 before any database call; raw endpoint URLs and phone numbers are not included in the ledger enqueue RPC payload.
- Uses five planned public RPC names: `maaref_notification_delivery_enqueue`, `maaref_notification_delivery_claim`, `maaref_notification_delivery_mark_sent`, `maaref_notification_delivery_mark_failed`, and `maaref_notification_delivery_mark_unknown`.
- Exposes callback bindings for the existing destination orchestration contract, including provider receipt persistence and expired Push cleanup.
- Fails closed on invalid destinations, RPC errors, and false state-transition acknowledgements.

The disposable PostgreSQL fixture now mirrors the planned service-role-only RPC façade using SECURITY INVOKER functions. Assertions check that anon/authenticated cannot execute the enqueue RPC, service_role can, enqueue is idempotent, duplicate claims are rejected, definite rejection can be retried only after its due time, accepted delivery becomes sent, and ambiguous delivery becomes unknown.

**Still a test contract only:** no matching migration file exists yet, and the Edge Function does not import this adapter. Before integration, create the migration through the Supabase CLI workflow, reconcile the project's migration-history drift, replay it on disposable PostgreSQL, and verify the public RPC grants and private-table access against the actual production schema. No production schema or Edge Function has been changed.


The RPC contract also includes `maaref_notification_delivery_reconcile_expired(p_limit)`. It uses `FOR UPDATE SKIP LOCKED` to quarantine expired `sending` leases as `unknown`, never as `pending`; the adapter clamps the requested batch to 1–500 rows. The disposable PostgreSQL fixture verifies that an expired lease is changed to `unknown` and that only service_role can execute this RPC. This is required to handle worker crashes after provider handoff without replaying a potentially accepted delivery.


## Latest disposable validation result

The expanded adapter/RPC fixture completed successfully in GitHub Actions run `52583472834`:
- Node notification contract tests passed.
- PostgreSQL 16 fixture and SQL assertions passed, including service-role-only RPC grants, idempotent enqueue, atomic claim, max-attempt refusal, retry-after-due, sent acknowledgement, unknown quarantine, expired lease reconciliation, and concurrent claim single-winner.
- This validates the adapter contract against disposable PostgreSQL only. It does not validate a real Supabase migration or the live dispatcher integration.


### Hosted private-schema grant nuance

A read-only inspection of the hosted project confirmed that `private` schema USAGE is already granted to `authenticated` (and `service_role`), while `anon` does not have USAGE. The ledger must therefore **not revoke schema USAGE globally**, which could break existing private-schema functions. Its own table must revoke all row privileges from PUBLIC/anon/authenticated, grant only service_role, and keep RLS enabled. Public RPC wrappers remain SECURITY INVOKER and EXECUTE is revoked from PUBLIC/anon/authenticated and granted only to service_role. The disposable fixture now mirrors this exact schema-usage distinction and separately asserts that end-user roles cannot select, insert, update, or delete ledger rows.

## WhatsApp provider receipt capture (2026-12-29)

The fake-provider boundary now parses the successful WhatsApp Cloud API response and returns `messages[0].id` as `messageId` for later ledger persistence. A successful HTTP response with an empty or malformed body remains recorded as accepted with a null message ID; it is not reclassified as a failed send. Provider rejection classification remains unchanged. The regression suite covers both a valid provider receipt and a malformed success body. This change is confined to the testable provider boundary and does not connect the destination ledger to the live dispatcher or send real WhatsApp messages.
