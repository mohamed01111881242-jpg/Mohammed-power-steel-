# Marsool partner payable: cash-disbursement boundary and decisions

Date: 2026-12-29
Branch: feat/automatic-egypt-city-boundaries-2026-12-28

## Implemented boundary
- Accepted compensation is snapshotted from an immutable, versioned partner offer.
- Support approval records a positive partner_compensation_payable obligation and its append-only settlement_approved audit event atomically.
- The payable ledger row is linked to the delivery request and partner courier. It deliberately does not reuse the primary courier's dispatch-assignment ID as if that assignment belonged to the partner.
- The support status RPC is read-only and cross-checks the immutable audit event against the payable row.
- Neither approval nor status lookup claims that money was transferred.

## Decisions required before cash disbursement
1. Who owes the partner: Maaref platform, the contracting delivery company, or another explicitly named payer. This must be determined by the contract/assistance terms; never infer it from courier kind.
2. Who sends the money: manual bank/wallet transfer recorded by finance, or a later payment-provider integration. No provider is enabled by this change.
3. Evidence standard: transfer reference, timestamp, payer account identity, recipient identity, amount/currency, and proof document/image location with access controls.
4. Approval separation: whether a second finance approver is required, and which permission can confirm a payment.
5. Reversal/dispute: how failed, reversed, duplicate, or disputed transfers are represented without deleting the original payable or audit events.

## Safe implementation sequence after decisions
- Add a separate append-only payment-evidence table keyed uniquely by provider/reference and payable.
- Add a finance-only RPC that locks the payable, validates payer responsibility and exact amount/currency, writes payment evidence and a payment audit event in one transaction.
- Add idempotent reconciliation and reversal events; never mutate the payable amount to simulate payment.
- Expose only the minimum payment status and proof metadata to authorized support/finance staff.
- Run negative permission, duplicate-reference, mismatched-amount, concurrency, replay, and rollback tests on the disposable local Supabase database.

## Explicitly not done
No bank/wallet transfer, payment gateway, production database write, migration deployment, merge to main, or deployment.
