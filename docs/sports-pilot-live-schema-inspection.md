# Sports Pilot — Live Supabase Schema Inspection

**Inspection date:** 2026-12-20  
**Project:** `al-maaref-platform` (`llkxjglbxxsrhagjfhqx`)  
**Method:** read-only catalog queries and metadata inspection.  
**Status:** verified schema findings; no database writes or migrations performed.

## 1. Environment confirmation

- Supabase project status: `ACTIVE_HEALTHY`.
- PostgreSQL engine: 17.12.
- Existing `commercial` schema has 26 tables; RLS is enabled on all 26.
- `pgcrypto` is installed.
- `btree_gist` is not installed.
- The `commercial` schema currently has no direct policies in `pg_policies`; current access is designed around reviewed RPCs rather than direct table policies. This must be revisited table-by-table when sports tables are introduced.
- No sports booking/facility/resource tables were found in `commercial`. Existing booking-like public tables are bus/courier workflows and are not reusable as sports reservations.

## 2. Relevant commercial structures already present

### `commercial.business_tenants`
- `id uuid`, `display_name text`, `source_type text`, `reseller_id uuid`, `created_by uuid`, `status text`, contact fields, optional `mapped_organization_id uuid`, timestamps.
- Tenant status defaults to `pending`.

### `commercial.tenant_memberships`
- `tenant_id uuid`, `user_id uuid`, `member_role text`, `membership_status text`, invitation and activation timestamps.
- Roles constrained to `owner`, `admin`, `member`; statuses include invited/active/suspended/revoked.
- Unique tenant/user pair and one-active-owner partial unique index already exist.

### `commercial.products`, `product_plans`, `plan_entitlements`
- Product catalog supports lifecycle `planned`, `in_development`, `pilot`, `available`, `retired`.
- Product kinds support platform/module/standalone/bundle/integration.
- Plan billing period supports monthly/quarterly/yearly/one_time/custom.
- Plan entitlements store key/value JSONB.
- The proposed booking product/plan seed file is compatible with these inspected column and check-constraint shapes, but remains unapplied and still needs a separate review.

### `commercial.tenant_licenses`, `license_entitlements`
- Licenses reference tenant, product, and a product-plan pair; status supports pending/trialing/active/grace/suspended/expired/cancelled.
- License entitlement rows copy plan entitlements.
- The existing issue-license RPC requires an active plan and product lifecycle pilot/available.

### `commercial.tenant_branches`
- Existing columns: id, tenant_id, brand_organization_id, branch_organization_id, branch_status, created_by, timestamps.
- Branch status currently supports only active/archived.
- It uniquely maps a branch organization and links it to tenant and brand organization.
- It does not itself define sports facilities, pitches, resource capacity, opening hours, closures, or booking schedules.

### `commercial.tenant_organization_links`
- Existing columns: tenant_id, organization_id, unit_type, status, created_by, timestamps.
- Critical constraint: `unit_type` currently allows only `restaurant` and `delivery_company`.
- Organization link is unique per organization.
- It cannot currently represent a sports facility/club/venue as a typed commercial operating unit without a reviewed schema change.

## 3. Existing organization model is not sports-ready

- `public.organizations.account_type` currently permits company, contractor, workshop, factory, professional, supplier, customer, restaurant, and delivery_company.
- It does not include a sports venue/facility type.
- Existing `commercial_tenant_create_branch` is restaurant-specific:
  - requires `tenant.manage_restaurants`;
  - requires linked unit_type=restaurant and organization account_type=restaurant;
  - reads restaurant-related license products and branch entitlements;
  - creates a restaurant organization and membership;
  - copies restaurant menu items and restaurant operating hours.
- This RPC must not be reused for a sports branch.

## 4. Authorization helper finding

The inspected `private.commercial_scope_access_allowed(text, uuid, text)` is SECURITY DEFINER with an empty search_path. Its body only looks up an `owner_access_policies` row and returns `is_allowed` (default false). It does **not** independently authenticate the caller, verify tenant membership, verify tenant status, or resolve branch membership.

Therefore:
- It is a capability lookup, not a complete authorization decision.
- Every sports RPC must independently authenticate and resolve active tenant membership/role and branch scope before relying on this capability result.
- Never expose this helper as a standalone client authorization API.
- Review exact EXECUTE grants before introducing any new RPC.

## 5. Booking overlap dependency

- PostgreSQL 17 is available.
- `btree_gist` is not currently installed.
- A GiST exclusion constraint combining tenant/resource equality and timestamp-range overlap would require a reviewed extension enablement or an alternative lock-based design.
- Do not enable extensions automatically. The next implementation draft should compare:
  1. approved `btree_gist` + partial exclusion constraint for blocking booking states; and
  2. transaction-level resource-row locking plus conflict recheck.
- Whichever design is selected must pass a true concurrent-request test. A frontend availability check is insufficient.

## 6. Concrete blockers before an executable sports migration

1. Decide the canonical sports organization type and whether sports venues should be represented through a new `tenant_organization_links.unit_type` and `organizations.account_type` value, or through a dedicated sports tenant-unit table. Do not widen constraints casually.
2. Define the sports branch provisioning RPC. It must not copy restaurant menus/hours or depend on `tenant.manage_restaurants`.
3. Decide whether sports branch metadata is stored on the canonical tenant branch record, a sports branch extension table, or a separate typed unit; avoid creating a second conflicting branch identity.
4. Define resource/facility tables and composite tenant/branch foreign keys.
5. Decide the overlap enforcement strategy and whether extension enablement is approved.
6. Verify existing capability-key conventions and implement role + branch scope checks in each server-side RPC.
7. Define table access strategy: reviewed RPC-only access versus specific RLS policies. RLS enabled with zero policies does not itself grant safe application access.
8. Add idempotency and status-transition protections, then test with synthetic users in an isolated environment.

## 7. Recommended next deliverable

Prepare a **sports branch and resource provisioning contract** before SQL:
- tenant owner creates a typed sports unit using a sports-specific capability and active booking license;
- unit maps to exactly one canonical tenant branch;
- branch has one or more facilities;
- each facility owns bookable resources;
- branch manager/reception membership and branch scope are explicit;
- no public page, public discovery, live push or real payments in pilot.

After that contract is reviewed, prepare a migration draft using only verified names/types and include rollback and test SQL.

## 8. Explicit non-actions

This inspection did not insert/update/delete data, create a tenant or membership, create a product or plan, issue a license, create a branch/facility/resource, enable `btree_gist`, modify constraints, alter RLS/policies/grants/functions, send notifications, or change production configuration.
