# Sports Booking Gap Assessment and Phase 1 Plan

Date: 2026-12-25
Target branch: `reconcile/main-dev-safety-2026-12-24`

## Executive decision

Build the sports-field booking pilot first, but do not expose it as a live booking product yet. Reuse Maaref identity, organization membership, notification, and workspace foundations where they fit. Do not reuse the generic service-request/offer flow as the booking engine: that flow is request-and-quotation oriented, not slot inventory with exclusive time reservations.

## Verified repository findings

- The customer launch surface currently declares its initial scope as restaurant, courier delivery, and bus booking; its visible sector cards expose those three only.
- The customer navigation links to bus booking, but no sports/field booking customer page or sports-specific booking route was found in the current development branch tree.
- The provider workspace is organized around matched service requests, offers, negotiation, and delivery-company operations. No sports venue schedule, court inventory, or appointment calendar surface was found in the reviewed provider page.
- The repository tree contains bus booking pages and bus booking migrations, but no sports/court/field booking page or sports-specific booking migration.
- Existing `service_requests` and offer lifecycle can support discovery/quotation workflows, but cannot by themselves guarantee exclusive reservation of a field/time slot.
- No live database changes, migrations, or customer-visible links were made as part of this assessment.

## Phase 1: sports-field pilot scope

Pilot one venue with multiple bookable resources (fields/courts), without online payment.

### Customer journey
1. Browse verified venues and see location, photos, sport type, field/court features, and operating hours.
2. Choose a venue and a specific field/court.
3. Choose date, start time, and duration from server-confirmed availability.
4. See the full price and cancellation/deposit terms before submitting.
5. Create a pending reservation and receive a reference.
6. Receive confirmation, rejection, cancellation, or change notifications.
7. View and cancel eligible reservations under the venue's policy.

### Venue operator workspace
- Venue profile and verification status.
- Branches and individually bookable resources.
- Weekly opening hours, exceptions, closures, and maintenance blocks.
- Slot duration and buffer rules.
- Pricing by resource, duration, weekday, and peak/off-peak period.
- Reservation queue with confirm/reject/cancel actions and reason capture.
- Staff roles limited to their venue/branch.
- Basic occupancy and reservation reports.

### First release exclusions
- Online payment gateway and automatic refunds.
- League/tournament brackets and team registration.
- Dynamic demand pricing.
- Multi-venue marketplace settlement.
- Public real-time location tracking of players.

## Required data and transaction design

A dedicated booking model is required; exact table names and columns must be reconciled with the live schema before writing a migration.

Required concepts:
- venue organization and branch;
- bookable resource (field/court);
- resource operating hours and dated exceptions;
- price rules;
- reservation with customer, resource, start/end timestamps, status, quoted price snapshot, policy snapshot, and idempotency key;
- reservation event/audit history.

Hard correctness requirements:
- Store timestamps consistently (UTC) and render in the venue's configured timezone.
- Validate the requested interval against opening hours, closures, maintenance, resource eligibility, and price rules on the server.
- Prevent overlapping active reservations for the same resource using a database-enforced exclusion/locking strategy, not a browser-only availability check.
- Create reservation and its price/policy snapshots atomically.
- Make retries idempotent; same key and same payload return the original reservation, while key reuse with a different payload is rejected.
- Re-check availability while holding the transaction lock at final creation to close race conditions.
- Use tenant/branch-scoped authorization for reads and writes; customers can access only their own reservations.
- Do not collect or expose payment data in the pilot.

## Acceptance tests before enabling the pilot

1. Two customers request the same resource and overlapping interval concurrently: exactly one active reservation can be created.
2. Adjacent non-overlapping intervals are accepted when the resource's buffer rules permit them.
3. Closed day, maintenance block, outside-hours, invalid duration, and stale price are rejected server-side.
4. Retry with the same idempotency key and payload does not create a duplicate.
5. Reuse of an idempotency key with changed resource/time/customer payload is rejected.
6. A customer cannot read, modify, or cancel another customer's reservation.
7. A staff member cannot manage another venue or branch.
8. Cancellation policy and status transitions are enforced server-side and audited.
9. Customer and venue notifications are emitted only after the transaction commits.
10. Full flow is tested with separate customer, venue-owner, and staff accounts in an isolated database.

## Delivery sequence

- Batch A — schema reconnaissance: inspect existing organization, branch, membership, notification, and timezone conventions; reconcile against production read-only metadata.
- Batch B — isolated booking schema and concurrency/idempotency tests. No production migration.
- Batch C — venue owner workspace for resources, schedules, closures, and prices.
- Batch D — customer discovery and availability UI.
- Batch E — reservation RPCs, authorization, notifications, cancellation, and audit.
- Batch F — real-device end-to-end pilot with one test venue.
- Batch G — only after explicit approval: activate a narrowly scoped free pilot entitlement for one venue. Keep payments disabled.

## Release boundary

The sports booking product remains deferred until all acceptance tests pass in an isolated environment and the mobile/customer/venue flows are tested end-to-end. This document is an implementation plan, not evidence that a booking engine is already implemented or ready for sale. No production writes, main-branch changes, deployments, or public activation are authorized by this plan.


## Live schema reconnaissance — read-only snapshot

- `public.organizations` already provides organization identity, listing and verification flags, city, specialties, and service areas. Its current `account_type` CHECK does not include a sports-specific value. The proposal therefore keeps sports/vertical classification in a separate booking-provider record and does not alter the existing account-type constraint.
- `public.memberships` already provides owner/admin/manager/staff roles. The proposal scopes venue management through `private.has_org_role`.
- `commercial.tenant_branches` already maps tenant branches to organization records; this can be reused when a venue operates multiple branches, subject to validating the exact tenant mapping for the pilot.
- `public.organization_operating_hours` and `public.operating_hour_exceptions` exist and contain weekly hours, timezone, and date-specific exceptions. They are organization-level hours, not per-field inventory; the booking proposal adds resource-level hours and exceptions rather than treating organization hours as a substitute.
- Bus booking tables are separate and already model trips/seats. They are not reused as the sports booking engine.
- Read-only extension check: `btree_gist` is available at version 1.7 but is not installed on the live database. `pgcrypto` is installed. The proposal requires `btree_gist` for a database-enforced exclusion constraint; it must be enabled and tested only in an isolated database first.
- No sports booking tables or reservation tables were found in the inspected public/commercial schema inventory.

## Proposal artifact and validation status

- Draft schema/RPC proposal: `supabase/proposals/sports-first-booking-engine-v1-proposal-2026-12-25.sql`.
- Static safety assertions were added to `supabase/tests/owner-console-reconciliation-static.test.mjs`.
- The proposal uses a shared resource/reservation core with sports field/court resource kinds first, leaving room for clinic, salon, hotel, hall, and rental resources later.
- The SQL has NOT been applied or executed. This runtime has no local PostgreSQL client/server or Docker, and the current free Supabase organization has no isolated project slot. Therefore SQL compilation, RLS behavior, concurrency races, and real notification delivery remain unverified.
- The first isolated test must verify extension installation, SQL compilation, timezone validity, RLS behavior, two concurrent overlapping requests, adjacent intervals, resource buffers, idempotent retries, payload mismatch, hold expiry, and owner/customer isolation.
- The draft intentionally keeps booking-provider/resource writes behind a future reviewed owner-management RPC layer; do not expose direct table writes or ship a UI that pretends those controls already work.


## Additional implementation batch

- Added a shared booking-engine SQL proposal at `supabase/proposals/sports-first-booking-engine-v1-proposal-2026-12-25.sql`. It defines provider/resource inventory, resource-specific weekly hours and date exceptions, price rules, reservations, immutable reservation events, scoped read policies, server-side price calculation, idempotent creation, customer cancellation, and venue confirmation/rejection.
- Added a separate owner-management RPC proposal at `supabase/proposals/booking-owner-management-rpcs-v1-proposal-2026-12-25.sql` for provider registration, resource CRUD, weekly hours, date exceptions, pricing, and gated provider activation.
- Resource conflict detection includes cleanup buffers and a database exclusion constraint. The create RPC also serializes retries by customer/idempotency key, locks the resource before checking availability, computes price on the server, and rejects changed-payload key reuse.
- Resource activation requires at least one weekly schedule and one active price rule. Provider activation requires a listed and verified organization and complete configuration for active resources.
- The existing live organization inventory contains no sports-venue organization. The intended first venue must be a new isolated test fixture or a venue that registers later; no production organization was created or modified.
- CI run `51773015966` completed successfully on commit `044b5c74247eba984eb73c4c6b68fee162425fae`; the static owner-console and booking-safety assertions passed.
- Important: CI validates repository wiring and static assertions only. It does not compile or execute the proposed SQL. The SQL proposals remain unexecuted and are not production migrations.


## Availability and owner-lock hardening batch

- Added `supabase/proposals/booking-availability-and-owner-lock-hardening-v1-proposal-2026-12-25.sql`.
- The availability RPC returns only resource/date/time/price facts; it does not expose customer identity or reservation details.
- Availability excludes confirmed reservations, unexpired pending holds, and configured resource buffers. Expired pending holds are treated as available.
- The availability RPC deliberately serves 30-minute slots only. The base reservation-create RPC still enforces 30-minute durations; resources configured for 15/60-minute increments are not exposed until both sides are changed and tested together.
- Owner confirm/reject now performs organization authorization before acquiring a reservation row lock, then re-checks the organization scope after the lock.
- Static assertions were added for the availability and lock-order protections. These are repository checks only, not SQL compilation or runtime evidence.
- A live read-only metadata check confirmed `organizations.specialties` is `text[]`, `is_listed` and `is_verified` are non-null booleans, and the `memberships.member_role` values observed include `owner` and `staff`. The existing `private.has_org_role(uuid,text[])` function matches the proposal's call signature.
- No SQL was applied to production; isolated compilation and concurrency tests remain release blockers.

- Phase 1 slot increment is now constrained to exactly 30 minutes in both the table proposal and owner resource RPC. This removes the earlier mismatch where 15/60-minute resources could be configured although create/availability only supported 30-minute slots.


## Owner workspace read-access correction

- Added `supabase/proposals/booking-owner-read-scope-v1-proposal-2026-12-25.sql`.
- The base proposal exposed public reads for active/listed booking data but did not provide organization-scoped SELECT policies for draft providers and inactive resources/configuration.
- This would have prevented an owner workspace from reliably reloading draft providers, inactive resources, schedules, exceptions, and price rules through the Data API.
- The new proposal adds authenticated owner/admin/manager SELECT policies for those five configuration areas. It does not grant any direct writes and does not expose draft configuration to anonymous users.
- Static assertions were added. SQL compilation and RLS runtime behavior remain unverified until an isolated database is available.


## Booking notification outbox batch

- Added `supabase/proposals/booking-notification-outbox-v1-proposal-2026-12-25.sql`.
- Reservation lifecycle events enqueue customer and organization notification intents in the same database transaction as the event insert.
- Outbox rows store identifiers and template keys only, not phone numbers, email addresses, or message bodies.
- Client roles have no access to the outbox; a service-role worker claims work using `FOR UPDATE SKIP LOCKED` and a two-minute lease so abandoned work can be retried.
- This proposal does not deliver push notifications by itself. A separate service worker/provider integration and delivery-result handling are still required.
- SQL remains proposal-only and has not been compiled or executed against an isolated database or production.


## Public booking catalog privacy hardening

- Added `supabase/proposals/booking-public-column-privacy-v1-proposal-2026-12-25.sql`.
- Anonymous catalog access is narrowed to explicit public columns. It excludes provider creator IDs and internal cancellation policy JSON, resource metadata and buffer settings, and private exception notes.
- Anonymous access to reservation rows and reservation event history is explicitly revoked.
- Authenticated owner reads remain governed by the separate organization-scoped RLS proposal and the existing authenticated SELECT grants.
- Static assertions were added; this remains a SQL proposal pending isolated privilege/RLS verification.

- The anonymous column restriction also revokes inherited `PUBLIC` table-level SELECT privileges before granting the explicit safe column lists, preventing a broad PUBLIC grant from bypassing the intended restriction.

## Cancellation policy enforcement batch

- The provider policy now has one explicit, bounded pilot setting: `customer_cancel_cutoff_minutes` (0–10,080). Zero preserves cancellation until the reservation start; positive values close customer cancellation that many minutes before the start.
- The policy is copied into `booking_reservations.policy_snapshot` at creation. Customer cancellation evaluates that snapshot, not the provider's current policy, so later owner edits cannot retroactively change an existing reservation.
- Missing, malformed, non-integer, or out-of-range snapshots fail closed and direct the customer to contact the venue. This avoids silently granting cancellation when the policy cannot be interpreted.
- Owner provider registration defaults to the explicit zero-minute policy and validates the configured value. The database constraint remains the final guard.
- Static assertions cover policy bounds, immutable snapshot enforcement, cutoff comparison, and fail-closed behavior.
- Proposal and tests remain branch-only. No SQL compilation/runtime test or production write has occurred; isolated database validation remains mandatory.

## Notification worker lifecycle and hold-expiry batch

- Hardened the outbox worker protocol with a fresh UUID lease token on every claim. A worker can complete only while its exact token is current and its two-minute lease remains valid; stale workers cannot acknowledge a reclaimed task.
- Added an explicit completion RPC. Successful delivery becomes terminal `delivered`; failed delivery is retried with bounded exponential backoff, and the eighth failed attempt becomes terminal `dead`. Error details are restricted to short machine-readable codes rather than storing provider response bodies or personal data.
- Added a service-role-only bounded hold-expiry sweeper. It marks expired pending reservations, inserts the corresponding `expired` event in the same transaction, and therefore triggers customer/venue outbox intents atomically.
- The booking-create cleanup path now also emits an expiration event instead of silently changing a stale hold's status.
- The service worker/provider itself is still not implemented here; these SQL contracts define safe claiming and settlement only. No push delivery is claimed.
- Static tests cover lease ownership, retry limits/backoff, service-role ACL, and expiry event creation. SQL runtime and concurrency remain unverified until an isolated PostgreSQL environment is available.

## Time-zone, pricing-overlap, and buffer consistency hardening

- Reservation creation and availability now validate the provider timezone against `pg_timezone_names`.
- Local dates whose UTC offset changes between local midnight and the following local midnight are excluded from this pilot, avoiding ambiguous/nonexistent local wall times on clock-change dates. Cross-midnight reservations remain out of scope.
- Active price rules cannot overlap when they share resource, weekday scope (including global rules), and priority. Higher-priority and weekday-specific rules remain explicit override mechanisms; selection has a deterministic final ID tie-breaker.
- Price-rule duration bounds are aligned with the implemented 30-minute pilot: 30–180 minutes in 30-minute increments. Owner RPC validation mirrors the database constraints.
- Weekly-hours RPC now rejects a null weekday explicitly.
- Fixed an availability over-restriction: the candidate slot was expanded by the resource buffer while the existing reservation interval was already expanded. Availability now compares the candidate's raw interval against the existing blocked interval; the exclusion constraint still enforces the symmetric buffer during creation.
- These are proposal/static-test changes only. PostgreSQL compilation, DST edge cases, exclusion-constraint behavior, and concurrent price-rule writes still require isolated runtime validation.

- Read-only SQL probe on the live PostgreSQL timezone database confirmed the Cairo date guard marks 2027-04-30 and 2027-10-28 as transition dates, while adjacent dates remain available. This validates the offset comparison expression against the current server tzdata only; it is not a runtime test of the proposed reservation RPC.

## Booking notification dispatcher integration — branch-only

- Read-only production metadata confirmed the existing Maaref notification tables, their `system` category, unique `(user_id,event_key)` key, and the `maaref_notifications` insert trigger that creates push/WhatsApp delivery jobs.
- Added `supabase/functions/booking-notification-dispatcher/index.ts` on the development branch. It accepts only a verified project service-role JWT, claims up to five leased outbox rows, fans customer events to the reservation owner and organization events to owner/admin/manager/staff memberships, respects `in_app_enabled`, and inserts notifications idempotently using `booking:<event_id>:<user_id>`.
- The new worker does not send WhatsApp or push directly. The existing Maaref notification dispatcher remains responsible for those channels and their existing consent/preferences checks.
- Worker failures are converted to short error codes and passed to the lease-checked retry RPC. Notification inserts are idempotent so a retry after a partial completion cannot create duplicate in-app records.
- The new Edge Function is repository code only: it has not been deployed, and no production schema/function/configuration was changed. It depends on the booking SQL proposals being safely installed and runtime-tested first.

- The scheduled worker now calls the bounded expired-hold sweeper before claiming notifications, ensuring expiry events are enqueued and not left waiting for a future customer booking attempt.
- Hardened the dispatcher's `auth-check`: it now performs a read-only probe of the booking outbox table and reports `database_ready=false` until the migration exists. This prevents a successful JWT-only check from being mistaken for a fully installed worker.
- The worker now reports when it cannot persist a retry/dead-letter result, rather than silently labelling that row retryable.

## Booking worker scheduling preflight — read-only findings and proposal

- Live read-only metadata confirmed `pg_cron 1.6.4`, `pg_net 0.20.4`, and Vault secret names `maaref_project_url` and `maaref_service_role_key`. No secret values were retrieved.
- An existing active cron job invokes the Maaref notification dispatcher every minute. The booking worker is a separate function, so it needs its own scheduled invocation after its deployment and the booking SQL are validated.
- Added `supabase/proposals/booking-notification-cron-schedule-v1-proposal-2026-12-25.sql`. It reads the existing Vault secrets at runtime, checks required extensions and URL format, replaces only its own named cron job, and posts a small five-row batch every minute with a bounded HTTP timeout.
- The cron proposal has NOT been run. It does not change the existing notification schedule. The new Edge Function has NOT been deployed.


- Read-only production inventory confirms the existing Maaref notification dispatcher is deployed (version 11) and its own every-minute cron remains active. The new booking dispatcher is not deployed and the separate `maaref-booking-notification-dispatch-every-minute` cron job does not exist. The two Vault secret names required by the schedule proposal are present, but no job was scheduled and no secret values were read.


## Validation update — 25 December 2026

The earlier validation-status notes above describe the state when the proposal was first drafted. They are superseded by the following isolated PostgreSQL 17 result:

- GitHub Actions run [51782621447](https://github.com/mohamed01111881242-jpg/Mohammed-power-steel-/actions/runs/51782621447) completed successfully.
- The disposable PostgreSQL 17 job compiled the core engine, owner-management RPCs, availability/owner-lock hardening, owner read scope, public-column privacy grants, and notification outbox/lease/retry RPCs.
- Regression coverage exercised owner provider/resource setup, seven-day hours, server-side price setup, resource activation, reservation creation, idempotent replay, changed-payload rejection, and public availability.
- A two-session race using two distinct customer identities attempted the same field and interval. The test observed exactly one successful reservation and one expected conflict.
- ACL checks passed: anonymous users cannot create reservations or administer providers, cannot read private reservations, and authenticated users cannot insert reservations directly.
- This run did not yet exercise the complete reservation lifecycle (owner confirmation, customer cancellation, outbox claim/finish, stale lease rejection); a follow-up regression extension is now queued in run 51782921121.
- This remains a disposable fixture, not a production clone. No production migration, production write, worker deployment, public listing, real-device test, or launch authorization has occurred.


## Validation update — full lifecycle and notification outbox — 25 December 2026

This section supersedes the prior note that the lifecycle regression was merely queued:

- GitHub Actions run [51782921121](https://github.com/mohamed01111881242-jpg/Mohammed-power-steel-/actions/runs/51782921121) completed successfully on the development branch.
- The disposable PostgreSQL 17 job compiled all six booking proposal layers and passed provider/resource setup, reservation idempotency/replay, changed-payload rejection, availability, and the two-customer same-slot race (exactly one success and one conflict).
- The expanded regression then confirmed venue-owner confirmation, customer cancellation, and creation of the expected six notification outbox rows for the created/confirmed/cancelled events (customer plus organization recipient for each event).
- A stale lease token was rejected; all six current lease tokens completed successfully, and the test verified six rows reached delivered state.
- ACL checks continued to pass: anonymous users cannot create reservations or administer providers or read private reservations; authenticated users cannot insert reservation rows directly.
- These are isolated PostgreSQL 17 fixture results only. The fixture is not a full production clone, and the run does not prove real email/push/WhatsApp delivery, Edge Function deployment, UI behavior, or Android device behavior.
- No production SQL, production data, main branch, deployment, or public pilot activation was changed by this validation.

## Delivery checkpoint and remaining release gates — 25 December 2026

### Verified complete in the development branch

- PostgreSQL 17 disposable CI compiled the booking core, owner-management RPCs, availability/locking, owner read scope, public-column privacy, and notification outbox/lease/retry proposal layers.
- Regression suite passed owner/provider/resource setup, 30-minute schedule and price setup, reservation create/replay, changed-payload rejection, and availability listing.
- Two independent customer sessions racing for the same resource and interval produced exactly one success and one expected conflict.
- Full lifecycle regression passed venue-owner confirmation, customer cancellation, six expected outbox events/recipient rows, stale lease-token rejection, and successful completion of all six current leases.
- ACL regression passed for anonymous and authenticated roles.
- Owner console reconciliation workflow 51783303297 passed, including owner-console HTML/JavaScript wiring checks and Deno type-checking of the booking notification Edge Function.

### Not delivered / must not be represented as ready

- No sports booking owner or customer UI routes have been implemented and tested end-to-end. The existing customer/provider surfaces do not yet provide a complete venue inventory/calendar/reservation journey.
- The booking SQL files remain proposals; none has been applied to production. CI uses a disposable fixture and is not a full clone of production.
- The booking notification Edge Function is type-checked only; it is not deployed. The booking cron proposal is not scheduled. No actual in-app, push, or WhatsApp delivery has been verified for booking events.
- No sports venue pilot entitlement, public listing, payment, production data, or production migration has been activated.
- No Android installation, owner/customer device journey, camera/GPS, background notification, or real-device acceptance test has been completed for this booking feature.
- No public preview/deployment URL exists for this feature. Repository and workflow links are engineering references, not an app users can operate.

### Release decision

Status: ENGINEERING VALIDATION PASSED; PRODUCT DELIVERY NOT COMPLETE; NOT READY FOR CUSTOMER LAUNCH.

The next implementation work is the venue owner workspace and customer booking journey, but these must be built against the reviewed RPC contract and then tested against an isolated database with real owner/customer accounts. Only after that may the migration and worker deployment be proposed for explicit approval. Production writes, main merge, Pages deployment, domain activation, and commercial pilot activation remain outside this checkpoint.

## Venue owner workspace implementation checkpoint — 25 December 2026

- Added a dedicated `sportsBooking` page to `provider.html`, visible to authenticated company/workshop accounts with owner/admin/manager membership.
- The workspace checks for the booking provider schema before attempting writes. If the booking proposal has not been installed, it fails closed with a clear status and performs no mutations.
- Added owner workflows for registering a sports venue provider, creating inactive field/court resources, saving resource-specific weekly hours, and saving server-side hourly price rules.
- New resources are always created inactive. The UI does not expose a public activation action; server-side provider activation still requires a listed/verified organization and complete active resource hours/prices.
- Added a static CI guard for the new page, expected RPC wiring, inactive-by-default resource creation, and inline JavaScript syntax parsing. The first CI attempt exposed an over-strong test assertion; that assertion was removed to match the actual server-side activation guard. A clean follow-up run is still required before this UI change can be marked validated.
- This is a development-branch UI implementation only. It is not deployed, the SQL proposals remain unapplied, and no production writes or public booking activation occurred.
- Customer discovery/availability/reservation UI, reservation queue display and decision controls, and real account/device end-to-end testing remain outstanding.

## Customer booking UI and combined static validation — 25 December 2026

- Added a customer-facing sports booking section in `customer.html`: it lists only active, verified, publicly listed sports venues; loads active fields; requests server-generated availability and prices; requires authentication before creating a reservation; and lists the signed-in customer's reservations with policy-enforced cancellation.
- Customer date selection is explicitly interpreted in `Africa/Cairo`, matching the sports pilot provider default. Availability and price are never calculated or trusted from browser-side rules; the UI displays the server RPC result.
- Reservation creation uses the server RPC and a fresh UUID idempotency key. The UI requires a second tap on the selected slot to confirm the booking action and displays the returned reservation reference/status.
- Static workflow run [51784034100](https://github.com/mohamed01111881242-jpg/Mohammed-power-steel-/actions/runs/51784034100) completed successfully. It passed the Deno type-check for the booking notification Edge Function and the combined owner/customer HTML and JavaScript wiring checks, including parsing the new inline controllers.
- The UI is still gated by database availability: because the booking SQL proposals have not been installed, the live production customer page will report that bookings are unavailable rather than attempting writes. No production data was changed.
- Still outstanding: owner reservation queue with confirm/reject/reason actions, resource activation/closure management UI, customer real-time end-to-end flow against an installed isolated schema, Edge Function deployment and actual notification delivery, Android device acceptance, and approved pilot deployment.


## Owner reservation operations and resource exceptions — 25 December 2026

- Extended the provider sports workspace with an incoming reservation queue, showing only operational booking facts (resource, reservation reference, start/end, amount, status); customer contact details are not exposed.
- Pending reservations now offer confirm/reject actions through the reviewed booking_owner_decide(p_reservation_id,p_decision,p_reason) RPC contract. Rejection requires a bounded non-empty reason in the UI. The server remains authoritative for membership, pending status, and hold-expiry checks.
- Added resource exception management through the reviewed booking_owner_save_exception(p_resource_id,p_exception_date,p_is_closed,p_opens_at,p_closes_at,p_note) contract. Owners/managers can mark a full-day closure or submit replacement hours, with a bounded internal note.
- The workspace reloads the reservation queue and exception list from the organization-scoped RLS reads. These queries fail closed if the booking proposal/RLS layer is absent.
- Added static assertions for queue, decision RPC arguments, exception form/RPC wiring, and confirm/reject controls.
- GitHub Actions run [51784494335](https://github.com/mohamed01111881242-jpg/Mohammed-power-steel-/actions/runs/51784494335) completed successfully. Deno type-check and owner/customer HTML/JavaScript static wiring checks passed.
- This is still development-branch work. Booking SQL remains proposal-only; no production migration, data write, worker deployment, public activation, or Android end-to-end test occurred. The CI result validates syntax and static wiring, not live account behavior.


## Isolated PostgreSQL regression hardening — 25 December 2026

- The first green-looking run after the closure-test change was not accepted as valid: the regression command piped psql into tee without pipefail, which could mask a SQL failure. The log exposed a service-role-only outbox table being read directly by the test.
- Reworked the outbox assertion to verify each booking_finish_notification_outbox RPC result (status=delivered) instead of bypassing the intended table ACL.
- Added set -o pipefail to the workflow so any SQL regression failure fails the CI step rather than being hidden by tee.
- Replaced planner-folded 1/0 test assertions with explicit PL/pgSQL assertions.
- Verified run [51785932249](https://github.com/mohamed01111881242-jpg/Mohammed-power-steel-/actions/runs/51785932249): PostgreSQL 17 fixture and all proposal compilation passed; provider setup, closed-day availability, special-hours availability, idempotent replay, owner confirmation, customer cancellation, six outbox deliveries with stale-lease rejection, and the two-customer same-slot race all passed. The race produced exactly one success and one expected conflict.
- The disposable workflow remains a proposal/fixture test only. It does not validate production migration compatibility or replace a real isolated clone of the production schema.
- No production SQL was applied, no notification worker was deployed, and no public booking entitlement was enabled.


## Tenant isolation and customer-role regression — 25 December 2026

- Expanded the disposable fixture with a second verified/listed organization and an unrelated owner account, while keeping the booking customer free of organization memberships.
- Added authenticated customer negative tests: provider registration denied, owner decision denied, and resource exception mutation denied.
- Added cross-tenant tests: an unrelated organization owner sees zero rows for another provider's reservation and cannot confirm/reject it.
- The fixture now grants only the organization metadata SELECT needed by the RLS predicates being exercised; the booking tables remain protected by their own scoped RLS and grants.
- Verified run [51790723086](https://github.com/mohamed01111881242-jpg/Mohammed-power-steel-/actions/runs/51790723086): all SQL proposal compilation, provider setup, availability exceptions, idempotency, customer/tenant ACL checks, reservation lifecycle, notification outbox lease handling, and same-slot concurrency checks passed on disposable PostgreSQL 17.
- This confirms the tested policy behavior against the fixture, not the full live production schema. Production migration compatibility, actual user-account end-to-end checks, worker deployment, and public activation remain outstanding.
- No production schema/data changes, no merge to main, and no deployment were performed.
