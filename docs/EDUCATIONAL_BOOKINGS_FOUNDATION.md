# Educational bookings — implementation foundation

## Status and scope

This document defines the next sector to add to Maaref: educational bookings for tutors, training centers, academies and educational institutions. It is a design and implementation gate, not a claim that the sector is already live.

The current repository contains a generic provider/request/offer workflow:
- `service_requests` and `offers` support public or targeted requests, provider matching, offers and acceptance.
- Provider matching already separates restaurant food orders and delivery requests from other service sectors.
- `service_request_timeline` records request creation and status changes.
- The generic request completion RPC requires an accepted offer and an in-progress request.

The repository tree currently has no dedicated educational booking page, lesson/course module, or educational booking migration. The existing generic workflow is reusable for discovery and negotiated service requests, but it does not by itself provide scheduled lessons, capacity management, attendance, rescheduling or course enrolment.

## Product boundary

Educational bookings must be a distinct service sector, not a renamed sports booking or generic quote:
1. Providers: independent tutor, training center, academy, school or educational institution.
2. Customers: student; guardian relationship is optional and must be explicit where needed.
3. Offerings: one-to-one lesson, group lesson, course/program, exam-preparation session or consultation.
4. Scheduling: provider availability, session duration, timezone, capacity, booking cutoff and cancellation window.
5. Lifecycle: requested/held, confirmed, attended/completed, no-show, cancelled, rescheduled and refunded where applicable.
6. Records: attendance and operational notes are private to the student/provider parties; do not expose student data in public provider matching.
7. Notifications: in-app first; Push/WhatsApp only after consent, credentials and real-device delivery are verified.

## Reuse versus new work

### Reuse after compatibility review
- Provider organization and membership model for institution staff roles.
- Existing provider directory, service areas, sector-aware matching and offer workflow for requests that genuinely need a quote.
- Existing request timeline/audit pattern where a booking lifecycle can safely share its event model.
- Existing notification queue and support entry points, without assuming external delivery is configured.

### New domain capabilities required
- Educational provider profile and explicit education sector/subtype.
- Offerings/catalog with subject, level, format, duration, location/online mode, price and publication state.
- Availability and schedule rules with conflict-safe slot reservation.
- Booking/session records and (for group courses) enrolment/capacity records.
- Student and optional guardian relationship with scoped access.
- Attendance/no-show and reschedule/cancellation workflows.
- Refund/credit records and an auditable financial ledger only where a real charge/commission is established.
- Provider and customer interfaces, plus owner/support views with role-scoped permissions.

Do not create tables or columns until the repository's existing schema, migrations and role model have been inspected against the chosen implementation. Do not infer schema from UI labels.

## Required invariants

- A slot cannot be double-booked. Reservation must be atomic under concurrent requests.
- Capacity cannot be exceeded for a group session/course.
- A booking is not confirmed until the server validates provider, offering, availability, capacity and customer authorization.
- Reschedule/cancel operations must preserve history and must not silently overwrite the original booking.
- Student/guardian data is tenant-scoped and visible only to the student, authorized guardian, assigned provider staff and explicitly authorized platform roles.
- Provider staff cannot grant themselves owner/admin roles or cross-tenant access.
- Price, quote, booking request value or an unpaid subscription status is not automatically a debt owed to Maaref.
- Any platform commission must be calculated from the configured contract and eligible completed service, net of approved cancellations/refunds; source ledger and idempotency must be defined before settlement reminders are enabled.
- No automatic debit or production write is introduced by this foundation.

## Proposed delivery sequence

1. **Schema inventory:** inspect existing booking, calendar, organization, membership, payment, refund, notification and audit tables/RPCs. Record exact reusable objects and gaps.
2. **Domain decision:** define one-to-one versus group course rules, guardian access, online/in-person location handling, attendance and cancellation policy.
3. **Isolated schema:** create only the missing educational entities and constraints in a new migration, then replay the full migration chain on disposable PostgreSQL.
4. **Atomic booking RPCs:** availability lookup, hold/confirm, cancel, reschedule, attendance and capacity enforcement. Add concurrency and RLS tests.
5. **Provider workspace:** offerings, schedule, roster, attendance and booking management.
6. **Student workspace:** browse, book, confirm, reschedule/cancel under policy, view history and contact support.
7. **Owner/support views:** sector filters, dispute handling and audit visibility; no direct support edits to financial balances.
8. **Finance integration:** only after a reviewed source ledger defines debtor, creditor, due event, amount, reversal/refund and payment recording.
9. **End-to-end tests:** separate student, guardian, provider owner, provider staff, support and finance identities across two institutions; test Android and real notification channels before launch.

## Acceptance checklist

- [ ] Education provider can be onboarded without changing existing sector behavior.
- [ ] Offering can be published/unpublished and edited with audit history.
- [ ] Availability handles timezone, recurring schedule and exceptions.
- [ ] Concurrent booking attempts for the same slot produce exactly one confirmed booking.
- [ ] Group capacity is never exceeded under concurrency.
- [ ] Student and guardian access is verified with positive and negative RLS tests.
- [ ] Provider staff roles are limited to their institution and assigned functions.
- [ ] Cancellation, reschedule, attendance, no-show and refund paths are tested.
- [ ] Notifications are idempotent and delivery channel status is truthful.
- [ ] No debt/reminder is generated from an offer, advertised price or unpaid subscription alone.
- [ ] Full migration replay and browser acceptance pass in isolated environments.
- [ ] No production migration, merge or deployment occurs without explicit approval.

## Suggested low-risk MVP boundary (proposal only; requires product approval)

To avoid building a full academy-management system before the booking core is proven, the first implementation can be limited to:
- One-to-one lessons with one teacher and one student per confirmed slot; group courses/cohorts stay disabled until capacity-race tests pass.
- A student account is required. A guardian may act only through a separately verified, explicit student–guardian relationship; a client-supplied student ID is never sufficient.
- Provider availability uses an explicit IANA timezone (for Egypt, `Africa/Cairo`) plus recurring rules and dated exceptions. Store session timestamps as timezone-aware values.
- In-person sessions only for the first release. Online meeting links remain out of scope until visibility, access expiry and recording/privacy rules are approved.
- No payment gateway, automated debt, commission posting or refund ledger in the MVP. Any cash/off-platform arrangement is informational only until the responsible party, receipt evidence and reversal rules are approved.
- In-app booking notifications only for the first release; Push/WhatsApp are enabled only after consent, credentials and real-device delivery are tested.
- Cancellation deadlines, late-cancellation charges and missed-lesson consumption remain configurable product decisions; do not hard-code defaults before approval.

This is a proposed way to reduce initial scope, not a product decision or permission to create the schema. The implementation gate and acceptance checklist still apply.

## Current blockers / decisions to resolve from existing product rules

- Whether a guardian can book/pay/manage for multiple students, and what proof/consent is required.
- Whether courses are fixed cohorts with one shared schedule or flexible enrolment into individual sessions.
- Whether payment remains cash/off-platform initially (consistent with current no-payment-gateway policy).
- The cancellation/refund deadline and whether missed lessons consume a session.
- Whether online lessons use an external meeting link, and who can see it.

Until these are resolved in product rules and implemented/tested, the educational sector must remain non-commercial/test-only.
