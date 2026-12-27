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

## Required RPC contracts before activation
- `record_platform_courier_collection`: callable only by the assigned courier for their own delivery or by an authorized finance operator; verifies assignment/request/courier linkage, payment method, delivered state, amount bounds, and idempotency.
- `verify_platform_courier_collection`: finance-only; transitions pending to verified or disputed; never edits a verified event.
- `assess_platform_courier_remittance`: finance-only transactional operation; derives amounts from immutable delivery quote and persisted food-order item rows; creates unique obligations only for verified courier cash.
- `post_platform_courier_remittance_receipt`: finance-only; supports partial allocation, rejects amounts above outstanding, and emits a numbered receipt.
- `reverse_platform_courier_remittance_event`: finance-only; creates linked reversal events with reason and audit actor.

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
- Static source test: `supabase/tests/platform-courier-cash-remittance-static.test.mjs`.
- The SQL fixture is prepared for a disposable restored database, but remains unexecuted. Static source checks have not yet been run through the repository test runner. Do not claim the database tests passed.
