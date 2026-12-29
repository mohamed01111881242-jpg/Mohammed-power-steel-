# Maaref notification dispatcher — operational audit

Date: 2026-12-29

## Scope and safety

Read-only review of the active Supabase project `llkxjglbxxsrhagjfhqx`, the deployed Edge Function `maaref-notification-dispatcher`, and the PR #80 feature-branch copy. No notification was sent, no queue row or preference was changed, and no function or migration was deployed.

## Production facts observed

- Edge Function: `maaref-notification-dispatcher`, ACTIVE, deployed version 11, `verify_jwt=true`.
- Production code authenticates dispatch calls using a verified Supabase service-role JWT with project/ref/expiry claims, or the configured dispatch shared secret. The authenticated `get-config` action validates a user session before returning the public VAPID key.
- Active cron: `maaref-notification-dispatch-every-minute`, job ID 2, schedule `* * * * *`.
- Queue table columns include `status`, `attempts`, `next_attempt_at`, `last_error`, `sent_at`, and `created_at`; there is no `updated_at`/lease timestamp column.
- Current queue snapshot: 44 rows total, all `skipped`; 22 Push and 22 WhatsApp. All have `attempts=1` and `last_error IS NULL`. No pending, processing, sent, or failed rows appeared in the status aggregation at the time of inspection.
- The skipped records span 2026-12-02 through 2026-12-15. This snapshot does not establish delivery to a device or WhatsApp recipient.

## Existing safeguards confirmed in production source

- Push is skipped when `push_enabled=false`, and when no push subscription exists.
- WhatsApp is skipped unless enabled, a phone number is present, and `whatsapp_consent_at` is recorded.
- Expired Push endpoints returning HTTP 404/410 are removed.
- Transient dispatch errors are retried with exponential minute backoff and become `failed` after five attempts.
- Dispatch claims are conditional on `status='pending'`, preventing two workers from claiming the same row through the same transition.

## Findings to fix before relying on delivery

1. **Stale processing recovery:** the worker changes a job to `processing` before sending. If the invocation terminates after the claim, no lease expiry/recovery is visible in the current implementation. Since the table has no `updated_at`, use `next_attempt_at` as a lease deadline (set it to now + a bounded lease on claim), and atomically return expired `processing` rows to `pending` before scanning.
2. **Unknown channels:** the current control flow only has Push and WhatsApp branches, then marks the job `sent`. An unexpected channel must instead fail closed and enter the retry/terminal-failure path.
3. **Partial Push fan-out:** if one subscription succeeds and a later subscription fails, retrying the job can send a duplicate Push to the already-successful endpoint. This needs an explicit per-subscription delivery/idempotency design or a documented at-least-once guarantee.
4. **Database write errors:** status updates after claim/send/skip are not consistently checked. A failed persistence write can make the returned counters misleading or leave a job in the wrong state; check and surface each update error.
5. **Branch drift:** the PR #80 copy of `supabase/functions/maaref-notification-dispatcher/index.ts` does not match deployed version 11. In particular, the branch copy uses a direct service-role bearer-token string comparison and lacks the production JWT-claims validation and `auth-check` action. Do not deploy the branch copy over production without first reconciling it with the deployed implementation.

## Required validation before deployment

- Add automated tests for preference opt-outs, WhatsApp consent, no subscription, unknown channel, retry/backoff, five-attempt terminal failure, expired processing lease recovery, duplicate concurrent claims, and partial Push fan-out behavior.
- Keep tests isolated with fake providers; do not send real Push or WhatsApp messages.
- Reconcile the feature-branch source with deployed version 11 and review auth behavior before any deployment.
- Verify a controlled test recipient and Android background behavior separately; CI/mock tests cannot prove real delivery or background sound.
- No production migration, function deployment, cron modification, or preference change is authorized by this audit.


## Feature-branch remediation — 2026-12-29

The feature-branch dispatcher was reconciled to the exact deployed version 11 source first, preserving the production JWT-claims/ref/expiry validation, shared-secret path, `get-config`, and `auth-check` behavior. The following defensive changes were then made on the feature branch only:

- `next_attempt_at` now serves as a five-minute processing lease when a job is claimed.
- Expired processing jobs with fewer than five attempts are returned to `pending`; expired jobs already at the five-attempt limit become `failed`.
- Unknown channel values throw an error and enter the retry/terminal-failure path; they can no longer fall through to `sent`.
- Critical claim, preference-read, skip/defer, expired-subscription cleanup, sent-state, and failure-state database errors are checked and surfaced.
- Added `tests/notification-dispatcher.test.mjs` with static regression assertions for the authentication boundary, lease recovery, retry cap, unknown-channel fail-closed behavior, opt-outs/consent, and checked queue writes.
- Added `.github/workflows/notification-dispatcher-guard.yml` to run those assertions on relevant changes.

Commits:
- `95ab6d10a36b84edc2f0da43ec454ae820500541` — reconcile production dispatcher and add initial lease/fail-closed handling.
- `123c1ea1888eed3cc760f50795201a717def8009` — enforce five-attempt ceiling during lease recovery.
- `c9fffb7b70ea91dbc27540a460f1fbd412484033` — add static safety-contract tests.
- `e580cd247dfd2b10598606563ef34772408b77ea` — add dedicated CI workflow.
- `246b01085aa4cdf472c1c410bc23272b67465e89` — check claim, preference, and expired-subscription cleanup errors.

## Remaining limitations

- GitHub Actions had not yet returned a run for the new workflow at the time of this update; the test suite is therefore committed but not yet reported green.
- These are static source-contract tests, not a mocked end-to-end test of Supabase query behavior or provider delivery.
- Push fan-out remains at-least-once: if one subscription accepts a push and a later subscription fails, a retry can deliver the first endpoint again. The notification tag is stable, but endpoint-level exactly-once delivery is not guaranteed.
- A successful external send followed by a failed database status update can also be retried after lease expiry. True exactly-once delivery requires a durable per-endpoint/provider idempotency ledger and provider support; it is not claimed here.
- No production function, cron, queue row, preference, migration, or external provider was changed or invoked. The feature branch is not approved for deployment until CI, code review, and a separately authorized rollout.


## Follow-up verification — 2026-12-29

- GitHub Actions run #5 for `Notification dispatcher safety contract` completed successfully: run ID `52560984052`.
- Added three more static regression checks for atomic compare-and-set claims (only pending rows can be claimed), bounded FIFO scanning (maximum 80 due jobs), and WhatsApp deferral without consuming a retry attempt.
- Read-only production schema inspection confirmed `next_attempt_at` is `NOT NULL` with default `now()`, and `attempts` is `NOT NULL` with default `0`. This closes the null-lease concern for existing rows at the schema level.
- The expanded test run #6 (commit `a175ffa26b479200f4423daad6615d88bd01cacf`) completed successfully: run ID `52561390412`. All ten static contract tests passed.
- No production data, schema, function, cron, secrets, or provider settings were changed.


## Delivery idempotency boundary

A read-only production schema check found only the existing notification jobs, notifications, preferences, and Push subscriptions tables; no per-endpoint delivery ledger exists. The current worker therefore remains at-least-once for multi-subscription Push fan-out and for the send-success/database-update-failure window. A safe exactly-once improvement requires a reviewed ledger keyed by (notification_id, channel, destination identity), unique constraints, retention/cleanup policy, restricted RLS/service-role access, and a claim/send state machine that records each destination independently. This is intentionally a design requirement only: no table or migration was created or applied, and no delivery semantics are represented as exactly-once.


## Expanded follow-up — per-destination ledger design and CI

- Added `docs/NOTIFICATION_DELIVERY_LEDGER_DESIGN.md` as a non-executable design gate for per-destination delivery records, deterministic idempotency keys, restricted access, bounded retries, and ambiguous-provider-outcome handling.
- Added `tests/notification-delivery-ledger-model.test.mjs` with 14 Node reference-model tests covering stable destination keys, per-device separation, atomic claim behavior, leases, retries, terminal failure, duplicate completion, and the important ambiguous-timeout `unknown` state.
- Updated the GitHub Actions workflow to run both notification test files on relevant pushes and pull requests.
- Read-only production schema review found no per-destination delivery ledger. Existing jobs are unique by `(notification_id, channel)`; Push subscriptions are unique by `(user_id, endpoint)`; notification event deduplication is unique by `(user_id, event_key)`.
- Existing RLS policies were inspected for jobs, notifications, and Push subscriptions. The proposed ledger is intended for a non-exposed `private` schema with service-role-only access, subject to checking project grants and advisors before a real migration.
- The model tests are simulations, not integration tests. They do not change or import into the production Edge Function. No migration was generated/applied, and no production state was modified.


### Expanded CI result

- GitHub Actions run #14, ID `52562872953`, completed successfully after the workflow was expanded.
- The workflow ran both Node test files: **24 tests passed, 0 failed** (10 dispatcher source-contract tests + 14 delivery-ledger reference-model tests).
- This is CI validation of static contracts and an in-memory reference model. It is not a PostgreSQL integration test, a real provider test, or proof of exactly-once delivery.


## Fake-provider boundary tests — 2026-12-29

- Extracted the Push fan-out provider boundary into `supabase/functions/maaref-notification-dispatcher/delivery-runtime.mjs`. The Edge Function uses this same module, while CI injects fake send/cleanup callbacks; no network request or real push provider is used by these tests.
- Added `tests/notification-provider-fake.test.mjs` covering successful multi-device fan-out, expired 404/410 cleanup, transient provider failure after a prior accepted destination, and database cleanup failure.
- Partial fan-out failures expose the number of accepted destinations on the thrown error for diagnostics. This does **not** prevent the already-accepted destination from being resent when the existing notification job retries; the per-destination ledger remains a separate, unimplemented integration requirement.
- The workflow already watches `tests/notification-*.test.mjs` and dispatcher source paths, so these tests run in the existing notification CI job.
- No real Push/WhatsApp provider, production Supabase project, migration, cron, or queue row was touched.


## WhatsApp fake-provider coverage — 2026-12-29

- Extracted the WhatsApp Cloud API request construction into the shared provider-boundary module with an injectable `fetchImpl`; the Edge Function passes the real runtime fetch only when dispatching an enabled, consented WhatsApp job.
- Added fake-transport tests for recipient normalization, approved template/language/body parameters, path construction, provider rejection (429), and missing configuration fail-closed behavior.
- CI uses only fake credentials and an in-memory fake response; it does not call Meta or send a message.
- Provider HTTP success in these tests means only that the fake transport accepted the request shape; it is not evidence of a real WhatsApp delivery.


## Final CI verification for fake provider boundaries — 2026-12-29

- GitHub Actions run #43, ID `52564627300`, completed successfully.
- Node test suite: **31 passed, 0 failed, 0 skipped**. This includes the existing 24 dispatcher/ledger contract tests, four fake Push provider tests, and three fake WhatsApp provider tests.
- The disposable PostgreSQL ledger fixture and concurrency test also completed successfully in the same run (`POSTGRES_LEDGER_ASSERTIONS_OK`, `CONCURRENT_CLAIM_OK winner_count=1`).
- These checks validate the test fixture, provider request boundaries, and current static contracts. They do not apply the proposed ledger to production, do not exercise a real Supabase Edge Function deployment, and do not establish real Push/WhatsApp delivery.
