# Proposed booking product catalog migration — review only

**State:** draft, not applied.  
**Target:** Supabase project `llkxjglbxxsrhagjfhqx`; code branch `feature/maaref-commercial-platform`.  
**Purpose:** prepare an owner-controlled booking product and a zero-price, 30-day sports pilot plan. This migration does not create a tenant or enable public traffic.

## Why this is the next safe step

The existing commercial catalog has no `booking_management` product or product plans. The existing license RPC only issues a license when the product is in `pilot` or `available` and an active plan exists. Seeding the product and plan is therefore a prerequisite to creating the pilot tenant/license.

## Proposed catalog values

- Product code: `booking_management`
- Product name: نظام معارف للحجوزات وإدارة المواعيد
- Product kind: `standalone`
- Lifecycle: `pilot`
- Plan code: `sports_pilot_30d`
- Plan duration: 30 days
- Price: 0 EGP (internal controlled pilot only; not a public offer)
- Branches: 1
- Resources: 2 (seven-a-side + five-a-side)
- Staff: 8
- Monthly bookings: 100
- Advanced time-based pricing: enabled for testing
- Public booking, payments gateway, deposits, external push, public discovery, open teams and team joining: disabled

The two resources are to be created later under a sports-specific resource model. They are not restaurant branches or restaurant records.

## Migration artifact

The adjacent SQL file `supabase/proposed/20261220_booking_management_sports_pilot_catalog.sql` is an idempotent catalog seed proposal. It uses existing `commercial.products`, `product_plans`, and `plan_entitlements` tables. It does not modify RLS, grants, RPCs, tenant records, or live settings.

## Required checks before applying

1. Confirm no one has independently created the same product or plan since this read-only inspection.
2. Confirm the 30-day free pilot and quotas (1 branch, 2 resources, 8 staff, 100 monthly bookings).
3. Validate the migration against the live constraints in a disposable/staging project first.
4. Review how the application resolves booking entitlements; a seeded entitlement is not proof the backend enforces it.
5. Apply only after separate explicit approval.

## What remains after this catalog seed

A second, separately reviewed migration is still required for sports-specific branches/facilities, resources, weekly availability, closures, booking records, overlap prevention, status history, audit events, tenant/branch-scoped RLS, and trusted RPCs. Do not reuse `commercial_tenant_create_branch`: it is restaurant-specific and creates restaurant records.

Then implement and test the owner setup flow, invite the registered owner, issue the 30-day trial license, create the pilot branch and two facilities, and only activate after cross-tenant and booking concurrency tests pass.

## Safety boundary

No SQL in this proposal has been run. No Supabase data, schema, policy, grant, RPC, Auth setting, Firebase configuration, tenant, membership, license, branch or facility was changed.
