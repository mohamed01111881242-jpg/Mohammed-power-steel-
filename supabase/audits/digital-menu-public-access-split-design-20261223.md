# Public Menu Access — Safe Split Design (Commercial vs Standalone)

Date: 2026-12-23
Branch: `feature/maaref-commercial-platform`
Based on read-only live catalog/policy inspection.

## Decision

Do not remove anonymous public menu access globally. Preserve standalone restaurant listings, but ensure a restaurant organization that is or has been linked to a commercial tenant cannot fall back to the standalone-public rule merely because its current link is inactive.

## Canonical classification

For a restaurant organization ID, classify it as:

1. **Commercial-managed** if it appears in either:
   - `commercial.tenant_organization_links.organization_id`; or
   - `commercial.tenant_branches.branch_organization_id` or `brand_organization_id`.

   This classification is independent of current link/branch status. An inactive, suspended or revoked commercial relationship must not silently turn the restaurant into a standalone public restaurant.

2. **Standalone** only if no commercial tenant relationship exists in any of those canonical columns.

This prevents an inactive commercial tenant from bypassing publication controls by falling through to the standalone rule. If the business intentionally converts a commercial branch into a standalone restaurant, that must be an explicit audited ownership-mode transition, not an accidental absence of an active link.

## Intended public SELECT predicate

A future server-side predicate/helper for an available menu item should require:

- menu item `is_available=true`; and
- either:

  **Standalone path**
  - parent organization exists, is `account_type='restaurant'`, and `is_listed=true`;
  - no commercial relationship exists for that organization in tenant organization links or tenant branches.

  **Commercial path**
  - parent organization exists and is `account_type IN ('company','restaurant')`; do not require legacy `is_listed=true` because tenant publication is the commercial visibility control;
  - an active tenant exists;
  - tenant branding has `public_enabled=true`;
  - a valid current license/entitlement for `maaref_core` or `digital_menu` permits at least one restaurant;
  - organization is an active linked restaurant (`unit_type='restaurant'`) or an active branch of that tenant;
  - for a branch, the tenant/brand association is valid and the branch is active. The branch row alone is not sufficient: require an active `tenant_organization_links` row for the same `tenant_id` and `brand_organization_id`, with `unit_type='restaurant'`;
  - reject orphaned branch rows even when their own tenant, license, publication and branch status look active.

The commercial path must use the same eligibility semantics as `commercial_public_tenant_storefront`, to avoid two different definitions of "published". The development branch contains `20261223120000_commercial_public_menu_unit_visibility_fix.sql` to update the existing branch-creation, publication and storefront RPCs to this company/restaurant unit model. The live production RPC definitions inspected on 2026-12-23 still have the older `account_type='restaurant'` and `is_listed=true` checks, so that migration is a prerequisite to deploying the new helper.

## Implementation shape

Prefer a narrowly scoped `SECURITY DEFINER` predicate helper with:
- fixed empty search_path;
- fully schema-qualified object names;
- no caller-controlled SQL or dynamic identifiers;
- explicit `auth.uid()` not required for the genuinely public read decision;
- owner-controlled execute grants only to the roles that need the policy;
- safe handling of multiple commercial relationships (public only if at least one complete active/published relationship is valid; do not let an inactive relationship mask another valid tenant unless product policy says otherwise).

Then replace only the public SELECT policy for menu items with the helper predicate. Preserve the authenticated restaurant-manager ALL policy and its membership enforcement. Do not grant anon access to commercial tenant tables.

Alternative architecture: revoke anon base-table SELECT and expose a carefully scoped public RPC/view for all public menu use cases. This is more invasive because current independent restaurant clients may query menu items directly; do not choose it without tracing all current clients and compatibility tests.

## Verified current-state facts

- `restaurant_menu_items` has anon SELECT table privilege.
- Its public SELECT policy checks availability and a listed restaurant organization, but not commercial tenant publication, license or active tenant link/branch state.
- `organizations` has a separate anon public-directory policy for listed organizations.
- The public commercial storefront RPC independently checks active tenant, public_enabled, license entitlement, verified custom domain, active tenant restaurant link/branch, listed restaurant and available menu item.
- `storefront.js` uses the commercial public storefront RPC; it does not directly select `restaurant_menu_items`.
- No tenant or customer/order rows were queried in this design review.

## Required regression matrix

| Case | Anonymous direct menu SELECT | Commercial storefront RPC |
|---|---|---|
| Standalone listed restaurant, available item | Allow | Not applicable |
| Standalone unlisted restaurant | Deny | Not applicable |
| Commercial tenant published + licensed + active link | Allow | Allow |
| Commercial tenant unpublished | Deny | Deny |
| Commercial tenant expired/no eligible license | Deny | Deny |
| Commercial tenant paused/inactive | Deny | Deny |
| Commercial link inactive/revoked | Deny | Exclude restaurant |
| Commercial branch inactive | Deny | Exclude branch |
| Commercial branch active + tenant eligible + active brand link | Allow | Allow |
| Commercial branch active but missing active tenant-brand link | Deny | Exclude branch |
| Item unavailable | Deny | Exclude item |
| Restaurant unlisted | Deny | Exclude restaurant |
| Commercial link inactive but restaurant still listed | Deny (must not fall through to standalone) | Exclude unless another valid relationship |
| Restaurant with two tenants, one valid and one invalid | Allow only if a complete valid relationship exists; audit ambiguous ownership | Include only through valid relationship |
| Authenticated restaurant manager edits own menu | Existing manager policy continues to allow | Not applicable |
| Authenticated unrelated user edits menu | Deny | Not applicable |

## Required tests before any production migration

1. Anonymous REST/PostgREST SELECT on `restaurant_menu_items` for every matrix row.
2. Anonymous execution of `commercial_public_tenant_storefront` with valid slug, invalid slug, unverified host, verified host, paused tenant and expired license.
3. Cross-tenant branch isolation and duplicate tenant relationship cases.
4. Confirm standalone public menu behavior remains byte-for-byte compatible at the API contract level.
5. Confirm restaurant manager INSERT/UPDATE/DELETE still obeys organization membership.
6. Test policy performance with EXPLAIN on representative schema in disposable PostgreSQL.
7. Apply only through a reviewed migration in an isolated replayable database; production change requires explicit approval.

## Release gate

No policy or grant change has been applied. Current production remains unchanged. The existing direct anon table path remains a security release blocker for commercial menus until this split is implemented and tested. No main merge and no claim of commercial menu readiness.
