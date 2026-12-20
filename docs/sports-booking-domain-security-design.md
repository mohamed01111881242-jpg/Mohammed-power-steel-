# Sports Booking Domain — Data Model & Security Design

**Status:** design specification only; not executable SQL and not applied to Supabase.  
**Scope:** first controlled sports-facility pilot for the commercial booking product.  
**Depends on:** approved booking product/plan catalog, a reviewed sports-compatible tenant/branch provisioning path, and verified authorization helpers.  
**Hard boundary:** this document creates no tenant, table, policy, function, grant, credential, or production data.

## 1. Design principles
1. Every commercial record is tenant-scoped; branch-owned records also carry a branch identifier.
2. A resource (pitch) is the exclusive bookable unit. A booking reserves one resource over a half-open interval [start, end).
3. Browser availability is advisory. The server recalculates hours, closures, entitlements, resource state, price and conflicts inside the booking transaction.
4. Booking state and payment state are separate. The pilot records manual payment observations only; no gateway or money collection.
5. No public booking, discovery, real push, open teams, leagues, scouts or minors' personal data in phase one.
6. Shared booking concepts remain reusable; sports-specific resource attributes stay in the sports domain.

## 2. Proposed logical entities
Names are conceptual. Final SQL names and foreign-key targets must be aligned with the live schema before a migration is authored.

| Entity | Important fields | Purpose |
|---|---|---|
| sports_branches | tenant_id, branch_id, timezone, currency, status | Sports-typed branch profile referencing canonical commercial branch only after provisioning is approved. |
| sports_facilities | tenant_id, branch_id, name, address/map reference, status | Facility/site metadata for a branch. |
| booking_resources | tenant_id, branch_id, facility_id, resource_code, name, sport, pitch_type, capacity, duration_rules, status | Independently bookable pitch. Pilot seeds: seven-a-side (14 capacity) and five-a-side (10 capacity). |
| resource_weekly_hours | tenant_id, branch_id, resource_id, weekday, opens_at, closes_at, valid_from, valid_to | Weekly local-time opening windows. |
| resource_time_blocks | tenant_id, branch_id, resource_id, starts_at, ends_at, block_type, reason, created_by | One-off closure, maintenance, or owner/admin block. |
| resource_price_rules | tenant_id, branch_id, resource_id, date/time criteria, amount, currency, priority, active dates | Normal and peak prices with deterministic precedence. |
| bookings | tenant_id, branch_id, resource_id, customer_user_id, starts_at, ends_at, status, price_snapshot, currency, idempotency_key, created_at | Authoritative reservation. |
| booking_status_events | tenant_id, branch_id, booking_id, from_status, to_status, actor_user_id, reason, created_at | Append-only state history. |
| manual_payment_entries | tenant_id, branch_id, booking_id, amount, currency, method_label, state, reference_note, recorded_by, created_at | Manual test ledger only; no processor or card data. |
| booking_audit_events | tenant_id, branch_id, actor_user_id, action, entity_type, entity_id, safe_metadata, created_at | Privileged changes and security-relevant audit trail. |

Avoid duplicating customer PII in bookings. Reference the canonical authenticated user/customer profile and return only fields authorized for the caller.

## 3. Keys, tenant integrity and referential rules
- Every tenant-owned table has a non-null tenant key. Branch-scoped rows have a non-null branch key.
- Use composite foreign keys (tenant_id, branch_id, parent_id) where feasible so a child cannot point to a parent in another tenant or branch.
- Resource references must prove the resource belongs to the same tenant and branch as the booking.
- Use immutable UUID primary keys; human-readable resource codes are unique within a branch.
- Store instants as timestamptz; interpret weekly opening hours in the branch's IANA timezone (pilot: Africa/Cairo). Define daylight-saving transition behavior explicitly.
- Store quoted amount/currency and pricing-rule version as a snapshot so later price edits do not rewrite historical bookings.
- Soft-disable resources and rules where history must remain. Do not cascade-delete booking history or financial audit records.

## 4. Preventing overlaps safely
The final migration should use a database-enforced exclusion rule, not a client-side check. Preferred PostgreSQL pattern, subject to extension and type review:
- Enable/verify btree_gist only after owner approval and platform compatibility review.
- Represent a reservation interval as a generated or transaction-maintained tstzrange(starts_at, ends_at, '[)').
- Add an exclusion constraint for equal (tenant_id, resource_id) and overlapping time ranges, applying only to reservation-blocking states (for example pending, confirmed, and any explicitly defined held state).
- Ensure cancelled/rejected/expired states do not block capacity.
- If the deployed schema cannot safely express the partial exclusion, serialize claims by locking the resource row (SELECT ... FOR UPDATE) and recheck conflicts in the same transaction. Never rely on an application preflight query alone.
- Half-open intervals allow a booking ending at 18:00 and the next beginning at 18:00 without overlap.
- Reject zero/negative duration and enforce allowed duration increments server-side.

**Concurrency acceptance:** two simultaneous requests for the same resource and overlapping interval must result in exactly one blocking reservation. The losing transaction returns a stable conflict response and leaves no partial booking, event or payment entry.

## 5. Availability and booking transaction
A server-owned booking command should atomically:
1. Authenticate the caller and resolve active tenant membership, role, branch scope and customer identity from trusted session data—not request-supplied tenant/user IDs.
2. Verify active tenant, active license, sports-template entitlement, resource quota and monthly booking quota.
3. Verify resource belongs to the resolved tenant/branch and is active.
4. Validate duration, local opening hours and date boundaries.
5. Reject overlap with a blocking booking or closure/maintenance block.
6. Resolve price from server-side rules; ignore client-supplied price and currency.
7. Enforce idempotency with a unique key scoped to tenant and caller (or stable client request identity). A retry returns the original result.
8. Insert booking and initial status event in one transaction; write audit event for privileged actions.
9. Return only fields permitted to the customer or staff role.

A reschedule must claim the new interval and update the existing booking atomically. If the new interval conflicts, preserve the old reservation unchanged. The old slot remains reserved until the new slot is secured.

## 6. State models
### Booking status
Suggested controlled transitions (final policy must confirm):
- pending → confirmed, rejected, cancelled, expired
- confirmed → cancelled, completed, no_show
- cancelled, rejected, expired, completed and no_show are terminal unless an audited reopen workflow is approved.

Only authorized staff can confirm/reject or mark completion/no-show. A customer may cancel only within policy. Every transition records actor, reason and timestamp. Arbitrary direct status updates are forbidden.

### Manual payment status
Keep a separate ledger state such as unpaid, partially_recorded, recorded, refunded_manually, voided. These labels describe staff-entered records only; they do not prove settlement. Enforce non-negative amounts, currency match and idempotent entry references. No card/bank credentials, gateway calls or automated collection.

## 7. Schedules, closures and pricing
- Weekly hours are local wall-clock windows; support multiple windows per weekday and effective date ranges.
- Validate overnight windows explicitly; do not silently infer a next-day close.
- Special closures and maintenance override opening hours and prices.
- A resource cannot be booked while inactive, under maintenance or outside its effective schedule.
- Pricing precedence must be deterministic: date-specific override, then peak rule, then normal rule, with explicit priority. Reject ambiguous overlapping active rules at configuration time.
- Quote duration and price server-side; persist a price snapshot.
- Pilot prices may remain unset until supplied by the owner; never invent a price or treat zero as an accidental default.

## 8. Authorization and RLS design requirements
This is a requirements checklist, not policy SQL.
- Do not assume enabling RLS alone protects rows. Every table needs reviewed policies or access only through narrowly scoped RPCs with verified grants.
- Prefer authenticated RPCs for booking commands and sensitive reads. Anonymous access remains disabled for this pilot.
- Reuse private.commercial_scope_access_allowed only after verifying its exact signature, behavior, branch-scope semantics and caller grants against the live database.
- Resolve membership and tenant state on the server for each command. Revoked/expired memberships fail on the next request.
- Tenant owner/admin: tenant-wide scope within their tenant; branch manager/reception: assigned branch only; customer: own bookings only.
- Separate capabilities: booking.read, booking.create, booking.confirm, booking.cancel, booking.reschedule, booking.price.manage, booking.schedule.manage, booking.payment_ledger.read, booking.payment_ledger.write and booking.reports.read.
- Do not grant a generic reports permission access to customer contact data or payment writes.
- Tenant/branch IDs are not authority. Changing an ID in a request must not change caller scope.
- Test anon, authenticated without membership, revoked membership, wrong tenant, wrong branch and each role/capability boundary.
- No blanket grants or bulk RLS changes. Review each SECURITY DEFINER function, fixed search_path, EXECUTE grants and in-body authorization individually.

## 9. Entitlement enforcement
The catalog proposal describes one branch, two resources, eight staff and up to 100 monthly bookings. Before implementation:
- Verify entitlement key naming against existing license-copy and authorization code.
- Enforce limits server-side in the same transaction as resource/staff/booking creation.
- Define monthly booking counting (created vs active reservations) and Cairo-local calendar month.
- At quota exhaustion deny the new operation with a clear reason; never silently delete or downgrade data.
- Keep public page, multi-branch, recurring bookings, packages, deposits, reminders, advanced reports, open teams, public discovery and real push disabled in phase one.
- Plan entitlements are not effective until license activation and server validation.

## 10. Acceptance test matrix
| Test | Expected result |
|---|---|
| Same resource/slot, simultaneous requests | Exactly one reservation succeeds. |
| Overlap with different duration | Rejected by database/transaction guard. |
| Adjacent half-open slots | Both may succeed. |
| Outside weekly hours | Rejected. |
| During closure/maintenance | Rejected. |
| Inactive resource or expired license | Rejected server-side. |
| Resource/staff/monthly quota exceeded | Rejected without partial writes. |
| Tenant A requests Tenant B resource/booking | No disclosure; denied. |
| Branch A staff requests Branch B booking | Denied. |
| Customer requests another customer's booking | Denied. |
| Client tampers with price/status/actor/tenant | Server ignores or rejects; authoritative values retained. |
| Duplicate idempotency key | Original result returned; no duplicate booking/event/payment. |
| Reschedule to unavailable slot | Old booking remains intact. |
| Revoked membership | Next server request denied. |
| Manual ledger retry | No duplicate entry; booking status remains independent. |
| Audit inspection | Actor, action, time and safe context present; no secrets/PII leakage. |

Stop-ship: any cross-tenant/branch disclosure, double booking, unauthorized transition, quota bypass, duplicate ledger entry or missing audit event for a privileged mutation.

## 11. Implementation sequence after review
1. Inspect exact live commercial tenant, membership, branch and license definitions, indexes, helper signatures and grants.
2. Agree canonical branch identity and a sports-specific provisioning contract; do not reuse restaurant branch RPC.
3. Confirm product/plan catalog migration separately; do not apply proposed catalog SQL without explicit approval.
4. Prepare a migration draft with verified names/types, constraints, indexes and rollback plan.
5. Review RLS policies and RPC grants individually; test with synthetic accounts in isolated staging.
6. Run concurrency and isolation tests before any pilot tenant is activated.
7. Only after passing, request separate approval to create the named pilot tenant and owner membership.
8. Keep public booking, live push and real payments disabled until their separate security/device acceptance gates pass.

## 12. Explicit non-actions
This specification does not apply SQL, enable extensions, change RLS, create or alter RPCs, grant/revoke privileges, create a company, invite users, create branches/resources, issue a license, activate a tenant, send notifications, or merge the development branch into main.
