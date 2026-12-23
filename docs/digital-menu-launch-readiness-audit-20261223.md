# Digital Menu Launch Readiness Audit — 2026-12-23

**Branch:** `feature/maaref-commercial-platform`  
**Decision:** NO-GO for paid/public launch. This is a source review only; no production database or customer data was accessed or changed.

## Verified source findings

1. **Checkout trusts browser-calculated prices.** `customer.html` builds the food-order description, `budget_max`, and `restaurant_order_items` payload from `sessionStorage` cart values. Each line sends `unit_price_egp`, `addons`, `extras_total_egp`, and `line_total_egp` supplied by the browser. The reviewed path does not call a server-side pricing function that re-reads the menu item, selected price option, and add-ons and recalculates totals.
2. **Checkout is not atomic.** It inserts `service_requests`, then inserts `restaurant_order_items`, then calls `save_food_order_handoff`. Failure after the first write can leave a partial order. The UI correctly blocks duplicate resubmission after a partial write, but this is a support recovery path, not a transactional checkout.
3. **Order-item schema source is unverified.** The checkout writes to `public.restaurant_order_items`. The reviewed base file `supabase/schema.sql` defines `service_requests` but not `restaurant_order_items`; the restaurant-specific migrations reviewed add menu items, add-ons, delivery linkage, price options, and handoff details, but no order-item table definition was identified. This must be checked against an isolated test database and the full migration history before writing a migration or claiming the table exists.
4. **Commercial restaurant units do not match the restaurant dashboard filter.** `commercial_tenant_create_operating_unit` deliberately stores restaurant operating units as `organizations.account_type='company'` and identifies them through `commercial.tenant_organization_links.unit_type='restaurant'`. However, `restaurant.html` filters memberships to `account_type==='restaurant'`. The commercial brand unit can therefore be omitted from the restaurant dashboard. The table RLS policies in the legacy restaurant menu migration also constrain writes to `account_type='restaurant'`; any change must add an explicit active tenant-link and tenant capability check, not broadly allow all company accounts.
5. **Public storefront exposes a phone field.** `commercial_public_tenant_storefront` includes `o.phone` in each public restaurant object and `storefront.js` displays it. Confirm this is intended public business contact information and is not a private owner/customer number before launch.
6. **Owner publication UX is incomplete.** The storefront and publication RPCs exist, but the reviewed restaurant dashboard does not provide the tenant owner flow to save brand identity/slug, publish/unpublish, and inspect publication/license errors. A storefront URL alone is not proof of a complete owner workflow.
7. **Database verification is blocked.** The isolated Actions workflow previously stopped at migration-history preflight (duplicate migration versions, unnumbered SQL, and missing historical schema sources) before PostgreSQL tests applied the new storefront migration. The success of a separate preview deployment does not validate database behavior.

## Required implementation sequence

- [ ] Recover/verify the canonical isolated database schema and migration history. Do not use production and do not invent a replacement schema.
- [ ] Confirm `restaurant_order_items` exists, with its actual columns, foreign keys, constraints, RLS policies, and grants.
- [ ] Implement one authenticated transactional checkout RPC: validate customer ownership and selected restaurant; re-read available menu item and option/add-on prices; validate quantities and add-on selections; calculate all line totals and food total on the server; insert request, order lines, and handoff details atomically; return the created order ID and server-calculated totals.
- [ ] Add negative tests: forged unit price, forged add-on price, invalid option, unavailable/deleted item, cross-restaurant item, zero/negative/oversized quantity, duplicate retry, and unauthorized request.
- [ ] Resolve commercial restaurant identity safely through active `tenant_organization_links` with `unit_type='restaurant'`, active tenant, membership, and `tenant.manage_restaurants` capability. Update dashboard discovery and menu RLS together; do not open company-wide menu access.
- [ ] Review public fields and remove any private phone/contact data from public JSON unless explicitly designated public.
- [ ] Complete owner branding/slug/publication UI using authenticated tenant context from server-side authorization, not a trusted URL tenant ID.
- [ ] Fix the isolated migration preflight and run the full isolated PostgreSQL suite.
- [ ] Run browser E2E with synthetic tenant/menu/customer: publish -> open public slug -> choose item/option/add-ons -> checkout -> restaurant receives complete order -> delivery handoff -> status updates. Include a mobile viewport.
- [ ] Only after all checks pass: generate/test QR for the published URL and consider a controlled pilot. Keep product lifecycle and production unchanged until separate approval.

## Safety boundary

No migration was applied. No production Supabase objects, rows, grants, or RLS policies were changed. No merge to `main` was made. No real tenant was created and no payments were enabled.
