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


## Candidate backend fix added (not applied)

A draft migration has been added on the support review branch:
`supabase/migrations/20261229100000_enforce_current_support_department_access.sql`.

It introduces a private helper that checks whether the currently authenticated assignee is still an active support agent with `support.read` and current membership in the ticket department (or `all` / `general`). It re-checks this condition in:
- support queue listing;
- message reads;
- related booking context;
- assignment history;
- agent replies and status updates;
- agent transfer/release.

Support managers retain the existing `support.manage` oversight path, and requesters retain access to their own cases. The migration preserves the current function signatures, response shapes, notifications, SLA updates, and target-agent department validation.

### Required isolated regression matrix for this migration

1. Active agent assigned to matching department: queue, messages, context, history, reply, and transfer are allowed.
2. Agent loses department while ticket remains assigned: all six paths above are denied.
3. Agent becomes inactive or loses `support.read`: all six paths are denied.
4. Agent assigned to another department: denied.
5. Agent with `all` department: allowed while active and holding `support.read`.
6. Agent with `general` department: allowed according to current routing convention.
7. Support manager: existing queue-wide and oversight access remains allowed.
8. Requester: own ticket and public messages remain accessible; internal notes remain hidden.
9. Unauthorized attempts: no message, status, assignment, or audit-history mutation occurs.
10. Transfer to a target outside the ticket department remains denied.

This migration is a candidate only. It has **not** been applied to production or validated against a disposable PostgreSQL/Supabase database yet. Do not deploy until the migration chain and all positive/negative cases pass.


## Disposable PostgreSQL test harness added (2026-12-29)

A focused CI harness now exists:
- `supabase/tests/support-department-access-fixture.sql`: synthetic auth users, support staff, ticket, messages, linked service request, and assignment history.
- `supabase/tests/support-department-access-regression.sql`: positive checks for a matching agent; negative checks after department removal; checks that denied replies/transfers do not mutate data; supervisor and requester access checks.
- `.github/workflows/support-department-access-isolated.yml`: starts a disposable PostgreSQL 17 service, loads the synthetic fixture, applies only the candidate migration, and runs the regression script. It does not connect to Supabase production.

CI iteration record:
- Initial run found a fixture stub delimiter issue after the migration itself applied successfully.
- The fixture delimiter was corrected in commit `389cebbcc991da8ad463db86c0124537c8780ad3`.
- The latest run is `52411734353` and was queued at the time of this update. Do not mark the regression suite passed until this run completes successfully.


## Playwright + Chromium browser checks

Added `playwright.config.cjs` and `supabase/tests/support-ui.spec.cjs`.
The Chromium smoke tests:
- Mock Supabase auth as signed-out and verify the support workspace, team controls, and quality panel remain hidden.
- Verify the Arabic RTL support console renders and has no horizontal overflow at a 360px Android-sized viewport.
- Run against a local static HTTP server; they do not use production credentials or mutate backend data.

The disposable PostgreSQL run confirmed the synthetic fixture and candidate migration both apply successfully. The regression step then exposed a test-harness assertion attempting direct table access as the restricted authenticated role. That assertion has been replaced with a narrowly scoped SECURITY DEFINER helper inside the disposable fixture only; schema usage is granted only within that isolated test database. The corrected SQL and browser checks are queued for another CI run. Passing status is not yet established.
