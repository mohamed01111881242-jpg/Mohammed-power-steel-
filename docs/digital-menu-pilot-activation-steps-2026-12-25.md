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
The existing `tenant.manage_restaurants` capability is deliberately not used. It also protects broader restaurant operating-unit and branch administration. The pilot uses a separate `tenant.restaurant_checkout_pilot` capability, checked by the atomic checkout entitlement helper. The owner policy RPC proposal adds this key to the approved permission allowlist. The owner console exposes it as a separate checkbox.

## Owner-console sequence
1. Set the `digital_menu` product lifecycle to `pilot`.
2. Create an active EGP 0 plan for `digital_menu`, code `pilot_30d`, billing period `custom`.
3. Set the plan entitlement `restaurants.max` to the JSON number `1`.
4. For the الشرقاوي tenant only, enable `tenant.restaurant_checkout_pilot`. Do not enable `tenant.manage_restaurants`, `tenant.manage_catalog`, or `tenant.manage_orders` as part of this pilot.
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
- Owner console cache version: `commercial-owner.js?v=8`.
- Static regression assertions added for the tenant restriction, read-only zero price, exact plan requirements, dedicated capability, and fixed RPC amount.
- Owner console safety workflow run `51704358461`: success, including HTML/JavaScript wiring checks and the added assertions.
- Atomic checkout proposal workflow run `51704269328`: success, including disposable PostgreSQL proposal application, authorization, pricing, rollback, anon denial, direct API RLS, and concurrency checks.
- These are development/fixture validations only. They do not constitute a production migration, tenant activation, or checkout release.
