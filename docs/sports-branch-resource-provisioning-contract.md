# Sports Branch & Resource Provisioning Contract

Status: design contract only — not executable SQL
Date: 2026-12-20
Target branch: feature/maaref-commercial-platform
Pilot: Maaref Sports Pilot / El Obour branch
Scope: commercial tenant provisioning for a sports-facility booking business

## 1. Purpose and non-goals

This contract defines the safe, repeatable way to provision a sports business branch and its bookable resources under an existing commercial tenant. It is the design gate before writing executable migrations or RPCs.

The pilot is an administrative booking-system trial. It does not create a public marketplace listing, accept public bookings, collect real payments, or send live customer notifications.

This contract does not provision a real tenant, branch, facility, user, membership, license, or resource. It does not modify Supabase, RLS, grants, functions, constraints, or extensions.

## 2. Architectural decision

### 2.1 Preserve one canonical tenant branch

commercial.tenant_branches.id remains the single canonical branch identity for a tenant. Do not create a second sports-specific branch identifier that can drift from it.

A sports branch is represented by:
- one existing commercial.tenant_branches row;
- one typed sports-unit record that references that branch;
- one or more facility records owned by that typed unit;
- one or more bookable resources (pitches/courts) owned by a facility.

The sports-unit record is an extension of branch meaning, not a replacement branch registry.

### 2.2 Prefer a typed sports-unit table over widening generic enums in the pilot

Do not widen public.organizations.account_type or commercial.tenant_organization_links.unit_type as an incidental part of the pilot. The latter currently has a narrow set of allowed values and the existing branch-creation RPC is restaurant-specific.

Recommended design for review: a new typed table such as commercial.sports_branch_profiles keyed by tenant_branch_id, with unique constraint on tenant_branch_id, and foreign keys to the owning tenant and branch. It may also reference the branch organization for traceability. This avoids pretending a sports venue is a restaurant or changing shared generic constraints before impact analysis.

Before implementation, inspect the exact current foreign-key and uniqueness constraints and decide whether the profile should reference tenant_id redundantly for tenant-safe composite foreign keys. Enforce that the profile's tenant matches the referenced branch's tenant; do not rely on client-supplied tenant IDs.

### 2.3 Do not reuse restaurant provisioning

commercial_tenant_create_branch is restaurant-specific: it checks restaurant permissions and entitlements and creates/copies restaurant data. It must not be repurposed for sports. Implement a separate sports provisioning RPC after the authorization model is reviewed.

## 3. Provisioning prerequisites

A sports branch may be provisioned only when all are true:
1. The commercial tenant exists and is active.
2. The caller is authenticated and has an active tenant membership with an explicitly scoped sports-branch provisioning permission.
3. The tenant has an active license that includes the booking product and the sports/venue template entitlement.
4. The requested branch identity is new for that tenant, or the request is an idempotent retry of the same provisioning operation.
5. The operation has a stable idempotency key and an audit reason.
6. The target organization/branch mapping is validated server-side; no caller-supplied organization or branch identifier is trusted without ownership checks.

If any prerequisite fails, abort without partial active resources.

## 4. Proposed domain model

Names below are proposed logical names, not approved database identifiers.

### 4.1 Sports branch profile
- tenant_id
- tenant_branch_id (unique; canonical branch FK)
- sports_activity_code (initially football_facility)
- profile_status (draft, active, suspended, archived)
- timezone (pilot default Africa/Cairo)
- currency_code (pilot default EGP)
- created_at, created_by, updated_at

The branch profile must not duplicate branch name, address, or ownership as an independent source of truth if those already belong to canonical organization/branch records. Define the authoritative source for each field during schema review.

### 4.2 Facilities
A facility is a physical venue or operational site within a branch.
- belongs to exactly one sports branch profile;
- has a stable ID, display name, facility type, status, and optional address/map reference;
- supports active, inactive, maintenance, and archived lifecycle states;
- may contain multiple bookable resources.

### 4.3 Bookable resources
A resource is the actual reservable pitch/court/space.
- belongs to exactly one facility;
- has a resource type (for example football_5_a_side, football_7_a_side);
- has a capacity and optional dimensions/notes;
- has a status (active, inactive, maintenance, archived);
- is bookable only when both its facility and branch profile are active.

For the first pilot, configure two synthetic resources only: one seven-a-side pitch and one five-a-side pitch. These are configuration examples, not real records.

### 4.4 Operating hours and closures
- Weekly opening hours are defined per branch or facility with explicit timezone.
- Exceptions include holidays, one-off closures, and partial-day closures.
- Maintenance blocks are resource-specific and must block overlapping reservations.
- A closed branch/facility/resource cannot accept a reservation even if a client submits a direct request.

### 4.5 Pricing rules
- Support standard and peak pricing windows.
- Store currency explicitly (EGP for the pilot).
- Resolve price server-side from the applicable rule and booking duration.
- Do not accept a client-submitted total as authoritative.
- No payment gateway, online collection, refunds, or settlement is enabled in this pilot.

## 5. Membership and role scope

Required role concepts:
- tenant owner;
- tenant administrator;
- branch manager;
- booking desk/reception;
- optional accountant (read-only financial summaries in pilot);
- synthetic customer/player for test bookings only.

Every branch-scoped staff membership must carry an explicit scope to the canonical tenant_branch_id. A branch manager must not gain access to sibling branches by default. Reception can manage bookings only within assigned branches and permitted actions. Accountant access must not imply booking modification or tenant administration.

Do not grant platform-admin privileges to tenant staff. Do not let a tenant administrator create or promote another tenant owner through ordinary staff-management flows.

Role names alone are not authorization. Each RPC must check authenticated identity, active tenant membership, tenant state, branch scope, permission key, and relevant license entitlement server-side.

## 6. Permission contract

Proposed permission keys for review:
- sports.branches.create
- sports.branches.read
- sports.branches.update
- sports.facilities.manage
- sports.resources.manage
- sports.hours.manage
- sports.closures.manage
- sports.pricing.manage
- sports.bookings.read
- sports.bookings.create
- sports.bookings.update
- sports.bookings.cancel
- sports.reports.read

Do not map these to broad permissions such as reports.read or restaurant-management permissions. Do not assume the current private.commercial_scope_access_allowed helper is a complete authorization check: its inspected behavior is only a capability lookup and does not establish caller identity, tenant membership, tenant status, or branch membership.

Before any RPC is executable, define a reviewed authorization wrapper or equivalent explicit checks for all of those conditions. Do not change existing grants or functions as part of this design-only step.

## 7. License and entitlement enforcement

Provisioning must verify an active booking license and the sports template entitlement. Each later feature operation must check its own entitlement server-side, not merely hide a UI control.

The pilot entitlement set should be limited to:
- branch and facility setup;
- resource setup;
- opening hours and closures;
- pricing rules;
- internal booking calendar;
- booking status and audit history;
- manual payment-status recording for test data;
- basic operational reports.

Feature flags and license entitlements are separate: a feature may be licensed but disabled for the pilot, or enabled in the pilot while remaining unavailable to another tenant.

## 8. Safe creation sequence

A future provisioning RPC should execute atomically where possible, in this logical order:
1. Authenticate caller and validate tenant membership/permission.
2. Lock or validate the active tenant and active license/entitlements.
3. Validate idempotency key and detect an existing completed request.
4. Create or validate the organization/branch mapping without duplicating a canonical branch.
5. Create the canonical tenant_branches row if this is genuinely a new branch.
6. Create exactly one sports branch profile for that canonical branch.
7. Create facilities and resources from a validated server-side template.
8. Create opening-hours and pricing defaults as draft configuration.
9. Create branch-scoped staff memberships only from explicit invitations/authorized user IDs.
10. Write an audit record with actor, tenant, branch, idempotency key, and created object IDs.
11. Return a compact result containing canonical branch ID and created resource IDs.

Do not auto-create real staff or customer accounts. Do not make the branch publicly discoverable or bookable at the end of provisioning.

## 9. Idempotency, concurrency, and rollback

- A retry with the same idempotency key and same normalized payload must return the original result, not duplicate branches/resources.
- Reuse of the same key with a different payload must fail clearly.
- Enforce unique constraints for one profile per canonical branch and stable resource codes within their intended parent.
- Use database transactions for the provisioning unit. If external side effects are later added, use an outbox and compensating actions rather than pretending the database transaction covers them.
- If provisioning fails before commit, no partially active branch/profile/facility/resource set may remain.
- Archiving a branch must not silently delete booking history or financial audit records.

## 10. Booking and resource integrity requirements

Before any pilot booking API is enabled, enforce:
- no overlapping confirmed/pending reservations for the same resource, except where a reviewed status rule explicitly releases the slot;
- no reservation outside opening hours;
- no reservation intersecting a closure or maintenance block;
- valid duration and start/end ordering;
- server-side timezone conversion and consistent storage convention;
- concurrency-safe slot allocation (two simultaneous requests cannot both reserve the same resource/time);
- duplicate submission protection;
- audit history for create, confirm, reschedule, cancel, and manual payment-status changes.

A database exclusion constraint may be considered after extension and migration review; btree_gist was not installed at the time of inspection. Do not install extensions or choose an enforcement mechanism without an explicit migration review.

## 11. Pilot safety boundaries

For the first pilot:
- use synthetic test identities and synthetic bookings only;
- no real minors or personal data for minors;
- no public booking page;
- no public discovery/search listing;
- no live FCM/push or SMS/WhatsApp notifications;
- no online payment or real collection;
- manual payment status is test bookkeeping only;
- no scout/public player profile or public player statistics;
- no real customer onboarding until tenant isolation and authorization tests pass.

The under-17 guardian-consent and separate photo/scout-consent flows remain mandatory product requirements for a later sports-player phase, but are outside this provisioning pilot. Do not collect those data in this pilot.

## 12. Required verification before enabling pilot operations

### Schema and mapping
- one canonical branch per tenant branch;
- sports profile tenant matches branch tenant;
- every facility belongs to one profile;
- every resource belongs to one facility;
- no restaurant-only assumptions or cross-tenant references.

### Authorization and isolation
- unauthenticated caller denied;
- inactive tenant/license denied;
- wrong tenant denied;
- wrong branch denied;
- branch manager limited to assigned branch;
- reception denied pricing/admin actions unless explicitly granted;
- accountant read-only;
- tenant staff cannot invoke platform-admin functions.

### Booking integrity
- overlapping concurrent requests cannot both succeed;
- closures and maintenance block slots;
- operating hours and timezone boundaries are correct;
- reschedule/cancel produce audit history;
- retries are idempotent.

### Feature gates
- no public endpoint accidentally exposes pilot resources;
- no live notification or payment integration can be triggered;
- disabled entitlements are rejected server-side.

## 13. Rollback and operational containment

Before pilot activation, provide a reviewed disable switch that prevents new bookings without deleting configuration or history. A branch can be suspended while preserving audit records. Rollback must not cascade-delete tenant membership, booking history, or payment-status audit records.

Any future database migration must include:
- exact preconditions and affected objects;
- forward migration;
- rollback/containment plan;
- RLS and RPC authorization review;
- test cases and expected outcomes;
- explicit statement of whether it changes grants, policies, functions, constraints, or extensions.

## 14. Open decisions before executable SQL

These are deliberate design gates, not assumptions:
1. Which existing organization record is the canonical legal/business identity for the sports branch, and which table owns its address/name?
2. Should the sports profile reference a generic branch organization directly, or should a separate sports-organization mapping be introduced?
3. What is the authoritative source for branch-scoped staff membership and invitations?
4. Which exact existing license/product/entitlement codes should be reused for booking and the sports template?
5. What is the approved authorization primitive for tenant + branch + permission checks, given the current scope helper is insufficient?
6. What database-level overlap enforcement mechanism is approved after extension review?

No executable SQL should be authored until these questions are answered and the exact proposed migration is reviewed.

## 15. Current implementation status

This document is a design artifact only. No database objects, data, grants, policies, RPCs, extensions, tenants, memberships, licenses, branches, facilities, resources, or public endpoints were changed or created.
