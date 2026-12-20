# Sports Facility Booking Schema — Draft Review

**Date:** 2026-12-20  
**Branch:** `feature/maaref-commercial-platform`  
**Draft:** `supabase/proposed/20261220_sports_facility_booking_schema.sql`  
**Status:** proposed SQL only; not in `supabase/migrations`; not executed.

## What the draft defines

The draft contains 11 RLS-enabled tables:

1. `sports_branch_profiles` — typed extension of the canonical `commercial.tenant_branches` row.
2. `sports_facilities` — physical venue within that branch.
3. `sports_booking_resources` — independently bookable pitch/court.
4. `sports_branch_staff` — branch-scoped role/status extension linked to the existing tenant and organization membership layers.
5. `sports_resource_weekly_hours` — local-time weekly opening windows.
6. `sports_resource_time_blocks` — closures, maintenance and owner blocks.
7. `sports_resource_price_rules` — server-resolved standard/peak/date override rules.
8. `sports_bookings` — booking state, time interval, server price snapshot and idempotency fingerprint.
9. `sports_booking_status_events` — booking state history.
10. `sports_manual_payment_entries` — manual test ledger, separate from booking state.
11. `sports_booking_audit_events` — branch-scoped audit trail.

## Static review performed

- Uses the existing canonical branch ID; no second sports branch identity.
- Adds a composite `(tenant_id, id)` unique key on `commercial.tenant_branches` so child tables can enforce tenant/branch consistency with composite foreign keys.
- Facility, resource, schedule, closure, pricing, booking, event and manual-ledger references carry tenant and branch scope.
- Booking price-rule reference is composite-scoped to the same tenant and branch.
- Booking idempotency is unique by tenant, actor and idempotency key; the request fingerprint is stored for safe retry comparison in the future RPC.
- Blocking booking statuses are indexed separately; overlap must still be serialized by the trusted RPC using a resource row lock.
- All 11 new tables have RLS enabled in the draft.
- No client grants, RLS policies, RPCs, extensions, seed rows or data writes are included.
- No actual database migration or provisioning was run.

## Mandatory review before any execution

### A. Existing membership consistency

The current `public.memberships` table has no active/revoked state. The new `sports_branch_staff.staff_status` is therefore the pilot-specific branch access gate. The invitation RPC must prove that:
- the referenced organization membership belongs to the same user;
- its organization is exactly the `branch_organization_id` resolved from the canonical tenant branch;
- the user also has an active tenant membership;
- the branch staff row is active and the role/permission is sufficient.

The draft deliberately does not trust a client-supplied membership ID as proof of branch scope.

### B. Access model and Data API exposure

RLS enabled without policies does not provide an application workflow. Before exposing these tables:
- decide whether all access is through narrowly scoped RPCs or reviewed per-table policies;
- inspect actual schema exposure and table grants;
- do not grant `anon`;
- do not issue blanket `authenticated` grants;
- review every SECURITY DEFINER function, fixed search_path, caller identity check and EXECUTE grant individually.

### C. Booking correctness

The booking RPC is not part of this SQL draft. It must atomically:
1. authenticate and resolve tenant, tenant membership, branch, branch organization membership, sports staff status and permission;
2. validate active tenant, license and feature/quota entitlements;
3. lock the target resource row `FOR UPDATE`;
4. validate facility/resource status, local schedule, closures and maintenance;
5. resolve price on the server and snapshot the rule;
6. check overlapping `pending` / `confirmed` reservations using half-open intervals;
7. compare the stored request fingerprint on idempotency retry;
8. write booking, initial status event and audit record in one transaction.

Concurrent acceptance test: two simultaneous overlapping requests for one resource must result in exactly one blocking booking. Adjacent intervals must both be accepted. If resource-row locking is not guaranteed for every write path, stop and separately review an exclusion constraint and `btree_gist`.

### D. Configuration validation not expressed as simple CHECK constraints

Trusted configuration RPCs must additionally reject:
- overlapping weekly hours for the same resource/day/effective dates;
- ambiguous active price-rule windows at the same priority;
- invalid timezone names;
- resource activation when its facility or branch profile is inactive;
- quotas exceeded by resources, staff or monthly bookings;
- overnight schedule windows (phase one requires two explicit windows);
- currency mismatch between profile, rule and booking snapshot.

### E. Audit and lifecycle

- Audit and status-event rows must be append-only through the approved access path.
- No cascade deletion of bookings, manual ledger entries, status events or audit history.
- Suspend/disable controls must prevent new bookings without deleting configuration or history.
- All updated timestamps must be set by trusted RPCs or reviewed triggers; this draft does not create timestamp triggers.
- Manual payment entries are test bookkeeping only and do not prove money settlement.

### F. Pilot scope stays closed

No tenant, owner, staff or customer is created by this draft. Use synthetic identities only after a separate staging setup. Public booking, discovery, payment gateway, real payment collection, live push, open teams, player profiles and all real minor data remain disabled.

## Explicit next gate

First complete a function-by-function authorization and RPC contract review. Then run the draft in isolated staging, inspect advisors and actual RLS/grants, and pass cross-tenant, cross-branch, role, quota, idempotency and concurrency tests. Only after those checks should a separate, explicit approval be requested to promote/apply a migration.

This document is not approval to execute SQL.
