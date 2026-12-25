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
