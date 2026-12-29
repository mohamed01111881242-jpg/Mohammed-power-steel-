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
