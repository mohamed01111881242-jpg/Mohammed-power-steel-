# Sports Pilot — Architecture Decision Record

**Inspection date:** 2026-12-20  
**Target branch:** `feature/maaref-commercial-platform`  
**Supabase project:** `llkxjglbxxsrhagjfhqx`  
**Status:** evidence-based design decisions; no SQL applied and no production data changed.

This record resolves the six design questions left open in `sports-branch-resource-provisioning-contract.md`. It is a design decision, not authorization to apply migrations or provision a tenant.

## 1. Verified live facts

Read-only inspection confirmed:

- `commercial.business_tenants`, `tenant_memberships`, `tenant_branches`, and `tenant_organization_links` currently contain zero rows.
- `commercial.tenant_branches.branch_organization_id` is unique and references `public.organizations(id)`; it is already the canonical branch-to-organization mapping.
- `commercial.tenant_branches` also stores `tenant_id` and `brand_organization_id`, so a branch is already tied to one tenant and one brand organization.
- `public.organizations.account_type` currently allows `company` but has no sports-specific type. `commercial.tenant_organization_links.unit_type` allows only `restaurant` and `delivery_company`.
- `commercial.tenant_memberships` has tenant-wide roles `owner`, `admin`, and `member`.
- `public.memberships` is organization-scoped and supports `owner`, `admin`, `manager`, and `staff`. A branch organization can therefore provide a natural branch-specific membership boundary.
- Public membership RLS does not permit arbitrary invitation writes by ordinary users: its insert policy only allows a user to insert their own membership for an organization they created. A trusted, narrowly authorized invitation RPC is required for adding another branch member.
- `private.commercial_scope_access_allowed(text, uuid, text)` is only a capability lookup; it does not authenticate the caller or establish tenant/branch membership.
- The live product catalog currently has no `booking_management` product and no product plans. The proposed catalog migration defines `booking_management` and `sports_pilot_30d`, but it remains unapplied.
- `btree_gist` is not installed. No extension was enabled.

## 2. Decision 1 — canonical organization and branch identity

**Decision: reuse the existing generic organization records and the existing canonical tenant branch table. Do not add another branch registry.**

- `commercial.business_tenants.mapped_organization_id` is the tenant's brand-level organization identity.
- `commercial.tenant_branches.id` remains the sole canonical branch ID.
- `commercial.tenant_branches.branch_organization_id` points to the branch's canonical `public.organizations` row. Its existing unique constraint prevents one organization from being attached as multiple tenant branches.
- For the sports pilot, the brand and branch organization rows use the existing generic `account_type = 'company'`; the sports-specific identity belongs in a one-to-one sports branch profile, not in a generic account-type check.
- Keep the branch organization unlisted (`is_listed = false`) and unverified during the pilot. Do not expose it in public discovery.
- The provisioning RPC must verify that the brand organization equals the tenant's mapped organization (or create/attach it through a separately authorized owner flow), and that the branch organization is not already linked to another tenant.
- Do not create a `tenant_organization_links` row for sports in this pilot. Its current unit-type constraint is intentionally narrow, and the sports profile provides the typed association without widening a shared generic constraint.

The canonical organization row owns the branch name and the existing city/phone fields. The sports profile may own sports-specific operational metadata such as timezone, currency, and a precise facility address/map reference; it must not create a competing branch identity.

## 3. Decision 2 — sports branch representation

**Decision: add a one-to-one typed extension keyed by the canonical tenant branch.**

Proposed logical table: `commercial.sports_branch_profiles` (name remains subject to final migration review).

Required invariants:
- exactly one profile per `tenant_branch_id`;
- the profile's tenant must equal the tenant on the referenced `tenant_branches` row;
- the profile is not a second branch ID and cannot be moved between tenants;
- facilities reference the sports profile; bookable resources reference a facility and carry tenant/branch scope;
- composite tenant/branch foreign keys should enforce parent-child scope wherever the existing schema can support them; add the necessary unique parent key only in the reviewed migration.

This avoids changing `public.organizations.account_type`, `commercial.tenant_organization_links.unit_type`, or the restaurant-specific branch RPC.

## 4. Decision 3 — branch staff membership and invitations

**Decision: use two distinct membership layers, each for its own purpose.**

1. `commercial.tenant_memberships` remains the tenant-level SaaS membership and license/tenant access gate.
2. `public.memberships` on the specific `branch_organization_id` is the branch-scoped staff identity and role record:
   - `owner` / `admin`: only where the tenant-level role and explicit permission also allow the action;
   - `manager`: branch manager for that one branch organization;
   - `staff`: booking desk/reception for that one branch organization.

A branch member must pass both checks: active membership in the tenant and an active role membership on the exact branch organization. An organization membership by itself must never grant commercial tenant access. A tenant membership by itself must never grant access to every branch's bookings.

A dedicated invitation RPC is required because the current direct INSERT policy cannot safely invite another user. It must validate the inviter's active tenant role, branch scope, permission, invitee identity, role ceiling, and audit the invitation. Do not broaden the existing RLS insert policy. Do not allow a branch manager to appoint tenant admins/owners or to invite staff into sibling branches.

The booking RPCs must map `staff` to a limited reception capability set; role text alone is not authorization.

## 5. Decision 4 — product, plan, and entitlement identifiers

**Decision: retain the exact codes in the existing proposed catalog artifact; do not invent a second catalog naming scheme.**

- Product: `booking_management`
- Plan: `sports_pilot_30d`
- Pilot duration: 30 days
- Price: 0 EGP for this controlled internal pilot only
- Proposed quotas: 1 branch, 2 resources, 8 staff, 100 monthly bookings
- Sports template entitlement: `booking.template.sports`
- Booking-specific entitlement keys remain in `supabase/proposed/20261220_booking_management_sports_pilot_catalog.sql`.

**Important live-state correction:** these codes are not present in the live catalog yet. The product and plan seed is only a proposal. The existing license RPC requires a product lifecycle of `pilot` or `available` and an active plan. Therefore the catalog migration must be reviewed and separately approved before any tenant license can be issued.

Every booking operation must check the active license window and the relevant copied `license_entitlements` on the server. UI feature flags are not enforcement.

## 6. Decision 5 — authorization model

**Decision: every sports RPC performs complete authorization itself; the existing scope helper is never treated as a complete access check.**

Required order for every command:
1. require a real authenticated `auth.uid()`;
2. load and lock/validate the active tenant;
3. require an active `commercial.tenant_memberships` row for that user and tenant;
4. resolve the canonical branch from `commercial.tenant_branches` and prove its tenant and brand mapping;
5. require an active `public.memberships` row for the same user on that exact `branch_organization_id` when the action is branch-scoped;
6. verify the user's role ceiling and a dedicated sports permission key;
7. verify the active booking license and the exact feature/quota entitlement;
8. validate the target resource/booking belongs to the resolved tenant and branch;
9. write the mutation and its audit event in one transaction.

Proposed permission namespace:
- `sports.branches.create`, `sports.branches.read`, `sports.branches.update`
- `sports.facilities.manage`, `sports.resources.manage`
- `sports.hours.manage`, `sports.closures.manage`, `sports.pricing.manage`
- `sports.bookings.read`, `sports.bookings.create`, `sports.bookings.update`, `sports.bookings.cancel`
- `sports.reports.read`

Do not reuse `tenant.manage_restaurants`, `reports.read`, or the capability helper as a substitute for membership checks. The capability helper may be called only as one additional delegation check after authentication and scope have been established. Exact function grants and SECURITY DEFINER behavior must be reviewed individually before implementation.

## 7. Decision 6 — booking overlap enforcement

**Decision: do not install `btree_gist` for the first draft. Use a resource-row lock plus an in-transaction conflict recheck as the initial enforcement design.**

The future booking command must:
- lock the canonical resource row with `SELECT ... FOR UPDATE`;
- validate resource/facility/branch status, hours, closures and maintenance;
- query blocking bookings for the same resource and overlapping half-open interval `[start, end)`;
- insert the booking and initial status event in the same transaction;
- rely on a unique idempotency key to make retries safe.

All writes must pass through the trusted booking RPC; no direct client insert/update path may bypass the lock. A concurrent test must prove that two overlapping requests produce exactly one accepted blocking booking. If the test or deployment architecture cannot guarantee this, stop and revisit a database exclusion constraint. Enabling `btree_gist` remains a separate reviewed decision and is not approved by this record.

## 8. Implementation order after these decisions

1. Review the proposed booking catalog seed and its exact entitlements; do not apply it automatically.
2. Prepare a new migration draft for sports branch profiles, facilities, resources, schedules, closures, pricing and branch-scoped invitations.
3. Prepare the trusted sports provisioning and invitation RPC contracts with explicit grants and authorization checks.
4. Prepare booking RPCs with resource locking, overlap checks, idempotency, state history and audit.
5. Add per-table RLS or a reviewed RPC-only access strategy; RLS enabled with zero policies is not sufficient for direct client access.
6. Test with synthetic users only: owner, admin, branch manager, reception, accountant/read-only, unrelated tenant member, revoked member and anonymous caller.
7. Verify cross-tenant/branch isolation and concurrent booking behavior before creating any pilot tenant or real membership.
8. Keep public booking, public discovery, live push, real payments, open teams, player discovery and all real minor data disabled.

## 9. Explicit non-actions

This decision record did not:
- execute SQL or apply any migration;
- create or alter a tenant, user, membership, license, branch, facility, resource or booking;
- change table definitions, constraints, indexes, RLS, policies, grants, functions or extensions;
- enable `btree_gist`;
- publish a public booking page or send notifications;
- merge the development branch into `main` or manually dispatch a workflow.

The next executable artifact must still be a reviewed migration draft, not a production change.
