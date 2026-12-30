# Maaref Qafla and Delivery Handoff Runtime Test Matrix — 2026-12-30

## Purpose and safety boundary

This document defines the next executable runtime test batch for Qafla approved actions and delivery handoff. It is a test specification only. It does not change application code, production data, secrets, external provider state, or production migrations.

All scenarios must run against a disposable Supabase/PostgreSQL environment with synthetic users, tenants, requests, assignments, storage objects, and mocked notification/provider adapters. Do not run the scenarios against production.

## Gate 0 — fixture and environment prerequisites

Before running any scenario, the test harness must:

1. Build the complete disposable schema from the exact migration chain and separately record any externally provisioned baseline objects. A test must fail closed if a required object is supplied only by an undocumented bootstrap.
2. Create at least two tenants, two customer identities, two couriers, and two independent admin/reviewer identities. Keep tenant membership and role assignments explicit.
3. Create synthetic service requests and delivery assignments for both `company` and `platform` sources. Include a child delivery request with a parent request.
4. Create private `courier-handoff-proofs` storage objects using the exact expected path format: `<courier-user-id>/<assignment-id>/<filename>`.
5. Provide deterministic test-only clock control or bounded expiry fixtures, and a notification adapter that can fail before enqueue, after enqueue, or on delivery.
6. For Qafla, use a mocked Meta/provider adapter that can return accepted, rejected, timeout-before-acceptance, and timeout-after-acceptance outcomes. No real Meta requests are permitted.
7. Capture SQLSTATE, returned JSON, affected row counts, audit events, notification queue rows, and mock provider call counts for every scenario.

If any prerequisite is missing, mark the suite BLOCKED rather than synthesizing a production baseline.

## Delivery handoff — runtime scenarios

| ID | Setup / action | Required result |
|---|---|---|
| DH-01 | Authenticated assigned courier requests a code for an assignment in `heading_to_customer` | One active code record is created; only the requester is targeted by the mocked notification |
| DH-02 | Unassigned courier requests a code | Rejected; no code or notification created |
| DH-03 | Assigned courier requests a code while assignment is not `heading_to_customer` | Rejected; no code or notification created |
| DH-04 | Valid six-digit code, valid private photo object, valid signature JSON, and valid GPS for company assignment | Exactly one proof is persisted; code is consumed; assignment and expected request records transition to delivered/completed; one event and one notification are queued |
| DH-05 | Repeat DH-04 with platform assignment | Same invariants, using platform assignment/event tables |
| DH-06 | Reuse a consumed code | Rejected; no second proof, event, status change, or notification |
| DH-07 | Use expired code | Rejected; no proof or state change |
| DH-08 | Use wrong code, wrong courier, wrong assignment, or mismatched requester | Rejected; no proof or state change |
| DH-09 | Omit photo, use another courier's storage path, or reference a missing object | Rejected; no proof or state change |
| DH-10 | Invalid/empty signature JSON, too-short signature text, invalid coordinates, or malformed code | Rejected; no proof or state change |
| DH-11 | Two concurrent submissions using the same code and assignment | At most one succeeds; exactly one proof/event/notification; the other is rejected |
| DH-12 | Notification enqueue fails after proof and assignment writes are attempted | Transactional behavior is explicit: either the whole transaction rolls back, or a durable outbox/reconciliation record exists. Never silently report success with missing notification state |
| DH-13 | Request is `open` with no accepted offer, then valid proof is submitted | Record actual behavior and compare with `complete_service_request` contract; do not assume the two completion paths are equivalent |
| DH-14 | Request is `in_progress` with accepted offer, then valid proof is submitted | Confirm expected completion and parent/child state transitions |
| DH-15 | Parent and child requests have mixed states | Only the intended rows transition; unrelated or terminal states remain unchanged |
| DH-16 | Cross-tenant courier attempts to submit proof against another tenant's assignment | Rejected with no information disclosure or mutation |

### Delivery assertions

- A successful call must have exactly one proof row for the assignment/source pair and exactly one delivered event.
- A failed call must leave no partial proof, consumed code, assignment transition, request transition, or notification unless an explicitly designed durable outbox records the pending side effect.
- Concurrent requests must be serialized by row locks and must not create duplicate proofs.
- The test must specifically resolve the currently documented difference: `submit_delivery_handoff_proof` updates service requests in `open` or `in_progress`, while `complete_service_request` requires `in_progress`, an accepted offer, and an authorized customer organization role. Do not alter this behavior until DH-13 and DH-14 establish the actual runtime contract.

## Qafla — approved-action runtime scenarios

| ID | Setup / action | Required result |
|---|---|---|
| QA-01 | Unauthenticated caller attempts execution | Rejected; provider mock not called |
| QA-02 | Authenticated user from another tenant attempts execution | Rejected; provider mock not called |
| QA-03 | User without the required role attempts execution | Rejected; provider mock not called |
| QA-04 | Request is not approved, has no reviewer, or tenant membership is inactive | Rejected; provider mock not called |
| QA-05 | Valid approved request is executed | Atomic claim from approved to executing precedes exactly one provider call; result and provider reference are recorded |
| QA-06 | Two workers concurrently execute the same approved request | Exactly one worker claims it; at most one provider call |
| QA-07 | Mock provider rejects before accepting | Persist a distinguishable `failed_before_send` outcome; no automatic retry unless the provider contract proves safe idempotency |
| QA-08 | Network fails before provider acceptance can be established | Persist `outcome_unknown`; no automatic retry |
| QA-09 | Provider accepts, then client times out | Persist `outcome_unknown` pending read-only reconciliation; no second send |
| QA-10 | Provider accepts but local result persistence fails | Preserve a reconciliation marker and provider attempt/reference where possible; never resend blindly |
| QA-11 | Approval/audit update fails after provider acceptance | Preserve the external outcome and a repairable local audit gap; no resend |
| QA-12 | Reconciliation sees provider acceptance | Mark executed using verified provider evidence, without calling the provider send endpoint again |
| QA-13 | Reconciliation cannot determine provider outcome | Keep manual-review state; do not guess success/failure or retry |
| QA-14 | Unrelated `public.ai_action_approvals` record exists but no matching Qafla approval exists | Reject; do not treat the two approval stores as interchangeable |

### Qafla assertions

- Provider mock call count is zero for all authorization failures.
- The claim transition is atomic and occurs before the external side effect.
- Each logical action has a stable attempt identifier and records any provider reference returned.
- `failed_before_send`, `outcome_unknown`, and `executed` are distinguishable persisted outcomes.
- No retry occurs for ambiguous outcomes because the provider may already have accepted the action and no documented provider idempotency guarantee is established.
- Reconciliation is read-only with respect to the provider send operation; ambiguous outcomes remain manual-review cases.

## Execution and evidence format

For each test ID, attach:
- disposable database identifier and schema/migration revision;
- fixture IDs (synthetic only);
- exact RPC/action invoked and sanitized arguments;
- expected and actual result;
- before/after row snapshots for affected records;
- event, audit, outbox, and provider-mock call counts;
- PASS / FAIL / BLOCKED with concise reason.

The suite is acceptable only when all required scenarios pass in the disposable environment, no scenario uses live provider credentials, and no test relies on production-only objects that are absent from authoritative source history.

## Explicitly out of scope

- Applying migrations or schema changes to production.
- Renaming historical production migrations.
- Sending WhatsApp/Meta messages or any other external action.
- Creating real customer/courier assignments.
- Marking the platform production-ready based solely on static catalog checks.


## CI harness discovery — 2026-12-30

The repository already contains a proven pattern for disposable PostgreSQL runtime tests:
- `supabase/tests/restaurant-delivery-real-concurrency-fixture.sql` seeds synthetic users, organizations, memberships, requests, and delivery dispatch rows.
- `supabase/tests/restaurant-delivery-real-concurrency.sh` invokes actual RPCs from two independent local PostgreSQL sessions and asserts the persisted result.
- `supabase/tests/restaurant-delivery-partner-sla-runtime.sh` runs deterministic SQL assertions against the local Supabase database container.

This is a suitable *harness pattern*, not a reusable Qafla/handoff fixture: its schema and entities are specific to restaurant delivery. The current repository workflow inventory does not expose a dedicated Qafla/handoff runtime workflow, and the current PR head has no associated `pull_request` workflow run. Therefore this matrix remains a specification and has not been executed.

### Required next implementation gate

Before adding a runtime shell script or CI workflow, inspect and verify the authoritative source definitions for:
1. `delivery_handoff_codes`, `delivery_handoff_proofs`, both assignment tables, both event tables, the private storage bucket/policies, and the notification queue routine.
2. The exact Qafla approval table, execution Edge Function, provider adapter boundary, and reconciliation persistence.
3. Required auth/storage schemas and triggers supplied by the local Supabase baseline.

The test fixture must be built from those verified definitions and existing fixture conventions. Do not create guessed shadow tables or stub security-sensitive routines: doing so could make a passing test prove only the fixture rather than the product behavior. Once the authoritative schema is complete, split execution into a delivery runtime job and a Qafla mocked-provider job so one blocked domain does not cancel evidence for the other.


## Authoritative-source audit — 2026-12-30

### Delivery handoff source definitions found

The repository contains these authoritative source files:
- `supabase/tests/fixtures/main-replay-bootstrap/20261204005113_delivery_handoff_otp_proof_and_status_guard.sql`: initial definitions for `delivery_handoff_codes` and `delivery_handoff_proofs`, including unique assignment/source constraints and RLS.
- `supabase/migrations/20261201200000_secure_delivery_handoff_details.sql`: private customer contact/address table and access RPC.
- `supabase/migrations/20261201210000_delivery_courier_dispatch.sql`: company assignment and event table definitions.
- `supabase/migrations/20261206010000_courier_private_handoff_proofs.sql`: private storage bucket, upload/read/delete policies, and proof RPC baseline.
- `supabase/migrations/20261213143000_allow_delivery_handoff_to_individual_requester.sql`: individual requester and assigned-courier access rule for handoff details.
- `supabase/migrations/20261213151500_enforce_customer_geofence_on_handoff_proof.sql`: 150m customer geofence trigger.
- `supabase/migrations/20261213151700_fix_delivery_handoff_customer_identity.sql`: current code/proof RPC definitions on this branch; child request resolves to parent requester and completion updates parent and child when their status is open/in_progress.

These sources are enough to design fixture cases, but not enough to claim the entire disposable schema is reproducible: the assignment tables, auth/storage baseline, organization/request tables, notification routines, platform assignment/event definitions, and their dependencies must all be available in the replay chain. The current replay preflight blockers described in the migration recovery plan still prevent a trustworthy full-chain execution.

### Qafla source gap and execution boundary

The repository contains `supabase/functions/qafla-execute-approved-action/index.ts` and `docs/QAFLA_SETUP.md`, but the recursive repository tree on this branch does not contain a migration defining the `qafla` schema, `qafla.ai_approval_requests`, `qafla.tenant_members`, `qafla.conversations`, `qafla.channels`, or `qafla.messages`. The Edge Function expects these objects to exist and uses the authenticated client in the `qafla` schema.

The execution function currently calls Meta through a direct `fetch` to a Graph API endpoint; there is no injectable provider adapter in the function. A safe mocked-provider test therefore needs a deliberate test seam or an isolated local HTTP interception mechanism, plus authoritative Qafla schema provisioning source. Neither is present in the inspected source set. Do not call this function with production secrets or real Meta channels for testing.

### Runtime safety observations to test, not silently change

- Handoff proof inserts are protected by assignment and code row locks, and unique proof-per-assignment/source constraints. Concurrent tests should still prove the actual behavior and notification count.
- The latest proof RPC resolves the parent request and requester, then updates both the delivery request and parent request when each is in `open` or `in_progress`. The trigger also enforces a 150m customer geofence. Tests must include parent/child mixed terminal states and ensure only eligible rows change.
- Qafla claims an approved action by changing `execution_status` to `executing` before the external call. A thrown network error can leave the row in `executing`; this is fail-closed but requires manual/reconciliation handling.
- After a successful provider response, message insertion and final approval-state update are separate database calls. The code records a local logging gap when message insertion fails, but does not expose an injectable deterministic failure point. A test must simulate these failures without sending a real message.

### Gate decision

Delivery: source-grounded fixture design can proceed, but executable runtime suite remains blocked until a complete disposable migration baseline is available.

Qafla: executable runtime suite remains blocked until the missing schema provisioning source and a provider mock seam are supplied. No guessed shadow schema, real provider call, or production secret is permitted.


## Executable fixture contract checklist — derived from the current Edge Function

The following is a dependency checklist extracted from `supabase/functions/qafla-execute-approved-action/index.ts`. It is **not** a proposed replacement schema and must not be implemented as guessed tables.

### Qafla relations and fields read or written

| Relation | Fields directly referenced by the function |
|---|---|
| `ai_approval_requests` | `id, tenant_id, status, reviewed_by, proposed_action, execution_status, execution_error, executed_at` |
| `tenant_members` | `tenant_id, user_id, member_role, status` |
| `conversations` | `id, tenant_id, external_thread_id, customers(phone), channels(id, provider, external_account_id, credential_ref, connection_status), last_message_at, updated_at` |
| `messages` | `tenant_id, conversation_id, direction, created_at, content_type, body, provider_message_id, delivery_status, metadata` |
| `ai_action_log` | `tenant_id, actor_type, action_type, summary, details, outcome` |

Additional prerequisites:
- Authenticated Supabase users and JWT verification.
- PostgREST schema exposure and grants for schema `qafla`.
- Foreign keys/relationship metadata required by the nested `customers(phone)` and `channels(...)` select.
- A connected channel record with a credential reference; test credentials must be fake and isolated.
- A deterministic provider boundary that captures the HTTP request without contacting Meta.
- Deterministic failure injection for provider timeout, provider rejection, message insert failure, and final approval update failure.

### Minimal safe provider seam proposal (not implemented)

Refactor the direct Meta `fetch(endpoint, ...)` behind a small function accepting an injected transport in tests and defaulting to native `fetch` in production. Tests must supply a local in-memory fake transport and assert:
1. Exactly one outbound attempt after atomic claim.
2. Concurrent invocations produce one successful claim.
3. Timeout/connection-reset after request dispatch is recorded as `outcome_unknown` (or an equivalent explicit reconciliation state), not blindly retryable.
4. A definite provider rejection is distinguishable from an unknown outcome.
5. Provider success followed by local message insert failure is recorded as sent-but-unlogged and never re-sent.
6. Provider success followed by final state update failure is surfaced for reconciliation and never automatically re-sent.

Do not implement this seam until the repository's intended execution-state model and source schema are confirmed. The current function only uses `pending | failed | executing | executed`; introducing a new state such as `outcome_unknown` requires a verified database constraint/transition update and a product decision.

### Evidence still required from the project owner/repository history

- Original Qafla schema migration or authoritative schema export, including constraints, indexes, RLS, grants, triggers, and relationships.
- Confirmation of the migration source location if Qafla schema is provisioned outside this repository.
- Confirmation whether the current `failed` execution state is intended to permit retry after all provider errors. Current code does allow retry from `failed`, which is unsafe if a network failure occurred after Meta accepted the message.
- Approved semantics for ambiguous provider outcomes and manual reconciliation.

Until these items exist, do not generate a fabricated migration or mark Qafla runtime tests as executable.


## Delivery dispatch source verification — additional concrete assertions

The full source of `supabase/migrations/20261201210000_delivery_courier_dispatch.sql` and `supabase/migrations/20261206010000_courier_private_handoff_proofs.sql` was inspected. These are authoritative definitions for the **company-courier** path in this repository (they do not establish the separate platform-courier schema).

### Assignment and courier response

- A delivery request must be `request_type='delivery'` and have an accepted offer from an organization whose `account_type='delivery_company'`.
- Assignment is serialized by locking the service request and the courier membership row.
- A courier is limited to two active assignments in `accepted | heading_to_pickup | picked_up | heading_to_customer`.
- An offer expires after 45 seconds. A late response changes the assignment to `declined` and records an `expired` event.
- Only the assigned courier may accept/decline or update the assignment.
- Allowed progression is:
  `accepted → heading_to_pickup → picked_up → heading_to_customer → delivered`.
  Failure is permitted from accepted, heading_to_pickup, picked_up, and heading_to_customer.
- Customer handoff details are withheld from the assigned courier until pickup; after pickup, the courier may retrieve them.

### Proof-of-delivery constraints

- The private storage bucket is `courier-handoff-proofs`, with an 8 MiB limit and JPEG/PNG/WebP allowlist.
- The proof requires the assigned courier, an active `heading_to_customer` assignment, a six-digit unexpired unused code, a stored photo in the courier/assignment-specific folder, a non-empty JSON signature, recipient name, and valid GPS coordinates.
- The proof row is unique per `(assignment_source, assignment_id)`.
- Successful company-courier proof changes the assignment to `delivered`, records an assignment event, and attempts to complete the associated service request and queue a customer notification.
- The current source has a 150m customer geofence guard in a later migration; the test must also exercise missing/poor-accuracy GPS and boundary distances using the exact trigger definition, not assume that coordinate validity alone is sufficient.

### Runtime cases promoted from generic scenarios

1. Assignment denied when no accepted delivery-company offer exists.
2. Assignment denied to a non-member or a courier already at the two-active-task limit.
3. Concurrent assignment/acceptance cannot exceed the two-task limit.
4. Expired 45-second offer is declined and emits exactly one expiry event.
5. Non-assigned courier cannot read handoff details or mutate assignment state.
6. Handoff details remain hidden before pickup and become available after pickup.
7. Invalid status transitions are rejected without event insertion.
8. Proof rejects wrong courier, wrong source, wrong assignment, wrong/expired/used code, missing photo, foreign storage path, malformed signature, and invalid coordinates.
9. Duplicate proof for the same assignment is rejected.
10. Successful proof creates one proof, consumes the code, records the delivered event, updates assignment/request state, and queues one notification.
11. Parent/child request cases verify which request identity is completed and notified; do not assume the parent and child are interchangeable.

### Remaining boundary

The migration references `platform_delivery_assignments` and `platform_delivery_events`, but their authoritative CREATE TABLE definitions remain missing from the replay source set identified by the preflight. Company-courier tests can be based on the definitions above once the complete disposable database baseline is available; platform-courier tests must remain blocked until their source definitions are recovered.


## Recovered platform-courier schema source — verified from archived migration history

A further repository-history search found an archival recovery source on branch `feature/unified-courier-ledger-design-2026-12-27`, PR #72. Its `supabase/recovered-migrations/README.md` explicitly says these files were recovered from the live Supabase migration ledger and/or main-replay bootstrap fixtures, and that the four courier wallet/dispatch files matched the live `supabase_migrations.schema_migrations.statements` text after trimming trailing whitespace. The README also explicitly prohibits applying this archive with Supabase CLI or treating it as new migrations.

Relevant recovered definitions:
- `20261203232105_add_platform_free_courier_dispatch.sql`: authoritative CREATE TABLE definitions for `platform_courier_profiles`, `platform_courier_presence`, `platform_delivery_assignments`, `platform_delivery_dispatch_attempts`, `platform_delivery_events`, and `platform_courier_wallet_ledger`.
- `20261203232745_free_courier_wallet_and_payouts.sql`: authoritative CREATE TABLE definition for `platform_courier_payout_requests` and wallet/payout routines.
- The archive also contains follow-up wallet migrations `20261203233143` and `20261203233231`.

This closes the previously reported missing CREATE TABLE source for the six platform courier relations above, and adds the payout-request relation. It does **not** close the remaining missing sources for `platform_courier_response_metrics`, `platform_courier_operating_hours`, `platform_courier_leave_requests`, or `courier_monitoring_events`. It also does not prove a full replay baseline, because the archival files are not in the normal migration directory and their documented purpose is recovery/reference only.

### Platform courier runtime test cases now source-grounded

- Registration validates name/phone and creates a pending profile; approved profiles cannot be overwritten by the registration upsert.
- Availability requires an approved courier, location permission granted, and valid coordinates when turning availability on.
- Dispatch excludes restaurant-specific lanes, avoids active company-courier assignments, requires urgent priority or the documented age threshold, and selects an approved/recent/available courier in a matching service area.
- Each offer has a 45-second expiry and a unique attempt number; the same courier is not offered the same request twice.
- Acceptance/rejection is limited to the assigned courier; rejection triggers the next dispatch attempt.
- Only the assigned courier can advance the delivery state through the defined sequence; invalid transitions must fail.
- Admin courier approval/rejection/suspension requires platform-admin authorization; non-approved decisions disable availability.
- Wallet and payout tests must verify that pending entries and reserved payouts are excluded from spendable balance according to the recovered wallet routines, and that payout transitions follow pending → approved → paid or pending → rejected.
- Service-role-only dispatch functions must reject authenticated non-service-role invocation.

### Qafla source recovery result

Searching the repository's available Qafla-related PRs and code-search results did not expose an authoritative Qafla schema migration or schema archive. `docs/QAFLA_SETUP.md` describes product setup and user-visible behavior but is not a schema source. Qafla database fixture construction therefore remains blocked; no Qafla table definitions have been inferred or fabricated.


## Additional recovered platform-courier operating-hours and leave schema

A second source was recovered from the main-replay bootstrap fixture carried by PR #51, branch `promotion/restaurant-delivery-priority-sla-main-2026-12-26`:
`supabase/tests/fixtures/main-replay-bootstrap/20261203232612_free_courier_hours_and_leave_controls.sql`.

It provides the CREATE TABLE source for the two remaining operating-control relations:
- `platform_courier_operating_hours`: one row per courier/weekday, weekday 0–6, open/close times, off-day flag, and Cairo timezone.
- `platform_courier_leave_requests`: planned leave, emergency leave, or temporary pause; start/end timestamps; pending/approved/rejected/cancelled states; reviewer and review reason.

The same fixture defines the operational contract:
- New courier profiles are seeded with seven default operating-hour rows (09:00–02:00, Africa/Cairo).
- Saving hours requires an approved courier and exactly seven weekday entries.
- Availability is rejected outside the configured schedule or during an approved active leave.
- Dispatch selection excludes couriers outside schedule, on approved leave, and company delivery staff.
- Admin leave review is platform-admin-only; approving a currently active leave disables courier availability and sends a notification.

This closes the source gap for `platform_courier_operating_hours` and `platform_courier_leave_requests`. It does not close `platform_courier_response_metrics` or `courier_monitoring_events`; no authoritative CREATE TABLE statement for those two relations was found in the inspected PR fixtures.

### Expanded test assertions
Add disposable fixtures for all seven weekdays; overnight shifts spanning midnight; off days; exact opening/closing boundaries; approved and rejected leave; leave overlap; attempts to activate availability outside schedule; active leave disabling availability; admin-only leave review; and dispatch exclusion for leave/schedule/company-staff conditions. Preserve the Cairo timezone semantics explicitly.


## Final source-search pass for the two remaining courier relations

A further repository-wide pass checked:
- GitHub code search for the exact relation names and likely RPC/metric terms;
- commit history for courier monitoring and response-metric work;
- related courier UI/admin PRs (#21, #57) and the platform-courier archive PR (#72);
- the main-replay fixture files for platform profile/task RPCs, operating hours/leave controls, and admin courier reads.

The search surfaced historical commits describing live courier monitoring, geofence/connection monitoring, courier monitoring metrics refresh, free-courier availability, and admin courier movement/detail views. Those commit messages and UI changes are not CREATE TABLE evidence. The inspected PR #72 archive and PR #51 main-replay fixture do not contain authoritative CREATE TABLE definitions for `platform_courier_response_metrics` or `courier_monitoring_events`.

**Disposition:** both relations remain unresolved at schema-source level. Do not synthesize their columns, constraints, RLS, indexes, triggers, or test fixtures from dashboard labels or query usage. Keep the runtime matrix blocked for these paths until one of the following is obtained: the original applied migration SQL, a verified hosted schema export/catalog snapshot, or a replay fixture explicitly documented as an exact source restoration.

### Evidence boundary
The historical monitoring commits prove that monitoring UI/features were developed, not that a particular table schema was deployed. No production schema query was executed during this pass, and no live monitoring or courier workflow was exercised.
