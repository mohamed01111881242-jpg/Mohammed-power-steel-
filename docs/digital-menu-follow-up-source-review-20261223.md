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


## Read-only live catalog recovery (2026-12-23)

To preserve the free tier, no Supabase development branch was created. Instead, a read-only catalog inspection was performed against the existing project. No customer/order rows were selected; only table metadata, constraints, RLS policy definitions, function definitions, and migration ledger metadata were inspected. No DDL/DML, migrations, or production data changes were run.

### Schema facts now confirmed from the live catalog

- `public.restaurant_order_items` **does exist** in the current database. Its columns are: `id`, `request_id`, `restaurant_organization_id`, `menu_item_id`, `item_name`, `variant_name`, `quantity`, `unit_price_egp`, `addons`, `extras_total_egp`, `line_total_egp`, and `created_at`. It has foreign keys to `service_requests`, `organizations`, and `restaurant_menu_items`. It has RLS enabled. The earlier statement that its schema was unverified is now resolved for this live project; it was not resolved from repository source alone.
- `public.restaurant_menu_items` has `addons` and `price_options` JSONB columns and RLS enabled.
- `public.service_requests` includes `parent_request_id`, `targeted_provider_organization_id`, `request_type`, and the food-order request fields used by checkout.
- `commercial.tenant_organization_links`, `commercial.tenant_branches`, and `commercial.tenant_branding` exist with the expected tenant, organization, unit type/status, branch parent/child, and publication fields.

### Live RLS findings (catalog only)

- `Restaurant managers manage menu` checks organization membership and, in its WITH CHECK expression, requires `organizations.account_type='restaurant'`. It does not currently include the commercial tenant-link/capability path for a restaurant operating unit stored as `company`.
- `restaurant_order_items_customer_insert` requires the target restaurant organization to have `account_type='restaurant'`; it does not currently admit a linked commercial restaurant unit stored as `company`.
- The public menu SELECT policy also relies on `account_type='restaurant'` and `is_listed=true`. Public tenant storefront access should continue to be mediated by the published storefront RPC rather than broadening this legacy table policy to every company.

### Live function findings (catalog only)

- The 8-argument `public.save_food_order_handoff` overload validates the target request and customer ownership, but explicitly rejects any target organization whose account type is not `restaurant`.
- `private.create_restaurant_food_order_delivery_request` also explicitly requires `account_type='restaurant'`, so merely fixing the customer handoff overload would not complete commercial restaurant delivery dispatch.
- Live `public.commercial_tenant_create_branch` requires the linked brand organization to be `account_type='restaurant'`.
- Live `public.commercial_tenant_set_publication` still requires a listed restaurant unit and an available menu item.
- Live `public.commercial_public_tenant_storefront` still filters visible restaurants to `account_type='restaurant' AND is_listed=true`; its branch union checks active branch rows but does not re-check the parent brand's active tenant link.

### Environment / cost boundary

- The existing Supabase project is healthy, but its development-branch list is empty.
- No paid Supabase branch/project was created, no cost confirmation was requested, and no paid browser automation was used.
- The GitHub isolated database workflow is still not a validated substitute: its preflight detects repository migration-history blockers. Do not use the production database as a test target.

## Updated implementation plan

1. Create a feature-branch-only migration based on the now-confirmed live catalog definitions, not guessed table structure.
2. Add narrowly scoped commercial restaurant authorization to menu management and customer order-item insertion: active tenant, active `unit_type='restaurant'` link, correct restaurant organization, active tenant membership/organization membership, and `tenant.manage_restaurants` capability. Do not broaden company access globally.
3. Update both handoff and ready-order delivery authorization paths to validate the same active tenant restaurant link and capability, while preserving customer/request ownership and order-ready checks.
4. Correct public storefront branch visibility so an active branch is exposed only while its parent restaurant link remains active for that same tenant. Keep public access limited to explicitly published, licensed tenants and available menu items.
5. Add source-level regression assertions and a reproducible isolated PostgreSQL test plan. Do not claim runtime behavior is tested until a free disposable local database can replay a complete, authoritative schema/migration chain.
6. Keep all changes on `feature/maaref-commercial-platform`; do not apply migrations to the live Supabase project, merge to `main`, enable product lifecycle, publish a real restaurant, or enable payment collection.

## Safety boundary

No SQL was applied. No production Supabase objects, rows, grants, or RLS policies were changed. No change was made to `main`, product lifecycle, licensing, publication, or payments.


## Regression gate added (feature branch only)

A dedicated structural regression gate was added at
`supabase/tests/commercial-restaurant-tenant-authorization-regression.sql`
(commit `192f8cfdd5ed292753bbe4ce7cd779356cc6f528`).

It checks that:
- menu insert/update RLS requires the active commercial restaurant link and the delegated `tenant.manage_restaurants` capability;
- customer order-line insertion remains tied to the exact `service_requests.targeted_provider_organization_id` and the same tenant authorization;
- the 8-argument handoff RPC preserves customer ownership while accepting only an authorized commercial restaurant unit;
- ready-order delivery dispatch uses the same commercial authorization boundary;
- public branch visibility re-checks the active parent restaurant link.

**Test status: authored, not executed.** It is deliberately a red regression gate against the currently inspected catalog and must be run only on a disposable PostgreSQL database with the complete authoritative schema. It is not a migration and does not modify database objects.

## Why no authorization migration was written in this step

The existing `20261223120000_commercial_public_menu_unit_visibility_fix.sql` uses text/regex replacement against live function definitions. The newly confirmed RLS and handoff defects require coordinated policy and function changes, while the free project has no disposable PostgreSQL branch and the repository migration chain is incomplete. Writing a speculative migration or testing it against production would risk locking out restaurant managers or weakening tenant isolation. The safe next implementation step is to recover/construct a complete local disposable PostgreSQL schema, then implement the helper and policy/function changes against that schema and run this regression gate plus behavioral tenant-isolation tests.

No Supabase objects or rows were changed. No paid resources were created. No merge to `main` or deployment was performed.

## Test harness correction and free-runner readiness (2026-12-23)

- Corrected `supabase/tests/commercial-restaurant-tenant-authorization-regression.sql` to inspect the actual combined `Restaurant managers manage menu` policy and validate both its `USING` and `WITH CHECK` expressions. The earlier test incorrectly assumed separate insert/update policy names. This is a test-harness correction only; it does not change database policy behavior.
- Added the regression SQL file to the isolated workflow's path filters and PostgreSQL test commands. The workflow will run it after the replay preflight succeeds.
- The current execution container has Git but no local `docker`, `podman`, `psql`, or `postgres` binaries, so a local disposable PostgreSQL instance cannot be started here without installing software. No package installation or paid resource was initiated.
- The GitHub-hosted workflow already provisions a disposable local Supabase/PostgreSQL stack, but it deliberately runs `replay_preflight.py` first. That preflight still fails closed on duplicate historical migration versions, non-versioned SQL, incomplete historical bootstrap, and missing authoritative courier/delivery table creation sources. Therefore the new regression test is now wired into the workflow but is **not yet reachable** until the historical replay blockers are resolved from authoritative sources.
- No attempt was made to bypass the preflight, rename/resequence historical migrations, synthesize missing tables, run against production, or consume paid Supabase resources.

**Current status:** test definition corrected and workflow wiring committed; PostgreSQL execution remains blocked by incomplete repository history. The migration and production database remain untouched.

## Latest isolated workflow run evidence (2026-12-23)

Workflow run **#31** (`51238523775`) was triggered by the commit wiring the restaurant authorization regression test into the isolated database workflow. Its job log confirms:
- Checkout succeeded.
- The fail-closed static preflight ran and stopped with **5 blockers**: two duplicate version groups (`20261206023000`, `20261206030000`), one unversioned migration file (`20261127_directory_and_profiles.sql`), incomplete historical bootstrap noted by `SETUP.md`, and missing authoritative CREATE TABLE sources for the 12 courier/platform-delivery relations listed in the preflight.
- Supabase CLI installation, local stack startup, PostgreSQL installation, bootstrap, migration replay, and SQL assertions were all skipped. Therefore this run did not execute PostgreSQL and did not evaluate the new restaurant regression SQL.
- The workflow's unconditional cleanup step then attempted `supabase stop` even though the CLI/startup step had been skipped, producing a second, misleading cleanup error.

### Cleanup defect corrected

The workflow now assigns the local-stack startup step the ID `start_local_supabase` and runs cleanup only when that step's outcome is `success`. This prevents a failed preflight from causing a spurious `supabase: command not found` cleanup failure. This is workflow control-flow hardening only; it does not bypass or weaken the preflight.

**Verification status:** the previous run's exact log was inspected; the cleanup correction is committed but has not yet been exercised by a subsequent workflow run. The five preflight blockers remain unchanged and must be resolved from authoritative history/source before PostgreSQL can run.


## Restaurant menu editor correction — 2026-12-23

- In `restaurant.html`, `parseLines()` previously applied `.slice(0,30)` after parsing. This silently discarded every option/add-on after the thirtieth line while allowing the form to continue saving.
- The editor now checks the line count first and shows an explicit Arabic validation error when more than 30 entries are supplied. It no longer silently truncates menu data.
- Focused logic checks passed for a valid three-option list, rejection of a 31-entry list, and rejection of a negative add-on price.
- Development commit: `7cdc279c34b4f54d1841dce5f69b8b569a5aa763`.
- Scope: frontend validation only. No database writes, migrations, production changes, merge, or live browser/E2E test were performed.

## Remaining dashboard discovery blocker

The same source review confirms `restaurant.html` currently discovers dashboard activities by filtering memberships to `organizations.account_type='restaurant'`. Commercial restaurant operating units are represented as `account_type='company'` and linked through tenant metadata. Do not simply include every company membership: the correct fix requires a server-authorized active tenant link plus the restaurant-management capability and corresponding RLS support. This remains blocked pending a safe authorization path and isolated database tests.


## Read-only tenant authorization metadata review — 2026-12-23

A further metadata/function-definition inspection was completed against the existing Supabase project. Only information-schema, catalog, policy metadata, and function definitions were read; no tenant rows, customer data, or order data were selected, and no database objects were changed.

### Confirmed authorization model

- `commercial.tenant_organization_links` contains `tenant_id`, `organization_id`, `unit_type`, and `status`. Commercial restaurant units are therefore distinguishable without treating every company organization as a restaurant.
- `commercial.tenant_memberships` contains `tenant_id`, `user_id`, `member_role`, and `membership_status`.
- `commercial.owner_access_policies` stores capability decisions by `scope_type`, `scope_id`, `capability_key`, and `is_allowed`. The helper `private.commercial_scope_access_allowed(text,uuid,text)` reads this policy and defaults to false.
- The live `public.commercial_tenant_dashboard(uuid)` function requires an authenticated active tenant membership, active tenant, owner/admin role, and `tenant.view_dashboard`. It returns `can_manage_restaurants` only when `tenant.manage_restaurants` is allowed and an eligible active `maaref_core` or `digital_menu` license has remaining `restaurants.max` entitlement.
- That dashboard function also returns operating units with their organization IDs, unit types, and statuses. This is the existing server-authorized route that can identify commercial restaurant units without exposing arbitrary company organizations.
- `public.commercial_tenant_my_companies()` returns only tenant identity/status/role; it does not return operating units or restaurant-management entitlement.
- The relevant commercial metadata tables have RLS enabled. A direct `pg_policies` inspection returned no policies for the selected commercial tables, so browser code must not assume it can query these tables directly. Use the existing authenticated SECURITY DEFINER dashboard RPC or a deliberately designed server-side RPC.

### Implementation consequence

Do not broaden `restaurant.html`'s membership filter to include all `account_type='company'` organizations, and do not query the commercial tables directly from browser code. The safe integration must consume the authenticated tenant dashboard RPC, include only active `unit_type='restaurant'` links when `can_manage_restaurants=true`, and coordinate menu CRUD/order/handoff authorization with the existing RLS and RPC checks. Because the live menu-table policies and food-order handoff functions still reject company-type restaurant units, a frontend-only change would expose a broken or misleading dashboard. Keep this integration gated until the corresponding narrowly scoped database authorization changes can be validated in an isolated PostgreSQL environment.

## Restaurant dashboard + RPC authorization dependency review — 2026-12-23

A second read-only pass traced the current dashboard JavaScript into its database authorization boundary. This was catalog/function-definition/policy/trigger metadata only; no customer or order rows were read and no database objects were changed.

### Frontend discovery path confirmed

- restaurant.html loads public.memberships directly and filters to organizations.account_type='restaurant'. It does not call commercial_tenant_dashboard(uuid) and has no tenant-unit discovery path.
- The same selected current.organization_id is passed into every restaurant order, metrics, hours, pickup, delivery-partner, and delivery-dispatch RPC. A tenant unit therefore cannot be enabled safely by changing only the organization selector.
- Menu rows are read/inserted/updated/deleted directly through restaurant_menu_items from the browser client.

### Confirmed live database blockers

1. **Menu CRUD:** the Restaurant managers manage menu policy requires an organization membership for USING and requires both account_type='restaurant' and that membership for WITH CHECK. A linked company restaurant cannot currently pass this policy.
2. **Customer order items:** restaurant_order_items_customer_insert requires the order's exact targeted provider organization, customer membership/creator ownership, and account_type='restaurant'. Any commercial extension must preserve the customer-side checks; it must not grant tenant managers the ability to insert customer order lines.
3. **Restaurant operations RPCs:** list_restaurant_orders, get_restaurant_dashboard_metrics, update_restaurant_order_stage, get_restaurant_pickup_location, save_restaurant_pickup_location, save_restaurant_weekly_hours, and create_restaurant_food_order_delivery_request authorization paths require private.has_org_role(... owner/admin/manager) and/or organizations.account_type='restaurant'. get_restaurant_weekly_hours uses has_org_role without the account-type check, but still has no tenant membership/capability path.
4. **Delivery partner operations:** the options/save-partner RPCs explicitly require a restaurant account type; list/remove partner RPCs require a direct organization role. These also need the same tenant-unit authorization contract if they are shown for commercial restaurant units.
5. **Ready-order dispatch:** the private create_restaurant_food_order_delivery_request implementation explicitly requires a direct restaurant role and account_type='restaurant'. The public wrapper delegates to it, so changing the UI or wrapper alone will not help.
6. **Handoff overloads:** both save_food_order_handoff overloads were inspected. The customer overload keeps customer ownership checks; the restaurant-targeted overload requires the targeted organization to be account_type='restaurant'. The latter is not a substitute for the customer ownership path.
7. **RLS/trigger surface:** restaurant_order_operations has a direct-role read policy; restaurant_operating_hours has direct-role read plus public-listed read policies. The food-order delivery enqueue trigger also identifies restaurants using account_type='restaurant'. Customer-stage notification triggers use the order's target organization membership. Any authorization work must review these paths rather than only the visible dashboard RPCs.
8. **Commercial dashboard gate:** commercial_tenant_dashboard(uuid) is the correct existing authenticated discovery entry point. It requires active tenant membership, active tenant, owner/admin role, and tenant.view_dashboard. Its can_manage_restaurants value also requires tenant.manage_restaurants and an eligible maaref_core / digital_menu license with remaining restaurants.max capacity. Its returned operating_units list should be filtered by the UI to unit_type='restaurant' AND status='active'; do not treat every company organization as a restaurant.

### Safe implementation design — not yet implemented

- Keep the direct restaurant-account path intact. A restaurant's existing membership, menu RLS, checkout, order management, and delivery behavior must continue to work unchanged.
- Add one narrowly scoped server-side authorization helper (or equivalent narrowly scoped RPC policy contract) that resolves an organization ID only when it is linked to an active tenant as unit_type='restaurant', the tenant is active, the caller has an active tenant membership with an explicitly permitted role, and tenant.manage_restaurants is allowed. It must also enforce the same active license and remaining restaurants.max entitlement used by the dashboard; do not infer authorization from a client-supplied tenant ID or client-side flag.
- Reuse that single authorization predicate consistently in menu CRUD, restaurant operation RPCs, hours/pickup/delivery-partner RPCs, and ready-order dispatch. Preserve all existing customer ownership/request-target checks in checkout and handoff. Keep customer order-item insertion customer-only.
- Review the public menu/storefront policy and dispatch/notification triggers separately. Public menu access must remain limited to published, licensed, explicitly linked restaurant units; no broad account_type='company' policy is acceptable.
- Confirm tenant role semantics before granting manager behavior: the dashboard currently accepts tenant owner/admin, while restaurant UI uses owner/admin/manager. Do not silently equate these role systems.
- Add isolated PostgreSQL positive/negative tests for direct restaurant regression, active linked tenant unit, inactive tenant/link, wrong unit type, missing capability, expired/no-capacity license, unrelated company, unauthorized tenant member, customer-vs-restaurant ownership, and ready-order dispatch.
- Only after the isolated database replay gate is genuinely runnable should a feature-branch migration and browser integration be authored. Do not apply it to the live project.

### Current decision

**NO-GO for tenant-linked restaurant dashboard enablement.** The authorization dependency map is now more complete, but no safe migration can be validated while the repository's historical migration replay preflight remains blocked. No frontend change was made in this step, because it would create a dashboard that appears enabled while its underlying menu/order actions are denied. No production database changes, paid resources, deployment, or merge to main occurred.
## Checkout source-flow follow-up — 2026-12-23

A source-only inspection of `restaurant-checkout.html` confirmed the previously identified non-atomic checkout path and clarified its failure behavior. No browser session, customer account, order, or database write was used.

### Current browser write sequence

1. The cart is restored from `sessionStorage` under `maaref_restaurant_checkout_cart`; `cartTotal()` sums browser-held `lineTotal` values.
2. The checkout builds the order description from browser-held item names, variants, quantities, prices, add-ons, and line totals.
3. It inserts a `service_requests` row directly from the browser with `request_type='food_order'`, `targeted_provider_organization_id` from the cart, `budget_max` from the browser-calculated total, `status='open'`, and `is_public=true`.
4. It separately inserts browser-supplied rows into `restaurant_order_items`, including `unit_price_egp`, `addons`, `extras_total_egp`, and `line_total_egp`.
5. It then separately calls `save_food_order_handoff` to save delivery contact/address/coordinates.

### Failure handling currently present

- If order-line insertion fails after the request insert, the page displays the request ID, disables resubmission, and tells the customer to contact support. The request can therefore exist without its complete item rows.
- If handoff saving fails, the request and item rows remain, the page displays the request ID, disables resubmission, and tells the customer to contact support. The order is not rolled back.
- This avoids a second accidental submission from the same page session, but it does not repair the partially created order or provide an atomic retry/idempotency boundary.

### Security and correctness consequence

Browser-held sessionStorage/cart values are not an authoritative price source. The current path sends browser-calculated prices and totals to the database and creates the request, item rows, and handoff in separate operations. A client can alter browser state; the server must independently resolve menu item/variant/add-on identifiers, current availability, quantity bounds, and prices. The request must not be marked customer-visible/public merely because the browser supplied that flag.

### Required target design

- Replace the direct multi-step browser writes with one authenticated server-side checkout RPC/transaction.
- The RPC must derive the customer from `auth.uid()`, validate customer organization membership and the selected published/licensed restaurant unit, and resolve menu prices/options/add-ons from authoritative database rows.
- Validate quantity limits, item availability, variant membership, add-on membership, add-on pricing, restaurant/branch ownership, service-area eligibility, and current publication state.
- Calculate all line totals and the order total on the server; ignore/reject client-supplied monetary totals.
- Create the food-order request, order lines, and handoff atomically. Add an idempotency key scoped to the authenticated customer so retrying after a network timeout cannot create duplicate orders.
- Preserve current useful failure UX, but return a stable order reference only after the transaction commits. For failed transactions, no partial request/order-line/handoff rows should remain.
- Keep customer order-line authorization separate from restaurant manager permissions; tenant managers must not gain permission to create customer orders.
- Test direct restaurant accounts and tenant-linked commercial restaurant units separately, including forged prices, unavailable items, invalid add-ons, invalid service area, duplicate retry, and rollback after injected failure.

**Decision:** no frontend patch was made because the required fix belongs at the server-side transactional boundary and depends on the same missing isolated PostgreSQL replay environment. Checkout remains a release blocker; no claim of runtime/E2E validation is made.