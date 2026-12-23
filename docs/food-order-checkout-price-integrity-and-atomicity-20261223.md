# Food Order Checkout — Price Integrity, Idempotency, and Delivery Lifecycle

Date: 2026-12-23
Branch: feature/maaref-commercial-platform

## Scope and safety

- Read-only inspection of live Supabase schema metadata, RLS policies, triggers, and function definitions.
- Frontend-only changes were made on the development branch to refresh the public menu and reject stale cart totals before creating any request.
- No production rows, policies, grants, functions, Auth settings, or schema were changed.
- No SQL migration or DDL was created or applied.
- No merge to main.

## Frontend changes completed

Commits:
- `433ed6644781bc16e56e92ea88bf87e0ad83ceb6` — persist public storefront slug/host in the cart.
- `81f7cb7973fd212209003ec7631a82cf1ed395f7` — refresh the currently published tenant storefront before checkout writes.

The checkout now attempts to:
1. Resolve the current published tenant storefront by its saved public slug, or current host as a fallback.
2. Confirm the selected restaurant branch is still included in that published storefront.
3. Confirm each cart item ID still exists and is currently available.
4. Confirm the selected variant and each selected add-on still exist at the published price.
5. Validate quantity bounds and compare calculated line totals with the saved cart totals.
6. Stop before customer-organization/request creation if the published menu or any selected price has changed.

This is a freshness and accidental-tampering guard only. Browser code is controlled by the client and is not a security boundary. A modified client can bypass it.

## Live backend findings (metadata only)

### 1. Order item RLS does not enforce catalog prices

The current `restaurant_order_items_customer_insert` policy verifies that:
- the parent request is a food_order;
- the selected restaurant matches `targeted_provider_organization_id`;
- the signed-in user is a member of the customer organization and created the request;
- the target organization is a restaurant.

It does not compare `menu_item_id`, `item_name`, `variant_name`, `unit_price_egp`, `addons`, `extras_total_egp`, or `line_total_egp` against the current published menu. The table constraints enforce basic types and nonnegative values, not arithmetic/catalog truth.

Therefore, the browser-side verification reduces stale-cart mistakes but does not prevent a deliberately modified client from inserting a forged price snapshot.

### 2. Request total is client supplied

The checkout inserts `service_requests.budget_max` using the browser's calculated cart total. The current insert policy checks ownership, membership, and feature availability, but does not recompute that total from the menu items.

The server must calculate and persist the authoritative total from menu records and validated options/add-ons. The client must never be the authority for order prices.

### 3. Checkout is not atomic or fully idempotent

Current browser sequence:
1. Insert `service_requests` parent food order.
2. Insert `restaurant_order_items` snapshots.
3. Call the 8-argument `save_food_order_handoff` RPC.

A failure after step 1 can leave an incomplete parent order. The sessionStorage pending marker helps only after the browser receives the new request ID. A timeout after the database commit but before the response can still lead to an unknown outcome and a possible duplicate retry.

The 8-argument handoff function checks authentication, request type, targeted restaurant, customer authorization, restaurant account type, contact details, and coordinate bounds. It writes the handoff details, but it does not create the parent request or order-item snapshots and therefore does not make checkout atomic.

There is also a 7-argument overload of `save_food_order_handoff`; the checkout currently calls the 8-argument signature. Keep overload selection explicit when changing the client or backend.

### 4. Delivery lifecycle is separate from customer checkout

A trigger named `create_delivery_request_after_food_order` exists on `service_requests`, but its current trigger function `private.create_delivery_request_for_food_order()` only returns `NEW`; it does not create a delivery request.

The inspected backend includes a separate restaurant-manager operation, `create_restaurant_food_order_delivery_request`, which requires a ready food order, saved handoff details, pickup address/GPS, and restaurant-manager authorization. The operational delivery task is therefore created later in the restaurant-ready workflow, not by the customer checkout trigger.

Do not change this lifecycle accidentally while making checkout atomic. A customer food order and a delivery task are related but distinct stages.

## Additional catalog and constraint inspection

The public storefront RPC `commercial_public_tenant_storefront(p_slug text, p_host text)` returns each currently available menu item with:
- `id`, `name`, `price_egp`
- `price_options` JSON array
- `addons` JSON array

It resolves exactly one public slug or verified custom host, requires an active published tenant and valid menu entitlement, and returns only active linked/branch restaurant organizations that are listed and have available menu items. The new frontend freshness guard calls this existing RPC with the same slug/host contract used by the storefront.

Additional table constraints confirm:
- Menu base price must be nonnegative; `price_options` must be a JSON array; add-ons must be an array of at most 20 entries.
- Order quantity is constrained to 1–50; unit price and extras total must be nonnegative.
- Order line total must equal `round((unit_price_egp + extras_total_egp) * quantity, 2)`.

These constraints prevent malformed arithmetic and negative values, but they still do not prove that a submitted unit price, option, or add-on is the current catalog value. A forged client can submit a self-consistent forged line total and satisfy the arithmetic constraint. This reinforces the need for server-side catalog lookup and price calculation.

## Handoff RPC overload review

The live database currently exposes two overloads:
- 7 arguments: `(request_id, contact_name, contact_phone, dropoff_address, latitude, longitude, city)`.
- 8 arguments: `(request_id, restaurant_organization_id, contact_name, contact_phone, dropoff_address, latitude, longitude, city)`.

The 8-argument overload locks the parent request, checks food-order type and the targeted restaurant, checks customer authorization, confirms restaurant account type, validates phone digit length (8–15), address/city and coordinate bounds, then upserts handoff details. The 7-argument overload has weaker checks: it verifies organization membership and nonempty contact/address/city and coordinate bounds, but does not bind the request to an explicit restaurant argument or validate phone digit length.

Release rule: retain the 8-argument overload in the current checkout path; do not silently fall back to the 7-argument overload. The atomic checkout RPC should incorporate the stronger 8-argument validations in its own transaction and avoid a second post-insert handoff call. A future cleanup of the weaker overload requires a separately reviewed compatibility and privilege audit; no live function was changed.

## Current verification update

- Both changed browser scripts passed source-level JavaScript parsing after the latest edits.
- The published-menu freshness guard is awaited after authentication and before `ensureCustomerOrg`, `service_requests` insertion, item insertion, or handoff RPC. The guard therefore stops stale menu/price cases before these checkout writes.
- GitHub Actions run `51250397750` completed with conclusion `success`; its build-preview and deploy-preview jobs both completed successfully. This confirms the isolated commercial support preview workflow ran, not a live browser checkout test, phone test, or database security test.
- The workflow's published URL summary is for the commercial support console and company/reseller support portal. Do not assume that it constitutes a validated customer-menu preview URL.

## Concrete RPC input/output contract (design only; not deployed)

The inspected live columns establish the minimum current persistence contract:
- Parent `service_requests`: `organization_id`, `created_by`, `request_type='food_order'`, `title`, `details`, `city`, `budget_max`, `targeted_provider_organization_id`, status/public flags and timestamps.
- Child `restaurant_order_items`: `request_id`, `restaurant_organization_id`, nullable `menu_item_id`, canonical `item_name`, `variant_name`, `quantity`, `unit_price_egp`, canonical add-on snapshot, `extras_total_egp`, `line_total_egp`.
- Menu catalog: `restaurant_menu_items` has base `price_egp`, availability, `price_options` JSONB and `addons` JSONB. Existing storefront code represents options as objects with `name` and `price`; add-ons may be strings (zero extra cost) or objects with `name` and `price`. Backend must validate this shape defensively and reject malformed JSON entries.

Proposed RPC request (conceptual JSON, not an existing function signature):
- `p_idempotency_key`: client-generated UUID, persisted before the first network attempt.
- `p_restaurant_organization_id`: target branch UUID.
- `p_items`: array of `{menu_item_id, variant_name, addons:[{name}], quantity}`. Do not accept price fields as authoritative input.
- `p_handoff`: existing handoff fields required by the current `save_food_order_handoff` contract (contact name/phone, address, coordinates and any currently mandatory notes), after confirming exact current function signature and validations.
- Customer ID is always derived from `auth.uid()`; it is not accepted from the client.
- Tenant identity is derived server-side from the branch's active tenant link/branch mapping and publication/license state, not trusted from a client tenant ID.

Proposed response:
- `request_id`, `status`, `canonical_total_egp`, `currency='EGP'`, and canonical item snapshots.
- A repeated request with the same key and same normalized payload returns the existing result. Reusing the key with a different payload returns a conflict and does not mutate the original order.

Important schema gap:
- There is currently no idempotency-key column or unique index on `service_requests` in the inspected schema, and no unique order-level idempotency index was found.
- Existing indexes include only request/restaurant lookup indexes plus a unique partial index enforcing at most one delivery child per parent request.
- Therefore, true idempotency needs a reviewed schema change (or a separate idempotency registry with unique customer/key scope) before the RPC can safely promise retry deduplication. Do not simulate this only with browser storage.

Transaction boundaries:
1. Authenticate and lock/claim the customer-scoped idempotency key.
2. Validate restaurant and resolve its current active tenant context.
3. Lock selected menu rows in a stable UUID order, verify same restaurant and availability.
4. Validate option/add-on names against catalog JSON and calculate numeric prices server-side.
5. Create parent request and all order-item snapshots with server-calculated totals.
6. Persist validated handoff fields in the same transaction.
7. Store final idempotency result and commit.
8. Return the committed request ID. A concurrent retry waits on the unique key and then returns the same order.

No external delivery task is created in this transaction. Restaurant-ready workflow remains responsible for the later delivery task.

## Required backend design before production change

One authenticated server-side RPC should own the complete customer checkout transaction:
- Accept an idempotency key generated before the first network attempt, customer identity from `auth.uid()`, target restaurant, menu item IDs, selected option identifiers/names, add-on selections, quantities, and delivery handoff fields.
- Lock or consistently read the currently published tenant/branch and menu records.
- Verify tenant publication/entitlement, branch membership in that tenant, restaurant account type, item availability, selected options/add-ons, and all bounds.
- Calculate every unit price, extras total, line total, and order total on the server using numeric/decimal arithmetic.
- Ignore client-supplied item names and prices except as display hints; store canonical menu snapshots from the database.
- Insert the food-order parent, immutable item snapshots, and handoff details in one database transaction.
- Enforce a unique idempotency key scoped to the authenticated customer (and suitable order context); repeated or concurrent submissions with the same key must return the same request ID and must not create another order.
- Ensure the RPC cannot be used to create orders for a different tenant/restaurant or on behalf of another user.
- Preserve the existing later restaurant-ready delivery creation flow unless a separately reviewed product decision changes it.
- Add audit-safe error handling without leaking private customer or restaurant data.

Do not implement this RPC until the original migration chain is restored and a disposable PostgreSQL/RLS test environment can replay it. Do not apply speculative SQL to production.

## Isolated regression test matrix

1. Valid base-price item creates one order with server-computed total.
2. Valid selected variant uses the current server-side option price.
3. Valid priced add-ons use server-side add-on prices.
4. Unavailable item is rejected before any order rows are committed.
5. Item from another restaurant/tenant is rejected.
6. Unpublished tenant or branch is rejected.
7. Modified unit price is ignored/rejected; server total remains canonical.
8. Modified add-on price or unknown add-on is rejected.
9. Modified line total or parent total is ignored/rejected.
10. Quantity below 1, above 50, fractional, NaN, or negative is rejected.
11. Empty/duplicate/invalid item identifiers are rejected.
12. Invalid coordinates, phone, or missing delivery address are rejected with no partial order.
13. Simulated failure after each logical insert rolls back the entire transaction.
14. Timeout after commit followed by retry with the same idempotency key returns the original request ID.
15. Two concurrent requests with the same key create exactly one order.
16. Another customer cannot replay or inspect the idempotency key to obtain another customer's order.
17. A valid customer cannot submit an order to a branch outside the resolved published tenant.
18. Restaurant staff cannot invoke customer checkout as another customer.
19. Delivery task is not created at customer checkout; it is created only through the authorized ready-order workflow.
20. Restaurant-ready delivery creation remains idempotent and cannot create duplicate child delivery tasks.

## Release gate

- Frontend menu freshness guard: implemented, source-level syntax check still required in the current commit workflow.
- Server-side authoritative price calculation: not implemented.
- Atomic checkout and idempotency: not implemented.
- Isolated PostgreSQL/RLS replay: blocked by incomplete historical migration sources.
- Production data and schema remain untouched.

The digital menu must not be described as commercially ready until the backend price-integrity, atomicity, idempotency, tenant-isolation, and real-device/end-to-end release gates pass.


## Isolated CI readiness checkpoint

Repository workflow review confirms that `.github/workflows/test-commercial-reseller-isolated.yml` does create a disposable local Supabase stack on a GitHub-hosted runner, but its first executable step is the fail-closed `supabase/audits/replay_preflight.py`. Only after that passes does it start Supabase, apply the documented legacy baseline, replay migrations and run structural/security SQL checks.

The preflight source itself still blocks replay when any of these conditions remain:
- duplicate or non-14-digit migration filenames;
- historical setup warning that the repository does not contain a fully verified clean-room migration history;
- missing authoritative `CREATE TABLE` sources for the 12 listed courier/platform-delivery relations.

The latest workflow run associated with this documentation commit is named `Deploy isolated Maaref commercial support preview` and completed successfully. It is a support-preview deployment, not the isolated database workflow, so it is not evidence of PostgreSQL replay, RLS execution, or checkout RPC correctness. No database workflow run was dispatched; no dispatch capability was available in the connected GitHub actions.

Decision: keep the database workflow fail-closed. Do not weaken or skip the preflight, do not apply catalog snapshots as migrations, and do not add guessed table definitions. The next admissible engineering task is historical source recovery for the missing migration objects, followed by a clean disposable replay. Until then, checkout RPC implementation remains blocked from safe execution testing.

