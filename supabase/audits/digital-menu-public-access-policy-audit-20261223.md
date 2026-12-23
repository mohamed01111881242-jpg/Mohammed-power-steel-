# Digital Menu Public Access — Read-only Security Audit

Date: 2026-12-23
Branch: `feature/maaref-commercial-platform`
Supabase project: `llkxjglbxxsrhagjfhqx`

## Scope

Read-only inspection of PostgreSQL function definitions, function ACLs, table grants, RLS flags and policies. No tenant, restaurant, menu, customer or order rows were read. No production DDL/DML, grants, policies or functions were changed. No merge to `main`.

## Confirmed positive controls

1. `public.commercial_public_tenant_storefront(p_slug, p_host)` is `STABLE SECURITY DEFINER`, uses an empty search_path, and requires exactly one of slug or host.
2. Slug resolution requires an active tenant, `tenant_branding.public_enabled=true`, an eligible license/entitlement, and a matching slug.
3. Custom-domain resolution additionally requires `custom_domain_status='verified'`.
4. The RPC only emits restaurant organizations in active tenant restaurant links or active tenant branches, requires restaurant account type and `is_listed=true`, and returns only available menu items.
5. `anon` has execute on this public storefront RPC, as required for public menus.
6. Tenant-management RPCs inspected do not grant execute to `anon`; they require authenticated users and perform owner/admin or capability checks.
7. Commercial tenant tables inspected have RLS enabled and no anon table grants appeared in the inspected table-grant results.

## Confirmed public-table exposure path

The live RLS policy on `public.restaurant_menu_items` named `Public can view listed restaurant menus` grants SELECT to both `anon` and `authenticated` when:
- the item is `is_available=true`; and
- its organization is a restaurant with `is_listed=true`.

That policy does **not** additionally check the owning commercial tenant's `tenant_branding.public_enabled`, active menu license/entitlement, or active tenant link/branch state.

The table also grants `SELECT` to `anon`. Therefore a caller can query the REST table endpoint under the ordinary RLS policy without going through `commercial_public_tenant_storefront`. Structurally, this creates a second public-read path for available items belonging to listed restaurants, including a commercial tenant's restaurant if its organization remains listed, even when the tenant storefront RPC would reject the tenant due to publication/license/link state.

This is a confirmed policy-path mismatch from catalog definitions. It is **not** a claim that a particular tenant's menu is currently exposed: no live tenant/menu rows were inspected and no anonymous HTTP request was attempted.

## Required decision before remediation

First establish whether `Public can view listed restaurant menus` is intentionally required for standalone/non-commercial restaurant listings. If yes, do not globally remove it.

Safer target design:
- keep public standalone restaurant discovery working under its own explicit publication state;
- ensure tenant-managed restaurant menus are readable publicly only when their tenant publication, license and active branch/link conditions pass;
- avoid broad anon SELECT on the base table if a controlled public RPC/view can serve both use cases;
- retain authenticated restaurant-manager CRUD under tenant/organization membership checks;
- test direct PostgREST SELECT as anon, public RPC by slug, verified host, unpublished tenant, expired license, paused tenant, inactive branch/link, unlisted restaurant, unavailable item, and standalone restaurant compatibility.

## Frontend review

`storefront.js` calls `commercial_public_tenant_storefront` for its public data and does not itself issue a direct `restaurant_menu_items` select. The risk above is therefore an alternate direct API access path, not the normal storefront UI path.

## Release status

- Public storefront RPC: positive server-side publication/license checks observed.
- Base-table anon read policy: release/security decision required because it bypasses some commercial publication gates.
- No remediation applied.
- No production changes.
- No main merge.
- No GitHub Actions run confirmed for this audit commit.
