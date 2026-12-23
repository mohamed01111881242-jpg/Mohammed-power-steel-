# Food Order Atomic Checkout — Live Catalog Verification

Date: 2026-12-23
Project: `llkxjglbxxsrhagjfhqx`
Repository branch: `feature/maaref-commercial-platform`

## Safety boundary

This review used only PostgreSQL catalog metadata, function definitions, trigger definitions, RLS policy expressions, table definitions, index definitions and migration-history metadata.

- No customer/order rows were queried.
- No production data was inserted, updated or deleted.
- No schema, policy, grant, function or trigger was changed.
- No migration was applied.
- No merge to `main`.

## Confirmed live checkout primitives

### 1. Existing customer food checkout is not a single server transaction

The live schema exposes:
- `public.save_food_order_handoff(uuid,text,text,text,double precision,double precision,text)`
- `public.save_food_order_handoff(uuid,uuid,text,text,text,double precision,double precision,text)`

Both overloads save/upsert `delivery_handoff_details` for an existing food-order request. Neither creates the parent `service_requests` row or the `restaurant_order_items` snapshots.

The 8-argument overload additionally binds the request to `targeted_provider_organization_id`, checks the selected organization is a restaurant, checks customer ownership/membership, and validates phone digit length and coordinates. It still does not calculate menu prices or create the complete checkout transaction.

### 2. Similar atomic function is for a different workflow

The live database exposes `public.create_external_delivery_request` with restaurant-manager authorization. It creates a standalone `delivery` request, handoff details, pickup location and route details in one function transaction.

It is not a customer `food_order` checkout function and must not be repurposed as one. Its authorization model and data lifecycle are different.

The repository file `supabase/migrations/20261202065000_atomic_external_request_creation.sql` also defines this external-delivery workflow, not customer food checkout.

### 3. Food-order trigger does not create delivery

The live trigger `create_delivery_request_after_food_order` runs after insert on `service_requests`, but its trigger function `private.create_delivery_request_for_food_order()` currently only returns `NEW`.

The real delivery task is created later through the restaurant-ready workflow. Preserve that separation: customer checkout creates a food order; the restaurant creates its delivery task only when the order is ready.

### 4. No server-side idempotency primitive exists on the inspected order tables

The inspected `service_requests` columns do not contain an idempotency key. The inspected `restaurant_order_items` columns do not contain an order-level idempotency key. The indexes on these tables do not include a customer-scoped unique idempotency key or a separate order-key registry.

The existing unique partial index `service_requests_one_delivery_child_idx` only prevents more than one delivery child per parent; it does not deduplicate customer food-order submissions.

### 5. Live RLS policies do not prove tenant authorization for the entire customer checkout

The live `service_requests` insert policy checks:
- `created_by = auth.uid()`
- membership in the customer organization
- the relevant platform feature flag

The live `restaurant_order_items_customer_insert` policy checks:
- the parent is a food order
- the selected restaurant matches `targeted_provider_organization_id`
- the customer is authorized for the parent request
- the selected organization is a restaurant

Neither inspected policy expression enforces an active commercial `tenant_organization_links` relationship or `tenant.manage_restaurants` capability. The current 8-argument handoff function definition likewise does not check the active tenant link/capability.

This is a required security condition for a tenant-owned commercial menu branch. The atomic checkout RPC must resolve and validate the active tenant/branch relationship server-side rather than trusting a client-provided tenant ID.

## Migration-history discrepancy

The connected Supabase migration-history metadata returned 415 applied-history entries, while the inspected development repository tree contains 260 migration files.

This count discrepancy is not proof that all 155 extra history entries are missing from every branch or that the database is necessarily unhealthy. It does establish that a clean replay cannot be assumed from the current repository migration directory alone. The known historical source gaps and replay preflight must remain fail-closed until reconciled.

## Required atomic checkout design

A future authenticated RPC must:
1. Derive the customer user from `auth.uid()`; never accept a caller-supplied customer identity.
2. Claim a server-side idempotency key uniquely scoped to the authenticated customer. Reusing the same key with the same normalized payload returns the same request ID; reusing it with a different payload returns a conflict.
3. Resolve the selected restaurant branch to its active commercial tenant link and verify the tenant, branch, publication and license/entitlement state.
4. Verify the caller is allowed to create a customer order and that the selected restaurant is a valid active restaurant branch in that tenant.
5. Lock or consistently read the selected available menu rows; validate every item, option, add-on and quantity.
6. Calculate unit prices, extras, line totals and the final order total from canonical database menu values. Client-submitted prices and totals are never authoritative.
7. Insert the food-order parent, canonical immutable item snapshots and private `delivery_handoff_details` in one database transaction.
8. Preserve the existing later restaurant-ready delivery task creation. Do not create or dispatch a delivery task at customer checkout.
9. Enforce tenant isolation and direct-RPC security, with safe errors and audit records.
10. Be tested for rollback at every write boundary, retry after timeout, concurrent duplicate submissions, cross-customer key reuse, cross-tenant attempts, stale menu prices and invalid handoff data.

## Current decision

Do not implement speculative SQL or apply a migration to production. The safe isolated PostgreSQL/RLS replay remains blocked by incomplete and unreconciled historical migration sources. Continue frontend/menu work independently, and keep the server-side atomic checkout as a release blocker until a disposable replay environment is available.

The menu is not commercially ready while authoritative server-side price calculation, atomic checkout, server idempotency and tenant isolation remain unimplemented and untested.


## Development-branch migration-source gap confirmed by complete Git tree

A recursive Git tree inspection of the current development branch (622 tracked entries; not truncated) and the full `supabase/migrations` directory (262 entries) found no migration that creates either of these live relations:

- `public.restaurant_order_items`
- `public.restaurant_order_operations`

The branch does contain frontend code that inserts/reads `restaurant_order_items`, and the live catalog audit confirms the relation exists in the connected production database. The live delivery lifecycle also reads `restaurant_order_operations`. However, the current repository migration history does not provide the original CREATE TABLE, constraints, indexes, RLS policies, grants, or complete dependent trigger/function source for these relations.

The checked-in `supabase/schema.sql` is a starter schema and does not contain either relation. The unrelated `database/schema.sql` is an older starter schema and is not a source for the live Supabase tables.

This is a concrete replay blocker for an isolated runtime test: do not fabricate either table from frontend inserts or from a partial live catalog description. The next recovery action is to locate the original migrations/SQL export in repository history, other accessible branches, or an owner-provided schema export. Until the exact definitions and dependencies are recovered, the atomic checkout migration and runtime fixture must remain uncreated.

## Confirmed delivery-function source chain and unresolved later delta

The repository source chain for the delivery leg includes:
- `20261201160000_link_food_orders_to_delivery_requests.sql`: initial trigger implementation created a delivery child at food-order insert.
- `20261213151000_secure_restaurant_food_delivery_request.sql`: replaces that behavior with the restaurant-manager child-delivery RPC.
- `20261213151600_require_accurate_restaurant_pickup_gps.sql`: adds the measured GPS-accuracy requirement (maximum 100 metres).
- `20261213152000_remove_legacy_restaurant_delivery_rpc_overload.sql`: removes the obsolete 9-argument overload.

The current production function definition inspected on 2026-12-23 additionally requires the restaurant order to be at the ready stage and verifies saved order items. Those exact later checks are not present in the recovered migration source files located in this branch. The production definition is not a substitute for the missing original migration. Preserve the ready-stage gate in the application and do not rewrite or replay this function from inferred SQL.

## Decision for this iteration

- No speculative SQL or migration was added.
- No customer checkout frontend switch to a non-existent RPC was made.
- No production database was changed and no customer/order rows were read.
- No merge to `main`.
- The static menu workflow validates frontend structure only; it does not prove isolated database runtime correctness.


## Recovered historical atomic-checkout migration from release branch

A broader branch scan found an original migration that was not present in the current development branch:

- Branch: `release/maaref-launch-2026-12-19`
- File: `supabase/migrations/20261219000300_atomic_food_order_creation.sql`
- Blob: `d2a5d1c5a02e96ebdb373176b46b811d2efcb836`
- Migration history: initial atomic RPC commit `2d6444ee3a708bfe62068720d88d9d63943a6fea`, followed by JSON validation, stale-price/add-on validation, and clean-definition rebuild commits; final migration commit `0663b9c579b2bc8337144903215c1ad83c4a583d`.

The recovered migration creates `food_order_submission_keys` and `public.create_food_order_atomic(...)`. It transactionally creates the `service_requests` parent, snapshots `restaurant_order_items`, and saves handoff details. It also validates current menu availability, price options, add-ons, quantities and expected prices. This is a genuine historical implementation and a useful design/source reference.

### Why it is not safe to transplant or apply as-is

1. It still depends on `public.restaurant_order_items`; it does not create that relation or `restaurant_order_operations`. It therefore does not resolve the missing table-source/replay blocker.
2. Its idempotency registry binds a key to a user and request, but does not store/compare a normalized payload hash. Reusing a key with a changed payload returns the prior request rather than reporting a payload conflict.
3. It verifies customer organization membership and that the restaurant is listed, but does not resolve the active commercial tenant/branch link, publication/license state, or a tenant capability server-side.
4. The release branch's `restaurant-checkout.html` still performs the old three separate writes (parent request, item rows, handoff RPC); it does not call `create_food_order_atomic`. The migration was therefore not evidence of a fully integrated customer checkout.
5. Its header refers to linked delivery trigger effects, but the current production trigger is a no-op and delivery is now intentionally created later after the restaurant marks the order ready. The old migration must not be replayed without preserving that current lifecycle.
6. The current production delivery RPC additionally enforces ready-stage and saved-item checks absent from the recovered delivery migration chain.

### Recovery decision

- The historical SQL is now located and its limitations are recorded; it is not copied into the active migrations directory or applied.
- Reuse its transaction and canonical price-validation logic only after the exact base-table definitions, current delivery lifecycle, and tenant authorization contract are reconciled.
- Keep the current checkout on its existing path until a replacement RPC is fully tested in an isolated PostgreSQL environment.
- No production changes, no data reads, and no merge to `main`.
