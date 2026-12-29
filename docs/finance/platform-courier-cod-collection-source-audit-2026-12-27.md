# Platform courier COD and product subtotal source audit — 2026-12-27

## Scope
Read-only inspection of the live production catalog and the repository's current food-order checkout proposal. No production writes or migrations were run.

## Verified source-of-truth facts

1. `restaurant_order_items` is the persisted item snapshot table. It contains `quantity`, `unit_price_egp`, `extras_total_egp`, `addons`, and `line_total_egp`.
2. The table constraint defines `line_total_egp = round((unit_price_egp + extras_total_egp) * quantity, 2)`. Therefore:
   - Product units = sum of item `quantity`.
   - Product subtotal = sum of `line_total_egp`.
   - Add-on prices contribute to the line/product subtotal but add-on selections are not additional product units.
   - Delivery fee and separately charged service fees are not part of this product subtotal.
3. The reviewed `create_food_order_atomic_v2` function accepts item details, contact and drop-off data, and a delivery quote ID. It has no payment-method or COD argument. It writes the parent `service_requests` row, item snapshots, and `delivery_handoff_details`.
4. The inspected live columns for `service_requests`, `restaurant_order_items`, `delivery_handoff_details`, `delivery_route_quotes`, and `platform_delivery_assignments` do not expose an authoritative payment method, COD amount, cash-collected flag, or collection receipt.
5. `delivery_handoff_details` stores contact and drop-off details only. `delivery_route_quotes` stores delivery price/distance/expiry, not payment collection state.
6. The current branch's `restaurant-checkout.html` has `ATOMIC_FOOD_ORDER_RELEASE_ENABLED=false`; it fails closed and disables order confirmation. The inspected checkout payload contains delivery quote, customer/restaurant IDs, contact/drop-off fields, item snapshots, and order note, but no payment-method/COD field.

## Approved product-unit calculation

- EGP 2 per product unit.
- Product subtotal below EGP 1,000: cap at EGP 12 per order.
- Product subtotal exactly EGP 1,000 or higher: no cap; EGP 2 per unit.
- For example, a two-unit order with subtotal EGP 195 incurs EGP 4; a seven-unit order below EGP 1,000 incurs EGP 12; a seven-unit order at/above EGP 1,000 incurs EGP 14.
- This fee is a Maaref collection, not courier earnings. Record it as a remittance liability only when the courier actually collects it.

## Blocking implementation decision

Do not create an automatic courier-to-Maaref cash-remittance posting based on assumptions. The platform currently has no verified COD/payment-method or cash-collected source in the inspected schema and checkout RPC. Before financial posting, add or identify an authoritative server-side payment/collection record, bind it to the food-order and delivery request, snapshot it immutably, and verify the actual collected amount. Online-paid orders must not create a courier cash-remittance liability for money the courier did not receive.

The 15% Maaref share and EGP 4 courier incentive remain approved policy, but the remittance side must distinguish:
- courier-collected cash (creates a courier-to-Maaref remittance due);
- customer-paid online (settled through the platform/payment processor, not courier cash remittance);
- unknown/unverified collection (hold for review; no assumed cash posting).

## Safety
This audit is documentation only. No schema changes, financial postings, production writes, or deployment occurred. The order checkout remains disabled in the inspected branch.