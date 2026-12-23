# Food order → delivery lifecycle — live contract review

Date: 2026-12-23
Project: `llkxjglbxxsrhagjfhqx`
Scope: read-only Supabase catalog/function inspection and development-branch source review.

## Confirmed live lifecycle

1. Customer checkout creates the parent `service_requests` row with `request_type='food_order'`.
2. The `create_delivery_request_after_food_order` AFTER INSERT trigger exists, but its current trigger function `private.create_delivery_request_for_food_order()` only returns `NEW`; it does not create a delivery child at checkout.
3. The delivery leg is created later, after restaurant preparation: `restaurant.html` calls `create_restaurant_food_order_delivery_request` from the restaurant's courier-task action.
4. The live private function requires an authenticated restaurant owner/admin/manager; the target restaurant and food-order relationship must match; restaurant order operations must be `ready`; order items and customer handoff details must exist.
5. The delivery function validates pickup coordinates and GPS accuracy (maximum 100 metres), reuses an existing delivery child where possible, upserts pickup location, copies customer handoff details to the delivery request, upserts route details, and calls `private.dispatch_ready_restaurant_food_order`.
6. The child delivery request is linked with `parent_request_id`; customer tracking reads the child and courier assignment state only for the authenticated customer's own food orders.

## Important interpretation

The no-op trigger is not by itself a defect: it prevents a delivery job from being dispatched before the restaurant has prepared the meal and marked it ready. The actual delivery child is intentionally created from the restaurant preparation workflow. Preserve this lifecycle unless product requirements explicitly change.

## Remaining checkout gap

The customer checkout still performs separate database operations for the parent request, order items, and handoff details. The browser-side pending-attempt marker reduces accidental duplicate submissions, but does not provide server-side idempotency or atomicity across network interruption, another device, or cleared browser storage.

Required future checkout RPC:
- authenticated customer only; verify customer organization membership/ownership;
- validate tenant/branch publication and restaurant/menu eligibility;
- accept item IDs, quantities, variant/add-on selections and a client idempotency key, but never trust client-supplied prices;
- re-resolve item availability, canonical variant/add-on prices and totals on the server;
- insert parent food order, all order items and customer handoff in one transaction;
- persist a unique idempotency key scoped to the authenticated customer and return the same request ID on retry;
- preserve the existing delayed delivery creation after restaurant marks the order ready; do not create or dispatch the delivery child during customer checkout;
- test triggers, RLS, request limits, cross-tenant isolation and rollback in an exact-schema disposable PostgreSQL environment.

## Release boundary

No production DDL/DML or data reads were performed. No production functions or triggers were changed. No merge to `main`. The atomic checkout RPC remains a proposal until the historical migration replay and exact-schema integration environment are reliable.