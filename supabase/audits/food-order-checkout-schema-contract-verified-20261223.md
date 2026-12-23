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
