# Educational bookings — verified schema inventory

Snapshot reviewed: PR #57 base HEAD `34004504bf1831020fd5d8f3d451d7b93bde3bc0`, 228 migration files.

This inventory is based on the migration files inspected in that snapshot. It is intentionally conservative: an object is listed as reusable only when its existence or behavior is directly evidenced by a migration. This is not a claim that every historical table or UI has been exhaustively audited.

**Freshness boundary:** this is a historical schema snapshot, not a live inventory of the current repository head or hosted database. Before the first education migration, repeat the inventory against the exact parent commit selected for implementation and compare it with the hosted migration ledger using read-only inspection. Do not treat an object absent from this snapshot as proof that it is absent from the current database.

## Verified reusable foundations

| Area | Verified object / behavior | Reuse boundary |
|---|---|---|
| Provider identity | `organizations`, `memberships`, provider organization membership and role checks are referenced by current security policies and RPCs | Reuse organization tenant boundary and existing membership roles; do not create a parallel education identity system |
| Generic requests | `service_requests` | Use only for inquiry/quote requests where negotiation is appropriate; it is not a scheduled lesson booking |
| Provider offers | `offers`, `respond_to_offer`, sector-aware matching and offer insert policies | Reuse for quote/acceptance flows, not for reserving a time slot or enforcing course capacity |
| Request history | `service_request_timeline` and its capture trigger | Reuse as a pattern; do not force the lesson lifecycle into request status if it loses session-level detail |
| Organization hours | `organization_operating_hours` and `get_organization_weekly_hours(uuid)` | Weekly opening hours can inform availability windows, but do not represent actual free lesson slots or recurring class rosters |
| Notifications | Maaref notification center, event dispatch and notification jobs | Reuse in-app event pattern; Push/WhatsApp delivery remains conditional on credentials, consent and device/channel tests |
| Support | Existing support case and linked support workflows | Reuse support routing with explicit booking reference and tenant authorization |

## Verified non-equivalent booking systems

### Bus seat booking
Migration `20261206004829_maaref_bus_seat_booking_live_tracking.sql` creates:
- `bus_trips`
- `bus_bookings`
- seat count and available seat tracking
- a unique active booking per customer/trip
- row locking in `bus_book_seats` before reserving seats
- cancellation logic that restores capacity

This is useful evidence for atomic capacity reservation and concurrency testing. It is not a reusable education schema: it is tied to bus trips, drivers, pickup coordinates and seat inventory.

### Temporary courier bookings
A separate temporary courier booking path exists, but it is specific to courier assignment and should not be repurposed as a lesson or course booking model.

## Gaps confirmed in the inspected migration set

No dedicated educational tables or migrations were found for:
- educational provider profile / institution subtype
- course or lesson offering catalog
- student profile and optional guardian relationship
- teacher assignment to a session
- recurring lesson schedule or session occurrences
- one-to-one appointment slots
- group course enrolments and capacity
- attendance, absence and no-show
- lesson rescheduling and cancellation policy
- educational refund/credit records or a commission ledger

No generic cross-sector appointment-slot engine was found in the inspected migration filenames. Existing weekly operating hours are not a substitute for slot inventory, booking holds, or collision prevention.

## Recommended minimal new domain model

Names below are conceptual proposals, not existing database objects. Exact names and columns must be reconciled with the full current schema before writing SQL.

1. **education_provider_profiles** — organization-scoped education subtype and operational profile.
2. **education_offerings** — published lessons/courses, subject, level, format, duration, price display, location/online mode and policy reference.
3. **education_teaching_assignments** — which authorized teacher/staff member delivers an offering/session.
4. **education_availability_rules** and **education_availability_exceptions** — recurring availability and dated exceptions, with explicit timezone.
5. **education_sessions** — concrete session occurrence, start/end, teacher, capacity and state.
6. **education_bookings** — student booking, optional guardian actor, offering/session reference and lifecycle.
7. **education_attendance** — attended, absent, excused or no-show record with actor and timestamp.
8. **education_booking_events** — immutable audit trail for confirm, cancel, reschedule, attendance and refund decisions.
9. Financial records only after the existing accounting model is reviewed and a real commission obligation is specified; do not create a parallel balance ledger prematurely.

## Non-negotiable transaction rules

- Lock the target session row before capacity validation and booking insertion.
- Enforce unique active booking for a student/session where business rules permit only one.
- For group sessions, update remaining capacity in the same database transaction as booking creation/cancellation.
- For one-to-one sessions, enforce non-overlapping confirmed reservations for the same teacher/time window. A unique key on exact start time alone is insufficient when durations vary; use a PostgreSQL exclusion constraint over a timestamp range after validating extension availability.
- Holds, if used, must expire server-side and release capacity safely.
- Rescheduling must reserve the new slot before releasing the old slot, within one transaction.
- Cancellation and refund states must not rewrite attendance or historical events.
- RLS must scope student, guardian, provider staff and platform support separately; guardian access must be based on an explicit relationship, not a client-supplied student ID.
- Never infer a debt from an advertised course price, quote, booking request or `past_due` label. Finance integration requires a proven ledger source, debtor/creditor definition, due trigger, reversals, refund handling and receipt path.

## Implementation gate

Before the first education migration:
- [ ] Fetch the original migrations that create `organizations`, `memberships`, `service_requests`, `offers`, and `organization_operating_hours` and inspect their complete constraints/policies.
- [ ] Inspect all current payment, refund, finance and feature-entitlement tables/RPCs.
- [ ] Confirm whether guardians can act for multiple students and how authorization is established.
- [ ] Decide fixed-cohort courses versus individually bookable sessions.
- [ ] Decide cash/off-platform collection behavior (no payment gateway is currently assumed).
- [ ] Agree cancellation, late cancellation, missed lesson and refund rules.
- [ ] Confirm online lesson link visibility and retention rules.
- [ ] Implement only the missing tables/RPCs, then add disposable PostgreSQL tests for RLS, double booking, capacity races, rescheduling, cancellations and audit history.

## Current conclusion

The existing provider/request/offer model is reusable for discovery and quotes. The existing bus booking model is reusable as a concurrency-testing reference. Neither is a complete educational booking engine. A small education-specific scheduling and booking domain is required; avoid modifying bus booking tables or overloading generic service request status to simulate lessons.
