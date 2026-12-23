# Food-order checkout security review — 2026-12-23

## Decision

**Food ordering is not ready for commercial release.** Keep the existing checkout available only as a development preview. Do not switch it to the historical `create_food_order_atomic` migration without completing the schema-provenance and authorization work below.

This review used read-only production catalog metadata and function/policy definitions only. No customer/order rows were queried, no production DDL/DML was executed, and no production configuration was changed.

## Confirmed current checkout path

`restaurant-checkout.html` currently performs three separate writes:

1. Insert the parent `food_order` row into `public.service_requests`.
2. Insert client-provided item snapshots into `public.restaurant_order_items`.
3. Call the eight-argument `save_food_order_handoff` RPC.

A failure after step 1 can leave an order without item rows or delivery details. A failure after step 2 can leave an order without handoff details. Browser `sessionStorage` prevents some same-session retries, but it is not a server-side idempotency guarantee and does not protect multi-device retries or a lost response after commit.

## Critical database authorization finding

The current production RLS policy `restaurant_order_items_customer_insert` permits an authenticated user to insert item snapshots when:

- the referenced request is a `food_order`;
- the request targets the same restaurant organization;
- the caller belongs to the customer organization and is the request creator; and
- the target organization is a restaurant.

**The policy does not compare the supplied item name, variant, unit price, add-ons, extras total, or line total with the current menu catalog.** The table constraints enforce basic ranges and JSON array limits, but do not establish that the submitted price is authoritative. The current client therefore submits price-bearing values directly to a table whose customer INSERT policy does not re-price them server-side.

The `service_requests` customer INSERT policy likewise checks membership, creator identity and the platform feature flag; it does not itself enforce the commercial tenant's active license, branch publication, or a menu entitlement. Those checks must be included in the authoritative server-side order-creation contract before commercial release.

Do not attempt to fix this by simply revoking the INSERT policy: the current checkout still relies on it, so doing so before the replacement RPC is installed and tested would break ordering.

## Existing handoff and delivery boundary

The eight-argument `save_food_order_handoff` function is SECURITY DEFINER and checks the food-order target restaurant, customer ownership/membership, contact data and coordinates. The restaurant delivery RPC separately requires:

- an authenticated restaurant owner/admin/manager;
- a matching food order targeted to that restaurant;
- a persisted `restaurant_order_operations.status = 'ready'`;
- saved order item rows and customer handoff details;
- valid restaurant pickup coordinates with GPS accuracy no worse than 100m.

Delivery creation must remain a later action after the restaurant marks the order ready. Do not reintroduce the old insert-time delivery trigger behavior.

## Historical atomic RPC recovered from the release branch

The release branch contains `20261219000300_atomic_food_order_creation.sql`, which creates `food_order_submission_keys` and `create_food_order_atomic(...)`. It validates menu availability, selected price options, add-ons and expected prices, then creates the parent request, item snapshots and handoff in one transaction.

It is **not safe to transplant as-is**:

1. It depends on `restaurant_order_items`, whose original CREATE TABLE migration is still missing from the development branch's migration history. The related `restaurant_order_operations` source is also missing.
2. It does not bind an idempotency key to a normalized payload hash. Reusing the same key with a changed cart can return the prior request rather than reject the changed payload.
3. It checks customer organization membership and restaurant listing, but does not verify the active commercial tenant/branch/license/publication entitlement.
4. The release-branch checkout did not call the RPC; it retained the three-write client flow.
5. Its historical delivery assumptions do not match the current ready-stage delivery boundary.

The live catalog confirms the two dependent relations exist in production, and the read-only metadata inspection confirmed their current columns, keys and RLS policies. That metadata is not a substitute for the original migration history and must not be used to fabricate replacement CREATE TABLE migrations.

## Required replacement contract

Before integration, the replacement server function must:

- require an authenticated customer and prove ownership/membership of the customer organization;
- validate the target restaurant and resolve its active Maaref tenant, mapped restaurant organization, branch, publication and license/entitlement state;
- accept a stable submission UUID plus a canonical payload fingerprint; return the same request only when the same key and same fingerprint are retried, and reject key reuse with a different fingerprint;
- lock the submission key to serialize concurrent retries;
- reload and lock current menu items, validate availability, selected variants and add-ons, calculate all totals server-side, and reject stale client prices;
- atomically create the parent request, immutable item snapshots and handoff record;
- keep delivery creation out of checkout and preserve the restaurant-ready RPC path;
- restrict direct customer INSERT into price-bearing item snapshots only after the replacement RPC is deployed and verified;
- record a useful audit trail without exposing private customer details in logs.

## Work completed in this review

- Rechecked the current checkout implementation and its three database writes.
- Read current production RLS policy definitions for the relevant tables.
- Read current handoff, ready-stage and delivery RPC definitions.
- Compared the historical atomic migration with the current schema and lifecycle.
- Recorded the exact release blocker and the safe migration order.

## Explicitly not done

- No speculative migration was created.
- No production policy was changed.
- No customer/order records were read or changed.
- No checkout frontend was switched to an RPC that is not installed in the active development migration chain.
- No merge to `main`.

## Next safe implementation gate

Recover the exact original table migrations and dependent trigger/function history, or obtain a complete owner-provided schema export. Then replay that exact history in a disposable local PostgreSQL/Supabase environment, implement the replacement atomic function against that verified schema, test idempotency and tenant authorization, and only then update the checkout and tighten direct INSERT access.

## Additional verification in the next delivery batch

A fresh read-only catalog inspection reconfirmed the production columns and constraints for `restaurant_order_items` and `restaurant_order_operations`. The release branch migration tree (232 SQL migrations) was also inspected; it contains menu foundation, add-on, price-option, handoff and atomic-checkout migrations, but no original `CREATE TABLE` migration for either order table. The atomic checkout migration therefore still depends on schema objects whose authoritative creation history is absent from the repository. The catalog metadata is useful for a compatibility fixture, but it is not a substitute for the original source migration and does not justify inventing one.

The existing browser preflight `verifyCartAgainstPublishedMenu()` was also reviewed. It reloads the published storefront and checks item identity, current variant price, add-on membership/prices, quantity, duplicate add-ons, extras subtotal and line total before submission. This is a useful stale-cart and accidental-tampering guard, but it runs in the customer's browser and can be bypassed by a modified client. It does **not** close the database authorization gap or make client-supplied prices authoritative.

A Node runtime regression suite was added at `supabase/tests/food-order-checkout-cart-validation.test.mjs`. It exercises valid cart acceptance and rejection of stale unit price, changed line total, unknown menu item, out-of-range quantity, unknown add-on, duplicate add-on and altered extras subtotal. The static workflow now runs this suite. These tests verify browser preflight behavior only; they are not a substitute for server-side RPC tests.

### Current safe decision

Do not transplant the historical atomic migration as-is. Its submission key is not bound to a normalized payload hash, and its authorization does not verify the active Maaref tenant/branch/publication/license/entitlement. The required replacement still needs a verified source schema contract and a disposable PostgreSQL fixture that faithfully represents the live catalog. No production DDL/DML has been run.

### Latest CI result

The static digital-menu workflow completed successfully on commit `378a0f60ae148142aff522e46d9db0fb13c5ad53`, run `51339394280`. In addition to the existing script syntax, menu limits, retry guard, ready-state delivery separation, security release gate and manager checks, it executed the new cart-validation runtime matrix. All workflow steps completed successfully. This validates the browser preflight contract only; it does not certify server-side price enforcement, atomic checkout, live production behavior, or device/browser acceptance.

### Production migration-history cross-check

The read-only Supabase migration ledger confirms that production applied migration versions:
- `20261213143635` — `restaurant_order_items_snapshots`
- `20261214084519` — `restaurant_order_operations_and_dashboard`

These version/name records are present in the database migration ledger, but the corresponding SQL source files are absent from the development, release and main Git trees under the expected paths. A repository-wide migration-tree check found no alternate `CREATE TABLE restaurant_order_items` or `CREATE TABLE restaurant_order_operations` source. The release branch's 232 migration files include the menu, add-on, price-option, handoff and historical atomic-checkout work, but not those two source migrations.

This is a stronger provenance finding, not source recovery: the Supabase migration ledger stores version/name metadata and does not provide the original SQL body. Do not recreate those migrations from live catalog metadata. The exact source bodies must be recovered from Git history/backup or an authoritative export before a full historical replay can be declared complete.


## Additional read-only catalog and RPC overload verification

Read-only Supabase catalog inspection reconfirmed the live column contracts without reading customer order rows:

- `restaurant_order_items`: UUID `request_id`, restaurant organization FK, nullable menu-item FK, item name (1–160 chars), variant name (≤120), quantity 1–50, nonnegative unit price, JSONB addons array capped at 20, nonnegative extras and line totals, and created timestamp.
- `restaurant_order_operations`: one row per request; restaurant organization FK; status limited to `confirmed/preparing/ready`; prep minutes 5–240; kitchen note ≤1000 chars; optional updater.
- `restaurant_menu_items`: authoritative base price, availability, price-options JSON array, addons JSON array capped at 20, plus item identity and restaurant organization.
- `service_requests`: food-order parent uses request type `food_order`, organization/customer creator, targeted restaurant provider, and normal request status. The current schema includes nullable parent request linkage used by later delivery requests.

The current checkout uses the eight-argument `save_food_order_handoff` overload with explicit restaurant organization. The production catalog also exposes a legacy seven-argument overload. The eight-argument implementation locks the food-order row and verifies the caller is the creator or a member of the customer organization, verifies restaurant type and validates contact/address/city/coordinates before upserting handoff details. The legacy overload only checks customer-organization membership and has weaker ownership semantics. The checkout does not call the legacy overload. Any future cleanup of that overload must be separately reviewed; no production function was changed.

These catalog facts are a contract reference only. They do not restore the missing original migrations `20261213143635 restaurant_order_items_snapshots` or `20261214084519 restaurant_order_operations_and_dashboard`, and must not be used to fabricate historical migration source. A replacement atomic checkout must lock/reload the live menu item and validate item identity, availability, variant name+price, add-on identity+price, quantity, computed extras, and computed line total on the server before inserting the immutable snapshot and handoff in one transaction.
