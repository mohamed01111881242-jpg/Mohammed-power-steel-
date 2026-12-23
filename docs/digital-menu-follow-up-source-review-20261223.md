# Digital Menu Follow-up Source Review — 2026-12-23

**Branch:** `feature/maaref-commercial-platform`  
**Scope:** Read-only source review of restaurant menu, tenant-unit, branch, storefront, and handoff migrations.  
**Decision:** NO-GO remains. No production database was accessed or changed.

## Additional verified findings

1. **The new visibility migration does not repair menu-table RLS.** The base migration `20261130180000_restaurant_menu_and_delivery_areas.sql` defines menu insert/update policies that require `organizations.account_type = 'restaurant'`. Commercial restaurant operating units are created with `account_type = 'company'` and are identified by an active `commercial.tenant_organization_links` row with `unit_type = 'restaurant'`. The follow-up migration `20261223120000_commercial_public_menu_unit_visibility_fix.sql` rewrites three RPC definitions only; it does not replace the menu-table RLS policies. Consequently, the RPC visibility adjustment alone cannot establish that commercial company-owned restaurant units can manage their menu rows.

2. **The handoff RPC still rejects commercial company-type restaurant units.** `20261216170000_save_restaurant_food_order_handoff.sql` explicitly requires the selected organization to have `account_type = 'restaurant'`. The follow-up visibility migration does not patch this function. A customer order directed to a commercial operating unit stored as `company` can therefore fail when the checkout saves handoff details, even if the storefront RPC returns that unit.

3. **The checkout still has no transactional server-side pricing boundary.** `restaurant-checkout.html` sends browser-calculated line prices/add-on totals to `restaurant_order_items`, inserts `service_requests`, inserts order lines, then calls the separate handoff RPC. The order is not one atomic server transaction, and prices are not re-read and recalculated by a server-side checkout function in the reviewed path.

4. **Order-item table definition remains unverified.** The checked restaurant-specific migrations create menu items, delivery coverage, add-ons, price options, delivery links, and handoff persistence. The migration directory does not contain a migration with an obvious restaurant-order-items table name, and an exact code-search query did not return a matching definition. This is not proof that the table is absent from the actual database or from an unindexed/historical source. Obtain an authoritative schema-only export or a disposable database reconstructed from the complete migration ledger before writing against it.

5. **The current migration tests are structural, not behavioral.** `supabase/tests/commercial-public-tenant-storefront-checks.sql` inspects function-definition text and grants. It does not demonstrate tenant-isolated reads/writes, actual publication, public menu retrieval, company-unit menu CRUD, branch menu CRUD, or customer checkout completion against PostgreSQL.


6. **Branch storefront visibility does not re-check the parent brand link.** The public storefront unions active `tenant_branches` rows into its visible restaurant set using only `tenant_id` and `branch_status='active'`. Unlike the operating-unit path, it does not also require the parent `brand_organization_id` to remain linked to the tenant with `unit_type='restaurant'` and `status='active'`. If a brand operating-unit link is suspended while its branch records remain active, those branches may still be included in the public storefront. The storefront query should join the parent brand link and fail closed unless that link remains active.

7. **No isolated Supabase development branch is currently available.** The connected project listing showed the Maaref project, but its development-branch list is empty. Creating a Supabase development branch may incur usage charges and is not authorized by the current instruction set, so no branch was created. The existing GitHub isolated-replay workflow remains blocked by historical migration gaps, duplicate migration versions, and missing bootstrap sources; it is not a usable PostgreSQL test environment yet.

## Required safe implementation order

- [ ] Recover authoritative schema and migration ledger in an isolated environment.
- [ ] Design menu RLS for an explicitly linked, active restaurant operating unit, active tenant, authorized organization membership, and `tenant.manage_restaurants` capability. Do not grant broad company access.
- [ ] Update handoff authorization to accept only the correct restaurant unit/branch linked to the targeted tenant, with active-link and ownership checks; preserve customer/request ownership checks.
- [ ] Confirm the actual `restaurant_order_items` table schema, constraints, triggers, RLS, and grants.
- [ ] Replace browser-trusted checkout writes with one authenticated transactional RPC that validates customer ownership, restaurant/branch linkage, item availability, options, add-ons, quantities, and server-side prices, then atomically creates the request, order lines, and handoff.
- [ ] Add positive and negative PostgreSQL tests for tenant isolation, unauthorized users, inactive links, wrong unit types, forged prices, invalid add-ons/options, unavailable items, quantity bounds, duplicate retries, and rollback on failure.
- [ ] Complete owner branding/publication workflow and review whether the public phone field is an explicitly designated business contact.
- [ ] Run browser E2E using synthetic data only, including mobile storefront, checkout, restaurant order receipt, and delivery handoff.

## Safety boundary

No SQL was applied. No production Supabase objects, rows, grants, or RLS policies were changed. No change was made to `main`, product lifecycle, licensing, publication, or payments.
