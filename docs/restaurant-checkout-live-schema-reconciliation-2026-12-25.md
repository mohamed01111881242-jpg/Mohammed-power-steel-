# Restaurant checkout live-schema reconciliation — 2026-12-25

## Scope and safety
Read-only inspection of the active Maaref Supabase project. No DDL, DML, migration, or production configuration was changed. The checkout remains fail-closed in the development branch with `ATOMIC_FOOD_ORDER_RELEASE_ENABLED=false`.

## Verified live columns

### public.service_requests
The checkout currently relies on: `organization_id`, `created_by`, `request_type`, `title`, `details`, `city`, `budget_max`, `status`, `is_public`. The live table also has `parent_request_id`, `delivery_fee_egp`, `delivery_priority`, and `targeted_provider_organization_id`.

### public.restaurant_order_items
Verified columns: `request_id`, `restaurant_organization_id`, `menu_item_id`, `item_name`, `variant_name`, `quantity`, `unit_price_egp`, `addons`, `extras_total_egp`, `line_total_egp`.

### public.delivery_service_areas
Verified columns include `organization_id`, `city`, `district`, `service_type`, `base_fee_egp`, `estimated_minutes`, and `is_active`.

## Current client behavior confirmed in restaurant-checkout.html
The UI explicitly stops checkout while the release flag is false. If that guard were enabled, the legacy handler would:
1. insert a `food_order` row into `service_requests`;
2. separately insert rows into `restaurant_order_items`;
3. separately call `save_food_order_handoff`.

This is not atomic. It trusts client-supplied item names, prices, quantities, add-ons, and totals; the browser-side session marker is not a server idempotency guarantee. The fail-closed guard must remain in place.

## Verified delivery lifecycle facts
The existing private delivery creation path is designed to lock the parent food-order request, validate its ready stage and handoff details, and avoid duplicate delivery children through the unique parent-child index. However, the trigger named `create_delivery_request_after_food_order` currently calls a function body that only returns NEW; its name must not be interpreted as proof that delivery is automatically created. Delivery should be created only after the atomic food order is committed and the restaurant marks it ready.

## Required next implementation gate
Before enabling checkout, create and test one server-side transaction that:
- authenticates the customer and verifies customer organization membership;
- validates the restaurant organization, active branch, menu item, selected variant and add-ons against authoritative catalog rows;
- calculates every line total and the overall total on the server;
- validates restaurant availability and any applicable delivery-service coverage;
- writes the parent request, immutable item snapshots, and delivery handoff in one transaction;
- uses a client-generated UUID idempotency key plus a server-computed SHA-256 payload hash;
- returns the same request ID for a same-key/same-payload retry and rejects same-key/different-payload retries;
- never creates the delivery child until the restaurant order is ready;
- includes ACL, sequential retry, concurrent retry, rollback, forged-price, cross-tenant, inactive-branch, and duplicate-delivery tests.

## Release decision
NOT READY for production checkout. Keep the feature disabled. The live column inventory is useful grounding, but it is not a complete schema clone and does not establish that a proposed RPC compiles against every trigger, constraint, policy, and dependency. No production writes were made.
