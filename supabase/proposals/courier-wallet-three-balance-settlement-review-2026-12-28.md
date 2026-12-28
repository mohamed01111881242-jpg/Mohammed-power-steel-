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
