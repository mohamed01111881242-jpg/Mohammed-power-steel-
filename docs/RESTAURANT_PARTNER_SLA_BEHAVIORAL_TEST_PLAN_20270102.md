# Restaurant External Delivery Partner SLA — Behavioral Test Plan

Status: test design only. No production writes. No fixtures or runtime assertions have been executed by this document.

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

Until these exit criteria are met, the three migrations remain unapproved for production.
