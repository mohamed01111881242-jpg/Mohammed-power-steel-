# Food Order Checkout — Verified Schema Contract Addendum

Date: 2026-12-23
Branch: `feature/maaref-commercial-platform`
Project: `llkxjglbxxsrhagjfhqx`

## Scope and safety

This addendum records schema metadata and function definitions only. No customer/order rows were queried. No production DDL/DML, policy, function, trigger, or grant changes were made. No migration was applied and no change was made to `main`.

## Verified live columns

### Commercial ownership

- `commercial.business_tenants`: `id`, `status`, `source_type`, `mapped_organization_id`, `created_by`, `reseller_id`.
- `commercial.tenant_branches`: `id`, `tenant_id`, `brand_organization_id`, `branch_organization_id`, `branch_status`, `created_by`.
- `commercial.tenant_organization_links`: `id`, `tenant_id`, `organization_id`, `unit_type`, `status`, `created_by`.

The active relationship must be resolved from these canonical relations on the server. Do not trust a tenant ID supplied by the browser. The exact accepted status values and capability-grant storage must be confirmed from constraints and policy/function definitions before implementation.

### Menu and order snapshots

- `public.restaurant_menu_items`: `id`, `organization_id`, `name`, `description`, `category`, `price_egp`, `is_available`, `price_options jsonb`, `addons jsonb`.
- `public.restaurant_order_items`: `request_id`, `restaurant_organization_id`, `menu_item_id`, `item_name`, `variant_name`, `quantity`, `unit_price_egp`, `addons jsonb`, `extras_total_egp`, `line_total_egp`.
- `public.service_requests` includes `id`, `organization_id`, `created_by`, `request_type`, `targeted_provider_organization_id`, `parent_request_id`, `status`, `title`, `details`, and `delivery_priority`.
- `public.delivery_handoff_details` stores the request ID, contact name/phone, dropoff address, coordinates and city.

The JSON structures and validation rules for `price_options` and `addons` must be inspected from the canonical menu-write contract and its migrations before writing price-calculation SQL. Column names alone do not establish a safe JSON schema.

## Function-level finding

Two live overloads of `public.save_food_order_handoff` exist:

1. Seven arguments: finds a food order by request ID, checks that the caller is a member of the customer organization, validates handoff fields, then upserts handoff details.
2. Eight arguments: additionally binds the request to the selected restaurant organization, checks that the caller is the request creator or a member of the customer organization, validates the restaurant account type and handoff fields, then upserts handoff details.

Neither overload creates the parent request or item snapshots, calculates prices, claims an idempotency key, or verifies the active commercial tenant/branch relationship and its entitlement. The seven-argument overload also does not explicitly compare `created_by` with `auth.uid()`; do not use it as the authorization foundation for a new checkout flow.

## Implementation gates before SQL

1. Confirm tenant-link status constraints, branch-status constraints, tenant entitlement/capability storage, and the authoritative permission-check helper.
2. Confirm the JSON schema and pricing semantics of menu variants/options and add-ons from source migrations and the menu editor write path.
3. Confirm all required `service_requests` defaults/check constraints and relevant insert triggers without reading customer rows.
4. Design one authenticated transaction that claims a customer-scoped idempotency key, resolves tenant and branch server-side, validates published/available menu items and selections, calculates all prices from canonical values, then inserts parent + immutable item snapshots + handoff.
5. Keep delivery-task creation in its existing later restaurant-ready lifecycle; checkout must not dispatch delivery.
6. Test rollback, same-key retry, same-key/different-payload conflict, concurrent duplicate attempts, cross-user key reuse, cross-tenant branch access, revoked entitlement, stale prices, invalid option/add-on IDs, quantity limits and handoff validation in disposable PostgreSQL/RLS.
7. Do not add a migration or change production until the isolated replay environment is reproducible and these tests pass.

## Current decision

The verified schema is enough to specify the data contract, but not enough to safely write executable SQL: the option/add-on JSON contract, exact entitlement enforcement path and full replayable schema history remain unresolved. Continue independent menu frontend work. Keep atomic checkout, server-side idempotency and tenant authorization as release blockers.


## Confirmed menu JSON write/read contract (source review)

The current restaurant menu editor's `parseLines` writes both `price_options` and `addons` as arrays of objects shaped like:

```json
[{ "name": "اسم الاختيار", "price": 12.5 }]
```

The editor originally accepted 30 lines for both fields, but the live database enforces `restaurant_menu_items.addons` as an array of at most 20 entries while `price_options` has no equivalent count limit. The development branch now caps add-ons at 20 and price options at 30, with a regression assertion in `.github/workflows/test-digital-menu-static.yml`. Each line requires a non-empty name and finite non-negative price, and the last colon is parsed as the name/price separator. The storefront reads variants by array index and sends a selected variant name plus add-on objects containing client-visible names and prices. The restaurant order snapshot columns store `variant_name` and `addons` JSONB, along with numeric unit/extras/line totals.

### Consequence for the atomic RPC

- The client must send stable selection identifiers, or the RPC must resolve exact canonical names/values under a locked menu row; never accept the client-supplied add-on prices as authoritative.
- Because the current JSON entries have no stable IDs, matching by name must reject duplicate names within a single item/field or use an explicit canonical index plus a strict locked-row lookup. Do not trust the index without validating it against the current locked array.
- Variant selection must be checked against the current `price_options` array; if no variant is selected, use `price_egp`.
- Add-ons must be checked against the current `addons` array; legacy string add-ons are rendered by the storefront as zero-price choices, so the server contract must either preserve that exact rule or reject unsupported legacy forms consistently.
- Quantities must be bounded server-side (the current storefront caps each line at 50; the RPC must enforce its own limit regardless of browser validation).

This source review narrows the JSON contract but does not resolve the exact entitlement/capability check, historical replay gaps, or the need for a disposable PostgreSQL/RLS test environment.


## Additional live constraints and lifecycle triggers

Read-only metadata inspection confirmed:
- `restaurant_menu_items.addons` must be a JSON array with at most 20 elements; `price_options` must be a JSON array.
- `restaurant_order_items.quantity` is 1–50; item names are 1–160 characters; variant names are at most 120 characters; add-ons are a JSON array with at most 20 elements; unit and extras prices are nonnegative; `line_total_egp` must equal `round((unit_price_egp + extras_total_egp) * quantity, 2)`.
- `delivery_handoff_details` requires a 2–120 character contact name, phone containing 8–15 digits, address length 5–500, and valid latitude/longitude ranges.
- `service_requests` accepts `food_order` and `delivery` request types; status values are draft/open/in_progress/completed/cancelled; delivery priority is standard/urgent.
- The `create_delivery_request_after_food_order` trigger exists, but its current trigger function is a no-op. This is consistent with the later ready-state workflow: the restaurant UI invokes `create_restaurant_food_order_delivery_request` after an order is marked ready. That RPC validates restaurant manager role, ready state, existing items/handoff, accurate pickup GPS (100m or better), then creates or reuses the child delivery request and dispatches it. Do not move delivery creation into customer checkout.

The frontend add-on cap fix is committed on the development branch; its static regression workflow passed in run `51313017413`.


## Ready-state delivery lifecycle — production metadata recheck

A subsequent read-only metadata inspection confirmed the production lifecycle contract:

- The public `create_restaurant_food_order_delivery_request` RPC delegates to a private SECURITY DEFINER implementation.
- The implementation requires an authenticated restaurant owner/admin/manager, verifies the selected restaurant owns the food order, requires the restaurant operation state to be `ready`, requires at least one saved order item and an existing customer handoff record, and validates pickup GPS accuracy at 100 metres or better.
- It creates or reuses the child delivery request, copies the authorized customer handoff into delivery-specific records, updates route details, and calls the ready-order dispatch routine.
- `update_restaurant_order_stage` permits only the forward sequence `confirmed → preparing → ready`; the restaurant page calls the delivery-task RPC only after a successful `ready` transition.
- The trigger function `private.create_delivery_request_for_food_order()` currently returns `NEW` without creating a delivery task. This is intentional for the ready-state flow; do not restore automatic child-delivery creation at checkout.
- The private implementation's defining migration/source file was not found among the current development branch's migration files. This is a separate migration-history recovery item; do not recreate it from the live function definition without recovering its reviewed original source.

### Checkout release implications

Customer checkout still performs three independent writes: parent `service_requests`, `restaurant_order_items`, and `save_food_order_handoff`. The browser session marker is a useful local duplicate-submit guard but is not server idempotency and cannot guarantee atomic rollback after a network interruption. The release blocker remains an authenticated server transaction that claims a customer-scoped idempotency key and writes the parent request, immutable item snapshots, and handoff together. Delivery dispatch remains a later restaurant-ready action.


## Source recovery correction — original restaurant delivery function found

A targeted Git-history search located the original defining migration for the restaurant food-order delivery leg. The earlier statement that its source was not found is corrected.

- Original baseline: `supabase/migrations/20261213151000_secure_restaurant_food_delivery_request.sql`
- Commit: `0c1ccde3cb6e93943dd5f2c9b1317dba4f4d7d7c`
- Current branch blob SHA: `2600676dc5eaba7b5161aff6657e0cb3e400308f`
- GPS hardening migration: `supabase/migrations/20261213151600_require_accurate_restaurant_pickup_gps.sql`
- GPS hardening commit: `c91aa1a7fd793b254666b96ba8d986c4fc1348c2`

The recovered baseline confirms that the function:
1. Requires an authenticated restaurant owner/admin/manager.
2. Locks the accepted food-order parent request.
3. Loads the customer's handoff details.
4. Returns an existing child delivery request when one is already linked.
5. Otherwise creates the child delivery request, pickup location, copied delivery handoff, and route details in one PostgreSQL function transaction.
6. Exposes an authenticated wrapper and restricts the private function's execute ACL.

The subsequent GPS migration adds a pickup accuracy argument and rejects accuracy worse than 100 metres. These are authoritative historical sources for the original baseline and its GPS hardening—not proof that they reproduce the current production function exactly. The read-only production definition previously inspected includes later ready-stage and saved-item checks that are not present in these two recovered versions. The later migration(s) that introduced those checks still need to be located before treating this as a complete replay chain.

## Atomic customer checkout — source facts and next implementation gate

The customer checkout implementation was inspected directly in `restaurant-checkout.html` on this branch (blob SHA `8bce9211fad0174928cc05b81841c8e4911e96de`). It currently:
- verifies the published menu and rechecks current prices;
- writes the parent `service_requests` row;
- writes `restaurant_order_items` snapshots separately;
- calls `save_food_order_handoff` separately;
- uses a browser session-storage marker to block uncertain retries, but does not send a server-claimed idempotency key.

The recovered delivery-leg function is already transactional for the child delivery request and its route/handoff copies. It must remain downstream of restaurant readiness; it is not the missing atomic customer-checkout operation.

Do not combine these two transactions or move delivery dispatch into checkout. The next SQL design remains a separate customer-scoped atomic checkout RPC, with canonical server-side price resolution, one-time idempotency-key claim, and atomic parent/items/handoff writes. Before authoring that migration, finish verifying the original `restaurant_order_items` table definition, service-request insert defaults/triggers, tenant/branch entitlement authorization, and exact latest production-vs-repository function definition. No production change or main merge is authorized by this recovery.
