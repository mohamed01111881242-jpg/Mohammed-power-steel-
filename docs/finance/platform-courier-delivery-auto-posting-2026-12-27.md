# Automatic platform-courier financial posting — 2026-12-27

## User-approved rule

When the server accepts the platform courier assignment transition to `delivered`, financial posting starts automatically in the same PostgreSQL transaction. It must not depend on a finance operator manually entering the courier earning.

## Implemented in this proposal

`supabase/proposals/platform-courier-delivery-auto-posting-proposal.sql` drafts an additive trigger limited to `platform_delivery_assignments`:

- Captures one financial posting per assignment.
- Uses the immutable route quote snapshot on the assignment.
- Calculates Maaref's 15% share in integer piasters.
- Calculates courier earning as the exact remainder (85%), avoiding independent-rounding drift.
- Inserts the courier earning and EGP 4 completion bonus into `platform_courier_wallet_ledger` as approved entries.
- Uses assignment-scoped idempotency keys and a unique posting row to prevent duplicate credits on retries.
- Runs in the same database transaction as the delivered status update: a wallet write failure rolls back the delivered transition.
- Records a blocked financial case if the immutable quote is missing/invalid, without fabricating an amount.
- Does not touch `delivery_courier_assignments` or the existing company-courier 85/10/5 settlement path.

## Important distinction: remittance debt

The atomic v3 checkout proposal now creates an immutable `restaurant_order_payment_snapshots` row from server-validated menu items and the consumed route quote. Current checkout payment is explicitly cash on delivery; online is a reserved schema value for a future verified payment integration. The browser's total is display-only.

At the same `delivered` transition, the platform-courier trigger creates an immutable expected-remittance snapshot. For COD it records 15% of the quoted delivery fee plus the approved 2 EGP/unit product fee (capped at 12 EGP only when food subtotal is below 1,000 EGP). It appears in the courier wallet as **expected remittance pending cash confirmation**, not as proof of actual cash received. Future online-paid orders are marked not applicable and create no courier cash debt. Missing payment snapshots are explicitly flagged for review rather than guessed.

The remaining next step is the actual cash-confirmation flow at delivery, including a courier-entered amount, server-side component allocation, reconciliation against the expected snapshot, and posting verified remittance obligations/receipts. Until that exists, the amount is an expected collection balance, not a verified cash debt.

The courier wallet now shows separate earned balance and expected remittance pending cash confirmation. A later phase must add confirmed collection and verified remittance less receipts; those must never be merged with courier earnings.

Do not combine these values or deduct the 15% twice from courier earnings.

## Validation and release gate

- Proposal only; not a migration and not applied to either Supabase project.
- Static source contract tests cover the atomic COD snapshot, fee calculation, delivery-triggered expected remittance, and courier wallet read path.
- PostgreSQL syntax/integration test remains required in a disposable database.
- Existing completion snapshot, COD/remittance RPC, and atomic checkout proposals still require integrated isolated testing.
- Keep PR #72 Draft. No production writes, no deployment, no financial activation.
