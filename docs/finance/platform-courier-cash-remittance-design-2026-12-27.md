# Platform courier cash collection and remittance design — 2026-12-27

## Verified production facts (read-only)
- `service_requests` has `parent_request_id` and `delivery_fee_egp`, but no payment method, COD amount, or cash-collected state.
- `restaurant_order_items` stores persisted `quantity` and `line_total_egp`; quantity is the product-unit source and line totals form the product subtotal.
- `delivery_handoff_details` contains delivery contact/drop-off data only.
- `platform_delivery_assignments` identifies the assigned platform courier and delivery request.
- `platform_courier_wallet_ledger` remains a courier entitlement wallet, not a Maaref remittance ledger.
- The existing company-courier 85/10/5 settlement path must remain untouched.

## Design
1. A collection event records payment method, expected amount, actual courier cash received, verification state, collector, timestamps, evidence reference, and a stable idempotency key.
2. Online payment records must have zero courier cash collected. Unknown or unverified collection never creates remittance due.
3. Only a verified cash collection may produce remittance obligations:
   - 15% Maaref share of the delivery fee (only where cash actually includes the delivery fee);
   - approved restaurant product-unit fee (2 EGP/unit; under EGP 1,000 subtotal cap at EGP 12; at/above EGP 1,000 no cap), only when the courier actually collected it.
4. The product fee is computed from persisted item quantities and persisted line totals, never browser totals.
5. Receipts are independent immutable records. A receipt can be allocated across multiple obligations and an obligation can be paid through multiple partial receipts.
6. The receipt posting RPC must lock the courier's profile row, then lock target obligations in stable ID order, re-check the remaining outstanding balance, reject overpayment, and insert receipt plus allocations in one transaction.
7. Reversals are compensating records linked to the original receipt/assessment. No UPDATE/DELETE of posted financial history. A reversal must not make allocations negative or silently reopen an unrelated obligation.
8. Finance-only RPCs own verification, obligation assessment, receipt posting, dispute resolution, and reversal. Courier read views are scoped to their own totals/receipts; support has no write privileges.

## Proposal RPC implementation (not deployed)
The additional file `supabase/proposals/platform-courier-cash-remittance-rpcs-proposal.sql` now drafts six server-side RPCs:
- `record_platform_courier_collection`: only the assigned courier can record their delivered assignment; it captures total cash and the delivery-fee/product-fee components separately and is idempotent.
- `verify_platform_courier_collection`: finance.manage only; pending can become verified or disputed. Unknown payment cannot be verified as cash.
- `assess_platform_courier_remittance`: finance.manage only; uses the immutable delivery quote snapshot and persisted restaurant item quantity/line totals. Delivery share is 15% of the verified cash delivery-fee component. Product fee is EGP 2/unit, capped at EGP 12 only when product subtotal is below EGP 1,000.
- `post_platform_courier_remittance_receipt`: finance.manage only; locks the courier profile, allocates across obligations in a single transaction, permits partial payments, and rejects over-allocation. Duplicate obligation IDs in one receipt are rejected.
- `reverse_platform_courier_remittance_receipt`: finance.manage only; appends a linked reversal for each receipt allocation, without changing the original receipt/allocation.
- `reverse_platform_courier_remittance_obligation`: finance.manage only; can reverse only unpaid outstanding amount. If amount was already allocated, reverse the receipt first.

The collection record is still an evidence submission, not proof from a payment gateway. It stays pending until finance review. Since production has no authoritative COD/payment-method/cash-collected fields, this proposal does not claim to independently verify the customer's payment or the amount handed over. Finance must reconcile the evidence before verification. Do not activate this flow until checkout/payment capture supplies authoritative server-side payment components.

All six RPCs are `SECURITY DEFINER`, explicitly check the authenticated actor and finance permission where privileged, revoke execution from `PUBLIC`/anon, and grant only the required authenticated role. The courier-facing record function checks `auth.uid()` against the assigned courier and delivered assignment. The SQL must still be reviewed and executed in isolated PostgreSQL before any migration is created.

## Required RPC contracts before activation
- `record_platform_courier_collection`: callable only by the assigned courier for their own delivery or by an authorized finance operator; verifies assignment/request/courier linkage, payment method, delivered state, amount bounds, and idempotency.
- `verify_platform_courier_collection`: finance-only; transitions pending to verified or disputed; never edits a verified event.
- `assess_platform_courier_remittance`: finance-only transactional operation; derives amounts from immutable delivery quote and persisted food-order item rows; creates unique obligations only for verified courier cash.
- `post_platform_courier_remittance_receipt`: finance-only; supports partial allocation, rejects amounts above outstanding, and emits a numbered receipt.
- The implemented proposal functions above are candidates only; signatures and transaction behavior must pass the disposable SQL fixture before migration.

The proposal currently adds the collection, obligation, receipt, allocation, and reversal record shapes only. It includes RLS with direct client grants revoked and append-only guards; the collection event permits only the pending-to-verified/disputed transition. No financial posting RPC is included yet. These signatures are design contracts, not deployed functions.

## Blocking test matrix
- Cash / online / unknown collection states.
- Partial cash collection and zero cash on online-paid orders.
- Idempotent retries and concurrent duplicate collection submissions.
- Duplicate obligation assessment under concurrent retries.
- Partial receipts, multiple obligations per receipt, multiple receipts per obligation.
- Overpayment rejection under concurrency.
- Receipt reversal, obligation reversal, and reversal-of-reversal prohibition.
- Courier self-read only; another courier cannot read the row.
- Support cannot verify, assess, receive, adjust, or reverse.
- Finance permission required for all privileged writes.
- Legacy company settlement trigger regression: 85/10/5 output unchanged.
- Maaref courier entitlement ledger remains separate; 15% is never deducted twice from the 85% courier entitlement.

## Validation status
- Production schema inspection was read-only.
- No production writes or migrations were executed.
- The connected Supabase projects are production projects only; no isolated project was available.
- The current execution container has no `psql`, `postgres`, `initdb`, or Docker executable. Therefore PostgreSQL integration tests could not be run in this environment.
- Proposal SQL: `supabase/proposals/platform-courier-cash-remittance-proposal.sql`.
- Disposable contract fixture: `supabase/tests/platform-courier-cash-remittance-contract.sql`.
- Static source tests: `supabase/tests/platform-courier-cash-remittance-static.test.mjs` and `supabase/tests/platform-courier-cash-remittance-rpcs-static.test.mjs`.
- RPC proposal: `supabase/proposals/platform-courier-cash-remittance-rpcs-proposal.sql`.
- The SQL fixture now checks for all six RPCs and SECURITY DEFINER posture. It is prepared for a disposable restored database, but remains unexecuted. Static source checks have not yet been run through the repository test runner. Do not claim the database tests passed.


## Courier wallet reconciliation dashboard — proposal only
- Added `get_my_platform_courier_remittance_dashboard()` as a courier-scoped read model.
- Separates pending cash evidence, finance-verified cash collected, assessed remittance, net remitted receipts, and remaining verified remittance due.
- Receipt reversals restore the outstanding amount; obligation reversals reduce only the unpaid balance. All figures are derived from append-only collection, obligation, allocation, and reversal records.
- The RPC requires an authenticated user and filters every aggregate to that courier. It does not expose finance notes, other couriers, or the legacy company 85/10/5 settlement.
- Courier wallet UI now shows the five distinct remittance figures alongside the earlier expected COD amount. Missing RPC support is displayed as unavailable, not as zero.
- Added a static contract test and included it in the dedicated GitHub Actions workflow.

## Important limitations
- The delivery proof RPC `submit_delivery_handoff_proof` remains unchanged. Cash evidence submission is still a separate proposal RPC after delivery, not atomic with handoff.
- The courier-entered cash amount is unverified evidence until finance review; it is not automatically treated as a final debt or proof of customer payment.
- The current checkout payment snapshot proposal still requires isolated PostgreSQL validation and review of all callers before any activation.
- No SQL was applied to Supabase, no migration was created, and no production write, merge, or deployment occurred.


## Server-derived courier cash evidence — proposal only
- Added `record_my_platform_courier_collection_from_snapshot`: courier submits only actual cash and its delivery/product-fee components; the expected total and payment method are loaded from the immutable order payment snapshot on the server.
- The RPC locks and verifies that the delivery assignment belongs to the authenticated courier and is already delivered.
- COD collection is capped by the immutable expected customer total and component ceilings. Partial or zero collection can be recorded as pending evidence; excess collection is rejected.
- Online-paid orders accept zero courier cash only. Missing parent order or missing payment snapshot fails closed and routes to manual finance review.
- The wrapper delegates to the existing idempotent collection-event RPC. It does not assess a remittance obligation or create a final debt; finance verification and assessment remain separate.
- This avoids trusting a client-supplied expected total, but does not prove the customer actually paid the courier. Evidence remains pending until finance review.

### Required isolated regression matrix before activation
| Case | Expected behavior |
|---|---|
| COD exact cash | Record pending evidence using server snapshot total |
| COD partial cash | Record actual amount; keep pending, assess only after finance verification |
| COD zero cash | Record zero evidence; no cash remittance assessment |
| COD over expected | Reject |
| Delivery/product component above snapshot | Reject |
| Components greater than actual cash | Reject |
| Duplicate key, identical payload | Return same event |
| Duplicate key, changed payload | Reject |
| Online order, zero courier cash | Record online / no cash due |
| Online order, positive courier cash | Reject |
| Missing parent or payment snapshot | Fail closed; no inferred debt |
| Wrong courier or undelivered assignment | Reject |
| Finance disputed event | No remittance assessment |
| Finance verified event | Eligible for separate assessment |
| Partial remittance receipt | Allocate only up to outstanding obligation |
| Concurrent receipts | Lock obligation/profile and reject over-allocation |
| Receipt reversal | Append reversal rows; restore outstanding amount |
- Static contract coverage was added to GitHub Actions. SQL execution remains pending because no isolated PostgreSQL instance is currently available.


## Courier handoff UI cash capture — proposal branch only
- The delivery-proof dialog now asks for actual total cash collected and the delivery/product-fee components. It explicitly says to enter actual received cash, not the expected amount.
- After `submit_delivery_handoff_proof` succeeds, the UI calls the server-derived collection RPC. This is intentionally sequential rather than claiming atomicity: the handoff remains delivered even if the collection RPC is temporarily unavailable.
- A stable idempotency key is generated for the dialog session and reused on retry. If cash recording fails, the dialog offers retry or continue with delivery already saved; continuing leaves the expected remittance pending and does not fabricate a cash record.
- Once handoff is saved, the proof submit and cancel controls are disabled/hidden to prevent accidental re-submission or cancellation of a completed delivery.
- The evidence is pending finance review. This UI does not itself verify that the customer paid, nor does it create a final remittance debt.
