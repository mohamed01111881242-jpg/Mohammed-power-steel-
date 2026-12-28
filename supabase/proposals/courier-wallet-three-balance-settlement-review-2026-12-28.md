# Courier wallet three-balance settlement — implementation review
Date: 2026-12-28
Status: audit complete; implementation design staged; no production changes.

## Confirmed existing structures

- `public.courier_wallet_ledger` is a general earnings/payout ledger. Its allowed entry types include `earning`, `bonus`, `debt`, `deduction`, `payout`, `adjustment`, and `reversal`. It has one signed amount column and an idempotency key unique per organization.
- The existing wallet summary nets all posted positive and negative entries together. The payout request RPC also calculates payout availability from that same net ledger. Therefore inserting restaurant principal / courier debt movements into this table would contaminate withdrawable earnings and must not be done.
- The delivery completion trigger currently snapshots delivery-fee shares into `delivery_fee_settlements`; the courier earning is inserted as `pending_review`.
- A second trigger creates `delivery_finance_ledger` entries for delivery-company and platform shares, also `pending_review`.
- Company review posts/reverses the courier earning and company share; platform review is a separate RPC. This is not the requested single atomic completion posting.
- No existing use of `entry_type='debt'` was found in the reviewed wallet migration, and no restaurant-payment RPC was found in the reviewed files. The sign convention for a debt-specific balance is therefore not inferred from the generic ledger.

## Required model

Keep three independently calculated balances, never a single net wallet:
1. **Custody / advance debt** — amounts the courier owes back for cash or purchases advanced/paid on their behalf.
2. **Collection remittance debt** — customer cash collected and owed to Maaref or the delivery company, split by the actual creditor.
3. **Courier earnings** — posted net courier earnings and approved incentives; this remains the only balance eligible for payout.

Restaurant purchase principal must not be treated as courier earnings or as a payout deduction.

## Restaurant pickup interaction

- Before the courier activates the explicit **Pay restaurant account** action, do not expose customer name, phone, exact drop-off address, or precise location.
- The first action opens a gated confirmation view with the food order, restaurant payable amount, customer collection amount, and pickup instructions. It does not itself record payment.
- Only after a separate payment/receipt confirmation, supported by an auditable payment reference or restaurant acknowledgement, record the restaurant payment and its order-linked principal movement.
- For a 300 EGP restaurant payment against 1,000 EGP prior custody debt, the custody balance temporarily becomes 700 EGP.
- When the server accepts delivery completion, atomically restore the 300 EGP principal to custody debt (the principal is now owed to the designated Maaref/company settlement party), record customer collection of 400 EGP into remittance debt, and post the delivery-fee / earnings / product-fee split from immutable order and contract snapshots.
- The customer collection example is 400 EGP = 300 EGP product principal + 100 EGP additional charges/earnings. The 100 EGP must be decomposed from authoritative delivery-fee, per-unit platform fee, and applicable incentive rules; never assume it is all courier earnings.
- Existing agreed platform product fee remains 2 EGP per unit; for order value below 1,000 EGP the cap is 12 EGP. Do not apply that cap to orders at/above 1,000 EGP unless the owner explicitly changes the rule.
- Existing courier reward approval rules remain separate; do not auto-post unapproved campaign awards.

## Implementation safety requirements

- Use a dedicated, append-only order-linked subledger for custody and remittance movements; do not overload `courier_wallet_ledger` or the withdrawable balance.
- Each movement needs organization, courier, order/delivery identifiers, creditor/beneficiary, movement type, signed amount, idempotency key, actor, timestamps, and an immutable calculation snapshot.
- Payment confirmation and delivered transition must lock the relevant order/assignment and courier balance scope, reject duplicate or conflicting idempotency keys, and commit all related entries in one transaction.
- Failed or cancelled orders need explicit reversal entries; never delete posted movements or silently reopen closed deliveries.
- The exact creditor for the returned 300 EGP principal must be captured per order (Maaref platform or delivery company), not guessed from the courier's organization.
- Preserve courier group membership, assigned supervisor, and the administration-defined shift start area/time; this work must not mutate dispatch or shift assignment data.

## Open schema dependencies before a production migration

1. Confirm the authoritative restaurant payable amount source (food-order item total / accepted offer / existing restaurant settlement record) and whether restaurant receipt is cash, bank transfer, or another verifiable mode.
2. Confirm the authoritative customer-collected amount and whether the 400 EGP is cash on delivery or another collection channel.
3. Confirm how the current food-order parent maps to its delivery child and which server-side delivered transition is canonical.
4. Reconcile existing delivery fee contract percentages with the separately approved 15% administration share. Do not silently replace the current 85/10/5 company contract split or merge the 15% rule into it.
5. Locate the existing source for the per-unit product count and the 4 EGP per-order incentive before wiring calculations.

## Next isolated implementation batch

- Recover and inspect the complete food-order schema and restaurant payment lifecycle.
- Build a disposable PostgreSQL regression fixture for: 1,000 -> 700 after confirmed 300 payment; delivery completion restores the 300 principal to the correct creditor; 400 collection is split into product principal and verified charges; concurrent retries post once; rollback leaves no partial wallet entries; cancellation reverses with compensating entries.
- Replace the current split pending-review completion path only after the full integrated test passes.
- Keep all checkout/release flags off; no production DDL, writes, deploy, or main merge.

## Read-only production schema verification (2026-12-28)

The following was inspected read-only in the Maaref Platform project; no SQL writes were issued:

- Food-order parent total is currently stored in `service_requests.budget_max`; the item-level source is `restaurant_order_items.line_total_egp`, with `quantity` available for per-unit product-fee calculation. The accepted atomic checkout proposal also snapshots authoritative menu item prices/add-ons into those rows.
- Restaurant delivery is represented by a child `service_requests` row with `request_type='delivery'` and `parent_request_id` pointing to the food-order parent.
- The company courier delivery path is `delivery_courier_assignments`; delivered transition currently fires `private.snapshot_delivery_fee_settlement()`. That trigger creates `delivery_fee_settlements`, inserts the courier earning as pending, and the separate finance trigger creates company/platform entries pending review.
- The live `get_delivery_handoff(uuid)` RPC only releases exact customer contact and destination details to an assigned company courier after pickup. It does not support the requested explicit pre-pickup “Pay restaurant account” action. A dedicated audited gate is required; do not weaken the existing handoff RPC for all callers.
- No restaurant-payment, customer-collection, or courier restaurant-purchase payment table/RPC was found in the inspected public/private schema objects. The only payment-related tables found were unrelated subscription and temporary-courier settlement tables.
- The production schema still has the `create_delivery_request_after_food_order` AFTER INSERT trigger. The deferred-child migration on the working branch is not applied to production and must remain that way until the branch is reviewed and approved.
- Existing operational structures include `courier_zone_groups`, `courier_zone_group_members`, and `courier_start_assignments` (with start location, radius, start time, effective dates). No changes to these structures are part of this finance work.

## Updated implementation boundary

The parent food amount and unit count have authoritative schema sources, but payment execution and collection confirmation do not. Do not fabricate a paid state from a courier button click alone. The UI should first open a gated order/payment detail view after the explicit action; the separate “payment completed / received from restaurant” confirmation must create a durable, order-linked payment record and only then move the custody balance from 1,000 to 700 in the example. The exact receipt acknowledgement mechanism still needs to be selected (restaurant-side confirmation, cash receipt reference, or bank-transfer reference).

## Owner decision — restaurant must confirm receipt (2026-12-28)

Approved workflow:
1. Courier taps **Pay restaurant account**. This is an intent/action only; it does not debit the courier wallet and does not reveal customer identity or exact destination yet.
2. The app shows the restaurant, order summary, amount payable, and payment method/instructions needed to complete payment at pickup.
3. Courier submits a payment-completed request with the order ID, amount, method, and a unique idempotency key. This creates a pending restaurant-payment confirmation, not a posted wallet debit.
4. The restaurant sees the pending payment in its single restaurant dashboard and explicitly confirms that it received the stated amount. A rejection leaves the courier balance unchanged and records the reason.
5. Only the restaurant's authorized confirmation posts the payment and applies the temporary custody-debt reduction (example: 1,000 EGP -> 700 EGP for a confirmed 300 EGP payment). The event is immutable and linked to the restaurant, courier, food-order parent, delivery child, and confirmation actor/time.
6. Only after the payment is confirmed does the assigned courier receive the customer handoff details, subject to the existing assignment and pickup security checks. Do not expose customer data merely because the courier opened the payment screen or submitted a pending request.
7. At server-accepted delivery completion, one database transaction restores the 300 EGP principal to the appropriate custody/remittance obligation, records the customer's 400 EGP collection, and posts the verified delivery-fee, company/platform, per-unit product-fee, and courier-earning components using immutable snapshots. It must not assume that the full 100 EGP difference is courier earnings.
8. Repeated confirmation, delivery completion, or network retries must return the original result without duplicate ledger entries. A restaurant rejection or cancelled/failed delivery must use explicit state transitions and compensating entries; no deleting posted movements.

Authorization and abuse controls:
- Only an authenticated owner/admin/manager or specifically authorized restaurant cashier for the exact restaurant organization may confirm or reject.
- The confirming restaurant organization must match the targeted restaurant on the food-order parent.
- Courier cannot confirm their own payment; the restaurant confirmation is a separate actor and auditable event.
- Amount and order reference are compared server-side against the authoritative order total and any permitted adjustment; client-supplied totals are never trusted.
- Confirmation must be rejected if the order is already cancelled/completed, the payment amount mismatches, or the payment has already been confirmed/rejected.
- Customer handoff details stay hidden until the confirmation is committed successfully.

## Implementation batch — restaurant payment confirmation (2026-12-28)

Created proposal-only SQL:
- `supabase/proposals/restaurant-courier-payment-confirmation-v1.sql`
- `supabase/tests/restaurant-courier-payment-confirmation-fixture.sql`
- `supabase/tests/restaurant-courier-payment-confirmation-regression.sql`

The proposal adds:
- An order-linked restaurant payment request with pending / confirmed / rejected states and immutable event history.
- A restaurant inbox RPC scoped to the exact restaurant organization.
- A restaurant confirmation RPC. Courier cannot confirm their own payment.
- Server-side amount calculation from restaurant order item snapshots; the client cannot submit the payable amount.
- A dedicated custody/remittance obligation subledger; positive means courier owes the named creditor, negative offsets it. Restaurant payment confirmation allocates the offset FIFO by creditor and fails closed if the verified custody balance is insufficient.
- Repeated confirmation returns the original confirmed state without creating another offset.
- A food-order handoff gate: the assigned courier can fetch customer details only after the exact delivery's restaurant payment is confirmed. Non-food delivery access rules and requester/organization-member access remain unchanged.
- RPC-only access to the new payment and obligation tables; direct client table writes are revoked.

Isolated test cases cover:
- 1,000 EGP custody balance -> pending payment leaves it at 1,000.
- Restaurant confirmation of 300 EGP -> balance becomes 700.
- Customer handoff remains hidden before confirmation and is available to the assigned courier after confirmation.
- Restaurant inbox scoping and no customer handoff fields.
- Duplicate request and confirmation idempotency.
- Restaurant rejection leaves the balance unchanged.
- Insufficient custody balance rolls back all partial ledger movements.
- Unrelated user cannot confirm.

CI history:
- Run `52334388746` failed at the regression step because the fixture set JWT identity transaction-locally; the test now uses session-level identity.
- Run `52334515953` failed while compiling the handoff function because its earlier fixture lacked `delivery_handoff_details`; the fixture now includes the table and org-member stub.
- Latest run for the completed fixture/proposal revision: `52334565620` was queued at the time of this update. Do not treat the proposal as passed until that run completes successfully.

Important remaining blockers:
1. Read-only schema inspection did not identify an authoritative current source for the opening custody balance. The new ledger must be initialized from a verified admin/company balance source; do not import or infer it from the earnings wallet.
2. The server-side customer-collection confirmation/source is not yet identified. The 400 EGP example must not be posted until the actual collection record is authoritative.
3. Reconcile the separately approved 15% administration share with the current compensation-contract split before changing delivery completion posting.
4. The 2 EGP per-unit platform fee and 4 EGP per-order incentive still need their existing authoritative calculation sources wired into the atomic delivered transaction.

No production migration was applied. No production writes, release flag change, main merge, or deployment occurred.

- Run `52334565620` reached the fixture and exposed a dollar-quote typo in the test helper functions (`as $` instead of a complete dollar-quoted body). Fixed in commit `1f7698e017d31df4cb0ee32d18644edb653c7a25`.
- Subsequent rapid commits caused intermediate runs `52334816809` and `52334847890` to be cancelled by the workflow concurrency group. The consolidated latest code revision is commit `e758ba81236ddd96f3fb3df6e910727fd77075ad`; run `52334864200` is queued for that revision and is the one to use for the next pass/fail decision.

## UI integration batch — restaurant and courier (2026-12-28)

Updated the existing single restaurant dashboard `restaurant.html`:
- Added an inbox panel for pending courier payment confirmations inside the existing orders page.
- Shows courier, item lines, payment method, amount, and request time only; it does not display customer phone/address/coordinates.
- Restaurant owner/admin/manager/cashier can confirm actual receipt or reject with a required reason.
- Inbox refreshes with the restaurant order refresh cycle.

Updated `courier.html`:
- Active assigned restaurant deliveries can expose a "دفع حساب المطعم" action only when a read-only eligibility RPC says the delivery is a food-order child.
- First tap calls a preview RPC and displays restaurant, item summary, amount, and payment method choice. It does not create a payment request.
- A separate second action is shown only after the courier confirms they actually paid; it then creates the pending confirmation request.
- The courier sees a pending state and an explicit message that custody debt is not reduced until the restaurant confirms.

Additional SQL proposal RPCs:
- `can_request_restaurant_courier_payment(uuid)`: eligibility only, no price/customer data.
- `get_restaurant_courier_payment_preview(uuid)`: restaurant/order amount preview after courier tap, no customer data, no payment write.
- `request_restaurant_courier_payment(uuid,text,text)`: separate post-payment request creation.
- Authorized cashier role added alongside owner/admin/manager for restaurant inbox and review.

Added static UI tests:
- `supabase/tests/restaurant-courier-payment-confirmation-ui-static.test.mjs`
- `supabase/tests/restaurant-courier-payment-confirmation-courier-ui-static.test.mjs`

CI updates:
- Run `52336443705` passed the courier-side static UI test.
- Run `52336528667` failed before SQL execution because the newly added preview regression block had a malformed dollar quote; corrected in commit `dfa8cbd3da7a62a5532c706806469cc5acc8c056`.
- Run `52336752883` is the current isolated PostgreSQL rerun for the repaired preview regression and latest SQL proposal; do not treat as passed until it completes.
- The earlier run `52336171403` exposed an incomplete fixture for order C; fixture was then given a 300 EGP item line, and the latest regression now reports actual status/amount if the request assertion fails.

No production migrations or writes, no main merge, no deployment. The proposal is not production-ready until the latest isolated PostgreSQL run passes and the remaining finance-source blockers below are resolved.

## Final isolated CI result for restaurant/courier payment UI batch

<2026-12-28> Latest full run `52337323386` completed successfully on commit `1e665199da8a1a8a6120cb5bf3a690debde52813` (the workflow-only follow-up commit `0714ae53c3e6431d2cb26fb88eec2b9327cfaffb` was queued separately).
All steps passed:
- Disposable payment fixture build and proposal application.
- Restaurant-confirmed payment regression: 1,000 -> 700 only after restaurant confirmation; rejection leaves the balance unchanged; insufficient balance rolls back; idempotency and customer privacy.
- Restaurant-ready delivery lifecycle regression.
- Atomic checkout client and idempotency regression.
- Restaurant dashboard payment inbox static regression.
- Courier payment preview/request UI static regression.
- Atomic checkout PostgreSQL, pricing, rollback, tenant/RLS, anonymous denial, and concurrency regressions.

The fixture issue discovered during testing was corrected: the third order's 300 EGP line item is now linked to order C, not order A. The regression suite now confirms the preview for order A is 300 EGP and the insufficient-balance scenario for order C is 300 EGP against only 100 EGP custody debt.

The SQL remains proposal-only. This successful run used disposable PostgreSQL; it does not authorize or imply production migration, deployment, or main merge.

- Final rerun `52337435594` completed with **success** on commit `0714ae53c3e6431d2cb26fb88eec2b9327cfaffb`. This is the authoritative passing run for the complete restaurant/courier payment and UI batch. All 22 validation steps passed, including both UI static tests and the existing atomic checkout/lifecycle regressions.

## Finance-source audit and opening-balance controls (2026-12-28)

Source review confirmed:
- `courier_wallet_ledger` is the posted/pending earnings and payout ledger. `request_courier_payout` calculates withdrawable balance from posted entries in that ledger. Custody and remittance principal must remain in the separate obligation ledger.
- `courier_compensation_contracts` currently requires a 100% split. Defaults are 85% courier / 10% company / 5% platform. Read-only production aggregation found one active contract with exactly 85/10/5.
- The delivered trigger snapshots those contract percentages into `delivery_fee_settlements`, creates the courier earning as `pending_review`, and creates company/platform finance rows as `pending_review`. Company and platform approvals are currently separate. Do not overwrite this flow until the requested 15% administration share is reconciled with the live contract.
- Existing four-tier rewards are campaign awards created by platform administration for a courier group and period, based on attendance, completed volume, response speed and delivery speed. They are not the same thing as a fixed 4 EGP per-order incentive.
- The inspected migrations did not establish an authoritative 2 EGP per-unit charge or a fixed 4 EGP per-order charge. Do not hardcode either into the delivery-fee split or the reward campaign calculation.

New proposal-only control:
- `record_courier_obligation_opening_balance(...)` records an opening custody/remittance balance only with an authenticated source reference and idempotency key.
- Delivery-company owner/admin/manager may record only that company's own creditor balance. Platform creditor balances require a platform finance administrator.
- A unique partial index prevents multiple opening balances for the same courier/obligation/creditor.
- The obligation ledger is protected by an append-only trigger; corrections must be new adjustment/reversal movements.
- Regression tests cover owner-authorized opening entries, platform-admin opening remittance, idempotency, duplicate opening prevention, unauthorized access, and update/delete rejection.

The opening balance remains a manually verified source entry. No real courier balances are seeded by this proposal.

## Opening-balance control regression result

Run `52338467621` completed with **success** on commit `6cf7afa5db2e10aa3250dfc2369d2122c66ff949`. The isolated suite passed:
- Owner-authorized opening custody balances for three courier test accounts.
- Platform-admin-only opening remittance balance.
- Idempotent retry returns the original opening row.
- Second opening balance for the same courier/obligation/creditor is rejected.
- Unrelated user cannot create company opening balances.
- Company owner cannot create a platform-creditor opening balance.
- Update and delete of obligation ledger rows are blocked by the append-only trigger.
- All previous restaurant/courier payment, privacy, checkout and lifecycle tests continue to pass.

No real courier opening balances were inserted into production. The opening-balance RPC remains in the proposal until separately approved and migrated through the safe release process.

## Three-balance courier wallet read model

Added `get_my_courier_three_balance_summary(uuid)` to the proposal and a separate display in the courier's existing wallet section:
1. Custody debt, grouped by creditor (Maaref or delivery company).
2. Remittance debt, grouped by creditor.
3. Earnings balance, pending earnings, reserved payout requests, and amount currently available to request for withdrawal.

The read model uses the obligation ledger for the first two balances and the existing earnings/payout ledgers for the third. It does not merge custody or remittance principal into the earnings wallet. The existing payout request behavior remains unchanged.

Regression fixture includes posted earnings, pending bonus, and pending payout; it verifies the balances independently before and after restaurant confirmation. The test also ensures the courier is not treated as a member of the customer's request organization merely because they belong to the delivery company.

Run `52339184669` completed with **success** on commit `97f77b23735bd2dfc917934d8425be85a1192fab`. All payment, three-balance, courier/restaurant UI, lifecycle, checkout, RLS, and concurrency steps passed on disposable PostgreSQL.

- Final three-balance wallet UI rerun `52339247091` completed with **success** on commit `60b68b1b8b0553e1c94d78987d42e4aacfaeeae5`. All 22 isolated validation steps passed, including the courier three-balance wallet static assertions and the restaurant/courier payment flow.


## Delivered settlement source audit — 2026-12-28 (read-only)

The live production objects were rechecked after the owner clarified the delivery-fee split. No DDL or data writes were issued.

### Exact delivered transition and current triggers

- Canonical company-courier status RPC: `public.update_delivery_assignment_status(uuid,text)`.
- It locks the assignment, verifies the authenticated actor is the assigned courier, requires a delivery handoff proof before `delivered`, updates the assignment status and appends a delivery assignment event.
- The `AFTER UPDATE` trigger `delivery_fee_settlement_after_delivered` invokes `private.snapshot_delivery_fee_settlement()`.
- That trigger reads `service_requests.delivery_fee_egp` (falling back to an accepted offer price), selects the active courier compensation contract, snapshots its percentages, inserts `delivery_fee_settlements`, and creates the courier earning as `pending_review`.
- A second trigger on `delivery_fee_settlements`, `delivery_finance_ledger_after_settlement`, inserts company and platform shares into `delivery_finance_ledger`, also as `pending_review`.
- The separate campaign trigger `award_completed_courier_campaigns_trigger` creates eligible campaign awards and a pending bonus. It is not a fixed per-order incentive and must remain a separate award workflow unless an approved campaign award is explicitly included in a settlement transaction.

### Owner-approved delivery-fee calculation

The owner's 2026-12-28 clarification is authoritative for the delivery-fee component and supersedes the earlier ambiguity about an extra administration deduction:

| Component | Share of delivery fee | On a 100 EGP delivery fee |
|---|---:|---:|
| Courier | 85% | 85 EGP |
| Delivery company | 10% | 10 EGP |
| Maaref platform | 5% | 5 EGP |

No additional 15% administration deduction is taken from the courier's 85 EGP. The active contract inspected in production currently has the same 85/10/5 split. Future contract snapshots must still be validated against the approved owner policy before posting.

### Collection and principal source findings

- The food-order parent remains `service_requests.request_type='food_order'`; its delivery child is `request_type='delivery'` with `parent_request_id` referencing the parent.
- The restaurant principal currently has item snapshots in `restaurant_order_items` (`quantity`, `unit_price_egp`, `line_total_egp`), and the payment-confirmation proposal calculates restaurant payable from those rows.
- Production tables named for payment/settlement currently include delivery-fee settlements, temporary courier settlements, bus-driver wallet payments, and subscription payments. The inspected public schema did not expose an authoritative customer cash-collection/payment record for food delivery.
- The handoff proof confirms delivery completion; it does not establish the amount collected from the customer, the payment channel, or the party entitled to the collected principal.
- The creditor for the restaurant principal returned to remittance at delivery must be an immutable per-order snapshot (Maaref platform or the specific delivery company). It cannot be inferred from the courier's current employer.

### Required atomic delivered transaction — not yet implemented

A safe replacement for the split pending-review triggers must, in the same transaction as the server-accepted delivered transition:

1. Lock and validate the delivery assignment, food-order parent, confirmed restaurant payment, and the relevant courier obligation scope.
2. Confirm the restaurant principal amount against the immutable order/payment snapshot.
3. Append a `remittance_debt` movement for the restaurant principal (e.g. +300 EGP) against the exact creditor captured for that order; do not create a second restaurant payable and do not merge this amount into earnings.
4. Require a verified customer-collection record before appending the customer's collected amount. Do not infer 400 EGP from an example or from the delivery proof.
5. Calculate the delivery fee from the existing server-side fee source and snapshot the approved 85/10/5 split; post the courier's 85% to earnings and the company's 10% / platform's 5% to their respective finance ledgers in the same transaction, with no pending-review gap and no second administration deduction.
6. Keep per-unit product charges (2 EGP per unit with the under-1,000 EGP cap of 12 EGP) and the 4 EGP fixed per-order incentive separate from the delivery-fee split. Their authoritative production calculation sources have not yet been identified; do not post either until those sources are verified.
7. Keep four-tier campaign awards in their existing separate admin-approved campaign flow; do not auto-post an unapproved award.
8. Use delivery/order-level idempotency keys and unique constraints so concurrent retries create one settlement only. Any failure must roll back the status transition and every ledger entry together.
9. Preserve the existing delivery proof checks, customer privacy gate, courier group membership, supervisor assignment, and administration-defined shift start area/time.
10. Define compensating reversal entries for post-delivery cancellation/refund or collection correction; never mutate or delete posted ledger rows.

### Blocking items before SQL implementation

- An authoritative customer collection record and its trusted writer/confirmation flow.
- An immutable per-order creditor designation for restaurant principal and collected customer cash.
- Verified sources for the 2 EGP per-unit fee and 4 EGP fixed per-order incentive.
- A complete isolated regression fixture that runs the real delivered transition and proves atomic rollback, idempotent concurrent retries, creditor allocation, and 85/10/5 reconciliation.

Until those sources exist, the delivered-settlement SQL must remain unimplemented. The restaurant-payment confirmation proposal and its passing isolated tests do not by themselves authorize delivery completion postings.

No production migration, production data write, release-flag change, main merge, or deployment occurred.


## Customer collection verification policy — owner decision (2026-12-28)

The owner selected **both collection-verification methods**, with availability and default controlled by Maaref administration. The platform must not hard-code one method globally.

### Supported methods

1. **Customer delivery-code confirmation**
   - Customer gives/enters the delivery confirmation code through the approved customer flow.
   - Server validates the code against the assigned delivery and records a collection-confirmation event.
   - The courier cannot self-approve this method by entering a customer code on the customer's behalf.
2. **Courier declaration + company supervisor approval**
   - Courier records the amount actually collected, collection method, delivery/order reference, and an idempotency key.
   - This creates a pending collection record only; it does not change remittance debt, earnings, or any financial balance.
   - An authorized supervisor of the courier's delivery company reviews and approves or rejects it. Approval records the approver, organization, timestamp, amount, and any adjustment/reason. Rejection leaves all balances unchanged.

### Administration controls

- Maaref administration configures the allowed method per company (and may apply a narrower scope such as a service/order class where explicitly supported).
- Supported policy values: `customer_code_only`, `courier_then_supervisor_only`, and `both`.
- Administration may select a default method when both are allowed. The default is a user-flow preference, not a bypass of the required evidence.
- A delivery/order snapshots the applicable policy and chosen method when collection verification begins. Later policy edits do not silently rewrite an in-flight order.
- Company supervisors can approve only collections belonging to their own company and only when assigned the relevant approval permission. Platform administrators can configure policy; they do not impersonate customer confirmation.
- Any method not enabled by the order's policy must be rejected server-side, even if a client UI attempts to submit it.

### Atomic settlement gate

The delivered settlement may post customer-collected cash and the corresponding remittance obligation only after the selected method reaches its final verified state:
- `customer_code`: valid customer confirmation recorded; or
- `courier_supervisor`: courier declaration approved by an authorized company supervisor.

Pending, rejected, expired, mismatched-amount, or unverified collection records must block the corresponding collection/remittance posting. Delivery status proof and cash-collection verification remain distinct facts. The transaction must preserve both audit trails and use unique order/delivery idempotency keys.

No production schema or data was changed for this policy; it is a design requirement for the isolated implementation and regression suite.
