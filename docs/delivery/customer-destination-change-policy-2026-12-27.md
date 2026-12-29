# Customer destination change and distance repricing — 2026-12-27

## Status

Approved product rule; implementation specification only. This document does not change production behavior, database schema, courier charges, or live orders.

## Binding rule

For every delivery order, the originally accepted destination and its server-issued route quote remain the baseline. If the customer asks to change the destination, Maaref must calculate a fresh road-route quote for the proposed destination and charge only the positive difference from the original delivery fee.

- Original road distance and delivery fee are immutable order facts.
- New distance must come from the configured route provider/server quote, not a straight-line estimate or a courier-entered number.
- Increment = max(0, new quoted delivery fee - original accepted delivery fee).
- Show the customer the proposed destination, new route distance, new delivery fee, and incremental amount before asking for explicit confirmation.
- No destination update, additional charge, or courier reroute is authorized until the authenticated customer explicitly accepts that exact quote.
- If the customer declines or the quote expires, retain the original destination and original accepted quote. The courier must not independently change the address or price.
- If the new route is cheaper, do not create a negative charge or silently alter the accepted price; route the adjustment for the existing support/finance policy rather than inventing a refund rule.
- If routing is unavailable, do not estimate or charge. Keep the original destination and escalate to support.

## Example using the current EGP 7/km road-distance tariff

Original route: 6 km; original fee: EGP 42.
Proposed route: 9 km; new fee: EGP 63.
Customer-approved increment: EGP 21.

The EGP 21 is an addition to the delivery fee only after customer confirmation. It is not a second full delivery fee and must not be calculated twice.

## Required server-side record

The eventual implementation must persist an append-only destination-change attempt/decision record containing:

- order/request ID and courier assignment ID;
- requesting actor and authenticated customer identity;
- original destination reference, original route quote ID, distance, and fee;
- proposed destination reference, new route quote ID, distance, fee, and quote expiry;
- computed non-negative increment in integer piastres;
- customer decision (accepted, declined, expired) and server timestamp;
- idempotency key and outcome/status.

The accepted destination and accepted quote must be updated together in one server transaction after verifying that the quote is still valid, the request is in a changeable state, the customer owns the request, and the decision matches the exact quote shown. Repeated submissions with the same idempotency key and payload return the original result; a reused key with a different payload is rejected.

## Courier and support behavior

- Courier may request/submit a destination-change issue but cannot set a destination, route fee, or customer approval.
- Customer is shown the quote and explicitly confirms or declines.
- On acceptance, the server updates the destination/quote and sends the new route to the courier.
- On decline, expiry, or routing failure, the original destination remains authoritative; support handles any delivery obstacle.
- Preserve the complete old/new address and quote history for customer support and audit.
- A destination change alone must not create an automatic courier debt, cancellation fee, waiting fee, or duplicate remittance entry.

## Financial and safety invariants

- Use integer piastres for all monetary calculations.
- The increment is derived server-side from two trusted road-route quotes; never trust client totals or courier-supplied distance.
- Record the incremental delivery charge separately from food subtotal and product-unit service fees.
- Reconcile the increment exactly once with COD collection/remittance. Do not add it again to product-unit fees or collect the full new delivery fee on top of the original fee.
- Preserve the existing courier/company settlement contracts; this policy does not redefine their revenue shares.
- No change to historical orders, existing wallet entries, or production data.

## Required tests before activation

1. 6 km / EGP 42 to 9 km / EGP 63: increment exactly EGP 21.
2. Customer accepts: one destination/quote update and one increment record.
3. Customer declines: original destination and fee remain unchanged.
4. Expired quote: reject acceptance; no update or charge.
5. Route provider unavailable: no guessed distance or fee; support escalation.
6. Customer attempts to change another customer's order: authorization failure.
7. Courier attempts to self-approve or submit a client-computed fee: reject.
8. Duplicate accept request with same key/payload: same result, no duplicate charge.
9. Same key with different destination/quote: reject.
10. Concurrent destination changes: only one current accepted quote; stale decision rejected.
11. Delivered/cancelled/otherwise locked order: reject address change and preserve audit.
12. COD reconciliation: collect only the approved increment once; original fee is not collected twice.
13. Shorter route: no negative charge; support/finance review path only.
14. Regression: ordinary checkout, courier assignment, delivery completion, remittance, and company-courier settlement remain unchanged.

## Release gate

This specification must be implemented additively, covered by static and disposable-PostgreSQL integration tests, then browser/device tested for customer consent and courier route refresh. Until those gates pass, it is an approved rule but not a live feature. Keep PR #72 Draft; do not merge, deploy, or write to production.

## Customer quote-preview contract — implementation proposal

- Added proposal-only `preview_my_food_order_destination_change(request_id, new_quote_id, new_address)`.
- The authenticated customer can retrieve the currently accepted address/route/fee and the proposed address/route/fee, positive incremental amount, currency, and quote expiry before accepting.
- Preview is read-only: it does not consume the quote, update the handoff destination, or create a financial entry.
- Both preview and acceptance validate that the new quote belongs to the same customer and restaurant, is unexpired and unused, and matches the accepted quote's pricing policy and pickup-location version and coordinates.
- Acceptance remains a separate explicit customer action through `accept_my_food_order_destination_change`; declining or letting the quote expire causes no mutation.
- The customer page currently loads food-order progress through the legacy request flow, while `restaurant-checkout.html` uses the new atomic checkout proposal but is deliberately fail-closed. The quote-generation endpoint and a tested customer-side handoff for this preview RPC have not yet been established. Therefore no consent button or live UI was added in this batch; wiring a speculative UI would risk showing a quote that the server cannot produce or safely bind.
- The proposal still needs disposable-PostgreSQL execution and end-to-end customer consent tests. It remains outside `supabase/migrations/`.

## Customer destination consent UI — gated implementation batch

- Added a customer-side destination change panel to the food-order card, with map pin selection through the existing MaarefRouting helper and a required human-readable address.
- The customer UI requests a server-generated `restaurant-delivery-quote`, then calls the read-only destination preview RPC. It displays old/new address, road distance, old/new delivery fee, the positive delta only, and expiry.
- Explicit acceptance calls the idempotent acceptance RPC; decline clears the pending preview locally and leaves the original address untouched.
- The release flag is deliberately hard-coded false. The panel is not exposed to customers until the destination SQL proposal is validated/applied in an isolated environment, the edge function and its configuration are confirmed, and the delta is integrated into COD totals, courier cash evidence, and remittance exactly once. The existing immutable payment snapshot must remain unchanged.
- Added a static UI contract test and wired it into the courier static workflow.
- No database SQL was applied and no production function was deployed. Static CI must run before this batch can be considered passed.

## Approved destination delta — COD and courier ledger integration proposal

- The original immutable `restaurant_order_payment_snapshots` row is never updated. The authoritative payable amount is derived as original expected COD + the sum of accepted positive destination deltas.
- Repeated changes now compare the next quote against the amount already approved for collection (original delivery fee + prior positive deltas), not just the previous route quote. This prevents a cheaper intermediate route from erasing a previously accepted increase or causing a later increase to be counted twice.
- At delivered transition, courier gross delivery entitlement includes the same accepted delta sum. The existing 15% Maaref share is recalculated on that adjusted delivery fee and the courier receives the exact 85% remainder; the separate EGP 4 completion bonus remains unchanged.
- The expected-remittance snapshot now records the destination delta separately and stores adjusted expected customer total, adjusted delivery component, 15% share, and remittance due.
- The courier collection RPC derives the same delta sum from accepted events. It raises the COD ceiling and delivery-component ceiling by that amount, while leaving product-unit fee unchanged. The finance assessment RPC validates the recorded delivery cash component against the immutable original route quote plus accepted deltas.
- No client-supplied delta is trusted. No original payment snapshot or historical ledger event is edited. The same accepted-event sum is used by entitlement, expected remittance, cash evidence, and finance assessment.
- Regression coverage includes repeated route quotes (EGP 50 -> 70 -> 60 -> 65 -> 80): the approved payable increments are EGP 20 then EGP 10, not EGP 25 or EGP 35; the total payable delivery amount is EGP 80.
- These are proposal-only SQL and static contract changes. They still require isolated PostgreSQL tests for acceptance/delivery/collection/assessment concurrency, duplicate keys, partial cash, online orders, and reversal paths. Customer release remains disabled.
