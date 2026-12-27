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

The repository's current checkout and inspected production schema do not capture an authoritative payment method, COD amount, or actual courier cash collected. The checkout currently has no payment-method selection and the atomic food-order release is fail-closed.

Therefore this proposal automatically posts the courier entitlement (85% plus EGP 4) at delivery, but it deliberately does **not** invent a courier-to-Maaref cash debt. The 15% share and EGP 2/unit product fee become remittance obligations only when the system can prove that the courier actually collected those components in cash. The next required implementation is an immutable payment/COD snapshot created by the server-side atomic checkout, then an expected-vs-actual cash collection reconciliation. Online-paid orders must never create courier cash debt.

The courier wallet UI should eventually show three separate values:
1. Earned and approved amount (including the EGP 4 completion bonus).
2. Expected cash collection pending confirmation (if COD).
3. Verified remittance due to Maaref, less receipts already posted.

Do not combine these values or deduct the 15% twice from courier earnings.

## Validation and release gate

- Proposal only; not a migration and not applied to either Supabase project.
- Static source contract test added at `supabase/tests/platform-courier-delivery-auto-posting-static.test.mjs`.
- PostgreSQL syntax/integration test remains required in a disposable database.
- Existing completion snapshot, COD/remittance RPC, and atomic checkout proposals still require integrated isolated testing.
- Keep PR #72 Draft. No production writes, no deployment, no financial activation.
