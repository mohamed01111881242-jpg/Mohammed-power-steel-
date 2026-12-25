# Food order atomic v2 — release boundary review (2026-12-25)

## Scope and safety

This review is based on read-only inspection of the live Supabase schema and data plus disposable PostgreSQL CI. No production migration, RPC replacement, lifecycle change, owner-policy change, main-branch write, or deployment was performed.

## Disposable PostgreSQL verification

- Run 37 (51701341726, commit 85a5e4b0968bc064bc71e04fc0bff4fe521d22bb) passed static checkout safety and JavaScript syntax, disposable fixture creation, inspected request-trigger dependency closure, proposal application to disposable PostgreSQL, atomic order/pricing/idempotency/authorization/rollback regression, and anonymous-role denial.
- Run 37 failed at the direct API RLS boundary test. The exact error was: Not authorized to inspect this organization subscription. The fixture subscription feature check evaluates its membership guard before the negative test reaches the expected direct-write denial.
- Commit 3c84c28d9220ff4de0b1370f180057d4b0054482 narrows test exception handling: SQLSTATE 42501 is accepted, or SQLSTATE P0001 only when the exact message is Not authorized to inspect this organization subscription; all other exceptions are re-raised.
- Run 38 (51701555563) for that correction completed successfully. Every job step passed, including the direct API RLS boundary regression and concurrent same-key checkout tests.

The fixture is a focused structural and authorization-boundary fixture, not a full clone of every live RLS policy, trigger, FK dependency, or production index. Passing it does not equal a production migration replay.

## Live commercial authorization facts (read-only)

The checkout proposal currently validates customer organization existence/type, actor membership in the customer organization, restaurant organization existence/type/listed status, menu item ownership/availability, and server-side price-option/add-on snapshots.

The proposal does not yet verify commercial tenant, organization-link, branch, license, product lifecycle, and license entitlement authorization before accepting a restaurant order.

Live commercial records inspected:
- digital_menu lifecycle is in_development.
- maaref_core lifecycle is in_development.
- Test restaurant tenant الشرقاوي للكبدة is active and has an active restaurant organization link and active branch mapping.
- There are currently no tenant license rows or license entitlement rows for that tenant.
- No tenant.manage_restaurants allow-policy row was returned by the read-only query.

Therefore a production-ready commercial entitlement gate cannot be claimed or silently enabled. Its rule must be specified and tested against direct and reseller tenants, tenant status, mapped organization, active branch, product lifecycle, license validity/grace, and explicit entitlement values. The current tenant has no license/entitlement rows, so strict gating will block it until an owner-approved commercial setup is completed.

## Required before release

1. Complete corrected RLS boundary and same-key concurrency CI on the latest commit.
2. Add exact live-schema authorization fixtures for commercial tenant, organization link, branch, product, license, and entitlement relations.
3. Add role-matrix tests for anon, authenticated non-member, customer member, restaurant member, and platform admin; include direct table access and RPC execution ACL.
4. Define how direct and reseller tenants acquire restaurant capability, and whether trial/grace licenses qualify.
5. Only after approval, implement the commercial authorization gate and separately approve lifecycle or owner-access policy changes.
6. Run a reviewed migration replay against a disposable environment reproducing relevant live constraints and triggers before any production deployment.

## Explicitly not done

- No production SQL writes or migrations.
- No change to commercial.products.lifecycle_status.
- No insert/update to commercial.owner_access_policies.
- No deployment, main merge, CNAME activation, or production checkout enablement.


## Additional live RLS gap — menu editing vs commercial entitlement (read-only, 25 December 2026)

The recovered original migration \`20261127215046_restaurant_menus_and_delivery_coverage\` defines the \`Restaurant managers manage menu\` policy on \`public.restaurant_menu_items\`. Its write predicate checks only that the caller has an \`owner\`, \`admin\`, or \`manager\` row in \`public.memberships\` for the restaurant organization. It does not check a commercial tenant license, product lifecycle, or \`tenant.restaurant_checkout_pilot\`.

The current \`restaurant.html\` menu editor writes directly to \`restaurant_menu_items\` under that policy. The atomic checkout proposal separately checks the dedicated pilot capability, but that checkout gate does not protect menu CRUD.

Release implication: a tenant-linked restaurant manager may be able to edit the catalog even when the tenant has no active digital-menu license. This is a distinct authorization gap and must be resolved server-side (RLS or a tightly scoped RPC) before commercial pilot release. Do not rely on hiding the editor in HTML. The final rule must preserve the intended behavior for non-tenant marketplace restaurants while requiring tenant entitlement for tenant-linked brand and branch restaurants; test both paths and the owner/admin/manager/staff/customer role matrix in disposable PostgreSQL.

No production policy, table, menu row, product, plan, capability, license, or checkout flag was changed during this review.


## Digital menu catalog entitlement gate — 25 December 2026

The original manager-only menu write policy has been replaced in the proposal with a server-side license check. The pilot now separates:
- \`tenant.digital_menu_pilot\`: catalog editing for tenant-linked brand/branch restaurants;
- \`tenant.restaurant_checkout_pilot\`: atomic order checkout.

The owner console exposes both as distinct permissions, restricts them to the approved pilot tenant, and requires both before issuing a zero-price 30-day pilot license. The restaurant workspace calls the read-only \`restaurant_menu_management_status(uuid)\` preflight, disables the menu form on any error or denial, and hides edit/toggle/delete controls when not entitled. The RLS policy remains authoritative, so direct API calls are denied even if a client bypasses the UI.

The disposable fixture now includes direct and reseller tenants, grace and expired licenses, a development-only product, a branch organization, a standalone marketplace restaurant, a tenant missing the catalog capability, and owner/staff/non-member actors. Regression checks cover the helper, preflight RPC, direct menu UPDATE, and anon ACL. The full CI run is still the release gate; no live policy or UI deployment has been applied.


## Disposable PostgreSQL 17 verification result — 25 December 2026

<https://github.com/mohamed01111881242-jpg/Mohammed-power-steel-/actions/runs/51795197086> completed successfully on commit \`333b9f95052822c10ff2093d40e92253c41c65a3\`.

Passed steps:
- static safety and JavaScript syntax for checkout and restaurant workspace;
- disposable live-schema fixture and inspected trigger dependency closure;
- digital-menu catalog entitlement proposal compilation;
- atomic checkout proposal compilation;
- atomic order, authoritative pricing, idempotency/replay, payload mismatch, tenant authorization, rollback and notification/timeline regression;
- anonymous checkout denial;
- direct API RLS boundary checks;
- concurrent same-key checkout tests.

The same regression run passed the new digital-menu matrix: direct tenant, reseller/grace tenant, tenant branch, and standalone marketplace menu editing; denial for expired license, development-only product, missing catalog capability, staff and non-member; plus menu-status RPC and anonymous ACL checks.

The owner-console static workflow also passed in run [51794831256](https://github.com/mohamed01111881242-jpg/Mohammed-power-steel-/actions/runs/51794831256), including the two-capability pilot preflight and owner-only permission controls.

This is a successful disposable PostgreSQL test, not a production migration or live user/device acceptance. The digital-menu product remains \`in_development\`, the zero-price pilot plan and license do not exist in production, and the checkout release flag remains false. No production data/schema or deployment was changed.


## Production policy and RPC reconciliation — read-only verification 25 December 2026

Live Supabase inspection confirms:
- \`public.restaurant_menu_items\` has RLS enabled and retains the original \`Restaurant managers manage menu\` policy. Its write predicate checks only an organization membership role of owner/admin/manager; it does not check tenant license status or \`tenant.digital_menu_pilot\`.
- Authenticated has table INSERT/UPDATE privileges; anon does not. Thus RLS is the decisive boundary and the original policy is insufficient for tenant-linked restaurants.
- \`public.commercial_public_tenant_storefront(text,text)\` exists in production and validates tenant active status, license lifecycle/status/dates, positive \`restaurants.max\`, public slug or verified custom domain. Its live definition does not yet check the dedicated \`tenant.digital_menu_pilot\` capability.
- \`public.commercial_tenant_set_publication(uuid,boolean)\` exists and requires an active owner, \`tenant.manage_profile\`, eligible license, public slug/verified domain, and a listed restaurant with an available item. Its live definition does not yet check \`tenant.digital_menu_pilot\`.
- \`public.restaurant_menu_management_status(uuid)\` is absent in production. \`public.commercial_tenant_restaurant_branches_readonly(uuid,uuid)\` is also absent. The development UI calls the former and therefore intentionally fails closed when it is missing.

The development proposal adds these missing gates/RPCs and replaces the original menu write policy. Its disposable PostgreSQL regression now covers direct and reseller/grace licenses, menu-only without checkout, standalone marketplace compatibility, active branch catalog editing, expired/development/no-capability denial, insert/update/delete, owner/admin/manager scope, cross-tenant denial, staff/non-member denial, public storefront, publish/unpublish, verified-domain-only behavior, and tenant-owner branch inventory isolation.

Verification boundary: the latest full disposable PostgreSQL 17 food-order/menu run passed on commit \`b5a85b9a5c8569dd8e02bd783744a14d2788da6d\`; the owner-console static/typecheck run also passed on that commit. These are development-branch tests only. No production DDL, policies, grants, RPCs, or data were changed.

**Release blocker remains:** apply/review the original migration-compatible proposal only after exact-schema replay and explicit approval. Until then, the existing production policy and missing menu-management preflight RPC mean the commercial digital-menu pilot is not ready to activate.
