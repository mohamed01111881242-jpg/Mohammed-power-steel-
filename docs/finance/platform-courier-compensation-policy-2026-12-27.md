# Maaref platform/free-courier compensation policy — 2026-12-27

## Scope and decision

This policy applies automatically to couriers who are directly approved and dispatched by Maaref as platform/free couriers. They are not delivery-company couriers.

It does not change the existing company-courier compensation contract (85% courier / 10% delivery company / 5% Maaref). It also does not activate or replace the optional company add-on: companies remain on their existing contract unless they request the add-on and Maaref administration approves it. The product-unit fee below is part of this Maaref platform-courier lane; do not apply it to a legacy company lane unless an approved company add-on explicitly includes it.

## Confirmed platform-courier formula

For each successfully completed delivery, use the immutable delivery-fee quote snapshot attached to the platform assignment:

- Gross delivery fee = the quoted customer delivery fee.
- Maaref share = 15% of the gross delivery fee.
- Courier delivery earning = 85% of the gross delivery fee.
- Completion incentive = EGP 4 per completed delivery.
- Courier entitlement = courier delivery earning + completion incentive.

Example: 20 road-km at EGP 7/km:
- Gross delivery fee: EGP 140.
- Maaref share: EGP 21.
- Courier delivery earning: EGP 119.
- Completion incentive: EGP 4.
- Total courier entitlement: EGP 123.

Use integer piasters for persisted amounts. Round Maaref's 15% share to the nearest piastre, then calculate the courier's 85% earning as the exact remainder (gross minus Maaref share); never round both shares independently, because that can create or lose a piastre. Do not calculate money from a client-submitted total.

## Two separate accounting ledgers

### A. Courier entitlement ledger

This is what Maaref owes the courier:
- EGP 119 delivery earning in the example.
- EGP 4 completion incentive after the delivery is verified as completed.
- Net entitlement: EGP 123.

The courier-facing wallet shows only the courier's own earnings, incentives, adjustments, payouts, and remaining payable balance.

### B. Courier-to-Maaref remittance ledger

This is what the courier owes Maaref from money collected on Maaref's behalf:
- EGP 21 Maaref share from the example's delivery fee, when the courier collected the delivery fee in cash.
- The separately approved product-unit service fee, when applicable and collected by the courier.
- Other explicitly identified amounts collected for Maaref.

Track assessed, collected, remitted, partially remitted, reversed, disputed, and outstanding amounts with immutable references and idempotency keys. Support partial remittances and receipts. Do not treat a wallet earning as a remittance payment.

**No double deduction:** the 15% is not subtracted again from the EGP 123 courier entitlement. It is recorded once in the separate remittance liability ledger. In the example, the courier's delivery-fee cash reconciliation is EGP 140 collected = EGP 119 courier delivery earning + EGP 21 due to Maaref. The EGP 4 incentive is a separate Maaref-funded entitlement.

## Product-unit fee boundary

The approved customer fee in the Maaref platform/free-courier lane is EGP 2 per product unit for restaurant food orders. The cap depends on the persisted product subtotal:
- If product subtotal is below EGP 1,000: EGP 2 per unit, capped at EGP 12 per order.
- If product subtotal is EGP 1,000 or more (including exactly EGP 1,000): EGP 2 per unit with no EGP 12 cap.
- Delivery distance, delivery fee, and service fees are not product units and are not counted as units.

When the courier collects this fee, record it only in the Maaref remittance ledger, not as courier earnings. For non-product parcel deliveries, product-unit fee is zero.

Derive quantity and subtotal only from persisted `restaurant_order_items` linked to the parent food-order request, never client totals. Product units are `sum(quantity)`. Product subtotal is `sum(line_total_egp)`; the verified order-item constraint defines each line total as `(unit_price_egp + extras_total_egp) × quantity`, so selected add-ons contribute to product subtotal but do not count as extra units. Exclude delivery and separately charged service fees from this subtotal.

## Exactly-once and audit requirements

- The completion fact is unique by platform assignment and delivery request.
- The earning and incentive postings must be transactionally tied to the verified first delivered transition, or use a transactional outbox with a unique event key.
- Suggested stable keys: `platform-delivery-earning:<delivery_request_id>`, `platform-delivery-incentive:<delivery_request_id>`, and `platform-delivery-maaref-share:<delivery_request_id>`.
- A duplicate handoff proof, repeated delivered update, notification retry, or job retry must not create a second earning, incentive, or remittance assessment.
- Store assignment, delivery request, courier, source quote, policy version, gross fee, percentage, piaster amounts, and completion timestamp on each financial event.
- Corrections use linked reversal events; never edit or delete posted financial history.
- Cash receipt and remittance events are separately referenced, can be partial, and cannot exceed the outstanding amount.
- Company-courier settlement triggers and historical 85/10/5 entries remain untouched.
- Finance-only permissions control approvals, manual adjustments, remittance reconciliation, and reversals. Support staff cannot edit balances.

## Implementation gate

This document confirms the compensation formula but is not an applied migration. The completion snapshot SQL is still proposal-only. Before any financial writer is added:
1. Run the completion snapshot proposal and disposable SQL tests on an isolated PostgreSQL database.
2. Build a separate platform-courier wallet posting and Maaref remittance posting in one transaction or a safely idempotent outbox flow.
3. Add concurrent duplicate-completion, partial-remittance, reversal, role-permission, and accounting-balance tests.
4. Keep production read-only until all isolated tests pass and the user explicitly approves deployment.
