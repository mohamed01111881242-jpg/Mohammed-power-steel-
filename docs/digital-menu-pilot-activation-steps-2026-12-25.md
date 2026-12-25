# Digital menu pilot — controlled activation

## Approved scope
- Tenant: الشرقاوي للكبدة
- Tenant ID: `37750f99-02d4-436e-bb12-c26956b6601b`
- Product: `digital_menu`
- Pilot duration: 30 days
- Price: EGP 0
- Entitlement: `restaurants.max = 1`
- No public sale, no reseller grant, no new operating units, and no additional branches.

## Dedicated permission boundary
The existing `tenant.manage_restaurants` capability is deliberately not used. It also protects broader restaurant operating-unit and branch administration. The pilot now uses two separate tenant-scoped capabilities: `tenant.digital_menu_pilot` for catalog CRUD and `tenant.restaurant_checkout_pilot` for atomic checkout. The owner policy RPC proposal adds both keys to the approved permission allowlist. The owner console exposes them as separate checkboxes and requires both before issuing the pilot license.

## Owner-console sequence
1. Set the `digital_menu` product lifecycle to `pilot`.
2. Create an active EGP 0 plan for `digital_menu`, code `pilot_30d`, billing period `custom`.
3. Set the plan entitlement `restaurants.max` to the JSON number `1`.
4. For the الشرقاوي tenant only, enable both `tenant.digital_menu_pilot` and `tenant.restaurant_checkout_pilot`. Do not enable `tenant.manage_restaurants`, `tenant.manage_catalog`, or `tenant.manage_orders` as part of this pilot.
5. Issue a `trialing` license for 30 days at EGP 0 using the dedicated pilot license form.

## Important execution boundary
The current Supabase MCP SQL connection has `auth.uid() = NULL` and `private.is_platform_admin() = false`. The owner-issued RPCs intentionally require an authenticated platform-owner session. Do not spoof JWT claims, bypass the owner RPCs with direct table writes, or attribute an action to a different actor. Therefore no production tenant, product, plan, policy, or license row has been changed by this preparation. The actual activation must be performed from the authenticated Maaref owner console after the scoped-capability SQL proposal is reviewed and applied through the approved database change process.

## Checkout release gate
The atomic checkout UI remains fail-closed. The commercial entitlement tests run against disposable PostgreSQL only. A passing fixture suite does not activate production checkout. Production activation still requires:
- reviewed/apply-approved SQL for the dedicated pilot capability;
- owner-console creation of the plan, entitlement, scoped policy, and trial license;
- read-only verification of the exact tenant/license/policy rows;
- full production-schema replay and a real customer/restaurant Android/browser test;
- separate explicit approval to open checkout.

## Files
- `supabase/proposals/digital-menu-pilot-capability-proposal-2026-12-25.sql`
- `supabase/proposals/food-order-atomic-v2-proposal-2026-12-25.sql`
- `commercial-admin.html`
- `commercial-owner.js`

## Latest development verification — 2026-12-25
- Owner console hardening commit: `e5125b95132bfed6c0f6d892062e674ebae3b000` (fixed tenant ID, fixed zero price, and exact active EGP `pilot_30d` plan checks).
- Owner console cache version: `commercial-owner.js?v=9`.
- Static regression assertions added for the tenant restriction, read-only zero price, exact plan requirements, dedicated capability, and fixed RPC amount.
- Owner console safety workflow run `51704358461`: success, including HTML/JavaScript wiring checks and the added assertions.
- Atomic checkout proposal workflow run `51704269328`: success, including disposable PostgreSQL proposal application, authorization, pricing, rollback, anon denial, direct API RLS, and concurrency checks.
- These are development/fixture validations only. They do not constitute a production migration, tenant activation, or checkout release.

## Owner-console readiness gate hardening (2026-12-25)

The owner console now shows a read-only preflight panel before issuing the 30-day pilot license. It checks the target tenant is active, the digital-menu product lifecycle is `pilot`, the selected plan is active `pilot_30d` at EGP 0, both tenant-scoped `tenant.digital_menu_pilot` and `tenant.restaurant_checkout_pilot` policies are allowed, and the plan entitlement `restaurants.max` is exactly 1. Any missing or unreadable prerequisite keeps issuance disabled.

The readiness check is fail-closed across asynchronous races: changing product/plan invalidates older in-flight checks, and the submit handler consumes the boolean preflight result. The button is re-gated after submission; it is never blindly re-enabled in a `finally` block. A local isolated V8 behavior check verified: valid entitlement enables, an entitlement other than 1 remains disabled, and a stale result cannot enable the button after the selected plan changes.

This panel is not a substitute for server-side authorization. The license RPC and atomic checkout RPC remain the authoritative enforcement points. The checkout release flag remains false. No production rows, lifecycle values, plans, entitlements, permissions, licenses, main branch, Pages deployment, or custom domain were changed by this hardening.


## Duplicate-submit hardening (2026-12-25)

The pilot license form now has an explicit in-flight submission guard. A second submit is ignored while the first request is pending, and asynchronous readiness refreshes cannot re-enable the submit button until the issuance attempt finishes. The static owner-console regression test asserts the in-flight guard, the final readiness recheck, and the disabled-state invariant. This is a UI safety layer only; server-side authorization remains authoritative. No production rows were changed.

## Live production catalog reconciliation — read-only checkpoint (2026-12-25 13:17 UTC)
- Confirmed the live product row exists: code digital_menu, name المنيو الإلكتروني, product_kind standalone, lifecycle_status in_development, owner_controlled true.
- No product_plans row is currently attached to digital_menu. The proposed pilot_30d EGP 0 plan is not live.
- The production commercial schema does contain tenant_branding (brand name, logo, colors, public slug/domain and public_enabled) and tenant_branches (tenant, brand organization, branch organization, branch status). These may be reused after confirming restaurant tenant/organization mapping; do not create duplicate branch/branding systems without that reconciliation.
- The live restaurant menu data table is restaurant_menu_items with item fields, addons JSONB and price_options JSONB. No separate restaurant_menus or restaurant_menu_categories table was returned by the live table inventory. A public menu publication/QR flow must therefore be verified against existing storefront/branding routes or designed as a reviewed additive schema before pilot activation.
- The product lifecycle, plan, scoped capability and trial license remain unchanged in production. No pilot license was issued and checkout remains fail-closed.

## Original migration recovery and live preflight — read-only, 25 December 2026

The production migration registry (\`supabase_migrations.schema_migrations\`) retains the exact original SQL statements. This provides an authoritative recovery source even though the corresponding \`supabase/migrations/*.sql\` files were not found at the expected repository paths on the development branch.

Recovered and reviewed the original deployed statements for:
- \`20261127214952_add_restaurants_and_delivery_accounts\`
- \`20261127215046_restaurant_menus_and_delivery_coverage\`
- \`20261201195221_restaurant_menu_addons\`
- \`20261212174654_restaurant_menu_price_options\`
- \`20261213143635_restaurant_order_items_snapshots\`
- \`20261214084519_restaurant_order_operations_and_dashboard\`
- \`20261219195009_commercial_tenant_branding_and_dashboard\`
- \`20261219195011_commercial_tenant_operating_units\`
- \`20261219195018_commercial_tenant_restaurant_branches\`
- \`20261219195020_commercial_public_tenant_storefront\`

The existing \`restaurant.html\` is already a single restaurant workspace with menu item CRUD, price options, add-ons, weekly hours, accepted-order preparation, pickup GPS, delivery-partner linking, and operational metrics. The existing branch RPC creates a separate restaurant organization, copies the brand menu and weekly hours, and intentionally does not copy pickup GPS.

Fresh production preflight for the approved pilot tenant (read-only):
- tenant status: active;
- active restaurant organization links: 1;
- active branch rows: 1;
- digital_menu lifecycle: \`in_development\`;
- maaref_core lifecycle: \`in_development\`;
- digital_menu plan rows: 0;
- tenant license rows: 0;
- allowed \`tenant.manage_restaurants\` / \`tenant.restaurant_checkout_pilot\` policy rows: 0;
- pilot capability entitlement rows: 0.

Therefore the existing branch row does not make the product commercially entitled. The owner console preflight must remain disabled until product lifecycle, active zero-price pilot plan, dedicated scoped capability, and the 30-day trial license are created through the authenticated owner flow. No production rows were changed.


## Tenant menu CRUD authorization proposal — 25 December 2026

The original live migration's \`Restaurant managers manage menu\` RLS policy checked only organization membership. That allowed a tenant-linked restaurant owner/admin/manager to edit \`restaurant_menu_items\` even without a valid commercial menu license.

The proposal now replaces that policy with a server-side \`private.restaurant_tenant_menu_is_entitled(uuid)\` check:
- standalone marketplace restaurants retain the existing organization-role behavior;
- tenant-linked brand restaurants and branches require active tenant status, active/trialing/grace license within its validity window, \`digital_menu\` or \`maaref_core\` product lifecycle \`pilot|available\`, positive \`restaurants.max\`, matching reseller contract/grant when applicable, and the dedicated \`tenant.digital_menu_pilot\` permission;
- restaurant membership roles remain owner/admin/manager only;
- checkout remains separately gated by \`tenant.restaurant_checkout_pilot\`.

The disposable PostgreSQL fixture now exercises direct tenant, reseller grace, branch, standalone marketplace, expired license, development-only product, missing catalog permission, staff, non-member, and anonymous ACL paths. This is proposal-only until the latest CI run passes. No production policy was changed.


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


## Branch workflow reconciliation — read-only production review

The live production RPCs commercial_tenant_branch_dashboard and commercial_tenant_create_branch already exist. They require an active tenant owner/admin membership, tenant.manage_restaurants, an active linked brand restaurant, and a valid branches.max license entitlement. Branch creation copies the current menu and weekly hours into a new branch organization and intentionally does not copy pickup GPS coordinates. The proposed commercial_tenant_restaurant_branches_readonly RPC is a separate scoped inventory reader; it is not present in production yet. The development proposal and disposable regression verify owner/admin inventory access, manager denial, tenant isolation, and no access without the menu capability.

This confirms that branch creation itself is not the missing production function. The missing parts are the dedicated menu entitlement on the menu write/publication/storefront paths, the menu-management preflight RPC, and the scoped read-only branch inventory RPC.
