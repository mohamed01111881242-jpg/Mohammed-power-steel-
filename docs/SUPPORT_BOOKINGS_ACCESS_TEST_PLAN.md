# Support and bookings access regression plan

Date: 2026-12-29

This is a test specification, not a claim that these tests have run. The live production database currently returned no rows for the aggregate checks of `support_cases` and `platform_admin_staff`; therefore there are no real support cases or staff assignments to use as acceptance fixtures. Do not create synthetic users or tickets in production.

## Test identities (disposable/staging only)

Create separate test identities in an isolated test environment:
- Platform owner.
- Support supervisor with `support.manage`.
- Support agent with `support.read`, assigned to one department.
- Ordinary signed-in account with no support permissions.

Never reuse a real customer's account or production personal data.

## Required positive tests

| Actor | Action | Expected |
|---|---|---|
| Owner | Read support queue, team directory, quality metrics | Allowed |
| Supervisor | Read queue including unassigned tickets, claim, transfer, release | Allowed; assignment history recorded |
| Agent | Read own assigned tickets and their permitted messages | Allowed |
| Agent | Reply publicly to own assigned ticket | Allowed; requester notification queued once |
| Agent | View assignment history for own ticket | Allowed |
| Requester | Read own ticket and public messages | Allowed |
| Requester | Reply to own open ticket | Allowed |

## Required negative tests

| Actor | Action | Expected |
|---|---|---|
| Ordinary account | Read support queue, list agents, read another user's case | Denied |
| Agent | Read unassigned queue or another agent's ticket | Denied |
| Agent | Claim an unassigned ticket | Denied under current policy; only change if a separately approved permission is implemented |
| Agent | Read another assignee's internal notes or assignment history | Denied |
| Agent | Transfer/release a ticket | Current RPC allows the assigned agent; owner must decide whether to retain this behavior. If not approved, expected denial after backend change. |
| Agent | Change ticket to resolved/closed or add internal note | Current RPC allows this for assigned agents; owner must decide whether to retain this behavior. If not approved, expected denial after backend change. |
| Agent | Read ticket outside assigned department | Must be denied if department scoping is adopted; current queue RPC does not enforce department membership on already assigned cases. |
| Any support role | Change booking price, payment, payout, settlement, customer account, or booking lifecycle | Denied; support must not mutate source booking records. |

## Test procedure

1. Provision disposable fixtures in a non-production database.
2. Run each RPC directly using each test identity, not only through the browser UI.
3. Confirm denied actions return authorization errors and do not change rows.
4. Confirm assignment history and audit entries are written only for successful authorized actions.
5. Confirm notifications are emitted only after successful transactions and are not duplicated on retry.
6. Repeat through the browser UI on mobile and desktop.
7. Inspect row-level effects before and after every negative test.

## Current known blockers

- No test staff or support-case rows were found in the production aggregate check; production is not a test fixture.
- The original support foundation and reply-notification migrations have been recovered under `supabase/recovered-migrations`; later canonical support migrations are present under `supabase/migrations`. Source recovery is no longer the blocker, but the isolated regression suite is still pending.
- Owner decisions are still required for agent self-claim, agent transfer/release, internal notes, and resolve/close rights.
- Department membership is validated during automatic routing and for transfer targets, but the live queue/message/context/history functions do not re-check the assignee's current department membership. Add a regression case: remove an agent's department after assignment and assert all ticket read paths deny access until reassignment or approved exception.
- No browser acceptance tests or isolated database tests have been run in this step.

## Release rule

Do not change production functions, permissions, or RLS until the source migration history is recovered, the owner decisions are recorded, and the negative tests pass in an isolated environment.


## Source recovery update (2026-12-29)

The support source history is now located:
- `supabase/recovered-migrations/20261213164259_unified_support_ticketing_and_assignment.sql`
- `supabase/recovered-migrations/20261213170030_notify_requesters_and_agents_of_support_replies.sql`
- Later support hardening migrations are in `supabase/migrations`.

Core live RPC definitions were compared with the recovered/canonical source. The live queue is manager-wide and assignee-only for ordinary agents; claiming requires `support.manage`; transfers validate the target department. A remaining regression target is stale assignment access after an agent loses department membership.
