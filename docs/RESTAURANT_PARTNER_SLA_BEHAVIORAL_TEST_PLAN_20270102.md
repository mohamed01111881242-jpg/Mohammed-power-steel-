# Restaurant External Delivery Partner SLA — Behavioral Test Plan

Status: partial disposable-CI coverage exists; this document is not a claim that all cases passed. No production writes were made.

## Executed evidence (PR #138 head 7a317f6, run 53223190119)
The completed pull-request CI run passed full migration replay, catalog/RLS/grant assertions, partner priority and parent-before-child lock-order contracts, runtime three-minute turn activation, waiting-turn behavior, expiry advancement, address privacy before/after activation, ten rounds of concurrent partner responses, and simultaneous acceptance with exactly one winner/offer. It also passed the bus route ACL/capacity-lock contract and the broader tenant/Auth/checkout acceptance steps.

These results are evidence only for the exact tested commit. They do not close the full matrix below. The later PR #137 documentation-only commit means the PR #138 base dependency still needs synchronization and a fresh run.

## Test environment requirements
- Disposable PostgreSQL database created from a sanitized production-shaped schema baseline.
- Replay the complete ordered migration chain, including:
  1. `20261226003200_enforce_restaurant_partner_priority_in_response_rpc.sql`
  2. `20261226010000_restaurant_delivery_partner_three_minute_sla.sql`
  3. `20261226020000_serialize_restaurant_delivery_partner_responses.sql`
- Use dedicated fixture organizations, users, service requests, route coverage, quotes, and courier assignments. Never use production customer or courier records.
- Set a controllable clock strategy for timeout tests; avoid sleeping three minutes in every test. If the implementation cannot support deterministic clock control, run one real-time end-to-end timeout test separately.
- Execute `supabase/tests/restaurant_delivery_partner_sla_catalog_assertions.sql` after migration replay.

## Required behavioral cases

| ID | Scenario | Expected result / invariant |
|---|---|---|
| SLA-01 | Two eligible companies, different priorities | Only the lowest numeric priority gets an active turn; later company receives `waiting_turn`. |
| SLA-02 | Equal priority companies | Stable FIFO tie-break by `created_at`, then dispatch UUID. |
| SLA-03 | Earlier company lacks pickup coverage | It does not block a later company that covers pickup. |
| SLA-04 | Intercity earlier company lacks destination coverage | It does not block a later company covering both endpoints. |
| SLA-05 | Active partner does not respond before deadline | Only that active pending dispatch becomes `expired`; next eligible partner gets a fresh three-minute turn. |
| SLA-06 | Waiting partner is not yet active | No deadline is assigned and it cannot accept early. |
| SLA-07 | Active partner rejects | Rejected partner is terminal; next eligible partner's clock starts immediately. |
| SLA-08 | Active partner accepts with valid unexpired quote | Exactly one accepted dispatch and one corresponding offer exist; other pending dispatches are cancelled. |
| SLA-09 | Quote missing or expired | Acceptance fails without creating an offer or changing dispatch to accepted. |
| SLA-10 | Maaref free courier assignment is active | Company SLA clock is not started and company acceptance cannot bypass free-courier precedence. |
| SLA-11 | Two companies accept simultaneously | Parent-row serialization yields at most one accepted dispatch and at most one offer. No deadlock. |
| SLA-12 | Same company submits response twice | Second call is idempotent in effect; no duplicate offer or ledger side effect. |
| SLA-13 | Unauthenticated / non-manager / wrong company caller | RPC denies access and reveals no dispatch or address data. |
| SLA-14 | Waiting/expired/accepted partner lists requests | Pickup and dropoff address/coordinates are visible only for the active unexpired turn; hidden otherwise. |
| SLA-15 | Cron runs repeatedly | Refresh is safe to repeat; no duplicate active turn, deadline extension, or double expiration. |
| SLA-16 | Cancelled/completed request | SLA refresh does not activate another partner or expose it as actionable. |

## Concurrency procedure
1. Seed one delivery request with two eligible pending partner dispatches and valid quotes.
2. Open two independent database sessions authenticated as managers of different companies.
3. Start both acceptance RPC calls concurrently behind a barrier.
4. Assert one accepted dispatch maximum, one offer maximum, all remaining pending dispatches cancelled, and no deadlock.
5. Repeat with one accept and one reject; verify the committed state is deterministic and no partner can skip priority.
6. Repeat while the SLA refresher holds/requests the parent lock to verify consistent lock order.

## Evidence to capture
For every case, save:
- fixture identifiers (synthetic only),
- SQL test output,
- final dispatch rows,
- offer rows,
- function execution role and grants,
- relevant PostgreSQL lock/deadlock output,
- cron job execution history and errors.

## Exit criteria
- Catalog assertions pass.
- All SLA-01 through SLA-16 pass.
- Concurrency procedure passes repeatedly under load.
- No public/anon execution path can invoke private helpers.
- Address privacy is proven for each turn state.
- Migration replay is clean from an empty disposable database and from the approved sanitized baseline.

## Additional behavioral assertions added after the earlier passing CI run

The current review branch now contains additional disposable-CI assertions, pending a fresh run on the exact latest head:
- SLA-09: active partner acceptance without a valid company quote must fail closed, leave the dispatch pending, and create no offer. The current assertion also guards the implementation's `quote_expires_at > now()` filter; a dedicated stale-row runtime fixture is still outstanding.
- SLA-14: a waiting partner is absent from the actionable inbox; an expired partner is removed from the actionable inbox; the next partner sees exact locations only after its own turn begins.
- SLA-16: a completed request is not reactivated and is absent from the partner inbox.

These are newly added assertions, not yet counted as passed until the current-head workflow completes.

## Latest branch-only fixes and added assertions (pending exact-head replay)

- Cancellation/completion now terminalizes every pending company dispatch and clears its SLA clock. This was added after CI exposed a stale pending turn on a cancelled parent request.
- The SLA-16 assertion now checks that no pending dispatch remains, terminal dispatches have no live clock, and the request disappears from the partner inbox.
- SLA-10 now checks the Maaref-courier-first rule at the SLA boundary: an active platform-courier offer blocks company response clocks; removing that active assignment allows the eligible company queue to resume.
- These latest assertions are not counted as passed until a full replay completes on the exact current branch head.

## Latest follow-up assertions (pending exact-head replay)

- SLA-09b now inserts an actually expired company-specific route quote (with a valid historical creation time) and invokes the authoritative response RPC. It must reject the stale row and create no offer; this is a runtime assertion, not source inspection alone.
- SLA-10 now prepares a real eligible restaurant-food delivery child request: ready parent food order, linked restaurant operation, valid pickup/dropoff route snapshot, and an accepted Maaref platform-courier assignment. It first asserts the dispatcher returns `platform_assignment_active`, then verifies company clocks remain stopped. After removing the platform assignment, it verifies the eligible company queue resumes.
- These assertions replace the earlier weak fixture, which could have returned `not_eligible` and made the courier-precedence assertion vacuous.
- Latest code head containing these stronger tests: `324f49daf6ad5fa638b79c8f880e4301ad9e7ec4`; full replay [53265083011](https://github.com/mohamed01111881242-jpg/Mohammed-power-steel-/actions/runs/53265083011) is pending. No result is claimed yet.

## Still open after the passing CI run
- SLA-02: equal-priority FIFO tie-break (created_at then dispatch UUID).
- SLA-03/04: pickup and both-endpoint intercity coverage edge cases.
- SLA-07: explicit rejection advances the next eligible partner immediately.
- SLA-08: successful acceptance with a valid unexpired quote.
- SLA-09: a missing-quote fail-closed behavioral assertion is added but awaits current-head CI; a dedicated stale-quote runtime fixture remains open.
- SLA-10: free Maaref courier precedence with active assignment.
- SLA-12: same-company repeated response idempotency and no duplicate offer/ledger effects.
- SLA-13: unauthenticated, non-manager, and wrong-company authorization matrix.
- SLA-14: new waiting/expired inbox privacy assertions await current-head CI; accepted/cancelled state privacy still needs dedicated coverage.
- SLA-15: repeated scheduler refresh does not extend deadlines or duplicate transitions.
- SLA-16: cancelled/completed requests never activate another partner.
- Cron operational proof: actual execution history, errors, and scheduler role behavior.
- Production-shaped baseline replay and migration/function/ACL reconciliation.
- Backup availability and a separately executed restore drill.

Until these exit criteria are met, the three migrations remain unapproved for production.
