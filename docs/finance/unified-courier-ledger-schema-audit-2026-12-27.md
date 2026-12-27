# Unified courier ledger — schema audit findings

Date: 2026-12-27
Branch: feature/unified-courier-ledger-design-2026-12-27
Status: read-only repository audit; implementation blocked pending source-of-truth inspection and isolated database harness.

## Confirmed existing structures

1. `courier_wallet_ledger` and `courier_payout_requests` are created in `20261201240000_courier_leave_wallet_incentives.sql`.
   - Company courier ledger is scoped by organization and courier.
   - It has `idempotency_key` unique per organization, `reversal_of`, and review states.
   - Payout requests are separate records; review creates a wallet payout entry.
   - Direct authenticated table writes are revoked; access is through RPCs.

2. `courier_compensation_contracts` and `delivery_fee_settlements` are created in `20261201250000_courier_hours_compensation_settlement.sql`.
   - Company courier settlement requires an active compensation contract.
   - The existing company model is an approved, working commercial model: 85% courier / 10% company / 5% Maaref platform.
   - Preserve it unchanged for companies using or leasing the existing delivery system.
   - Its delivery completion trigger calculates the courier wallet earning using the active contract's courier percentage.
   - The newly approved 100%-gross basis / 15% Maaref / 85% courier model is NOT a replacement. It is a separate optional add-on that a company may request later and that only Maaref administration can review and activate. Keep model selection and activation explicit, auditable, and effective-dated. Never silently migrate existing companies or rewrite historical settlements.
   - The settlement row snapshots the percentage amounts and contract ID for the delivery, and is unique by delivery request. The completion trigger reads the active contract when the assignment becomes delivered, inserts the settlement, and creates the company-courier earning entry idempotently.
   - Important implementation constraint: the existing `create_courier_compensation_contract` RPC lets an organization owner/admin/manager end the prior active contract and create another split (with the platform percentage restricted unless the caller is a platform admin). Do not implement the optional add-on by having a company manager change these existing contract percentages. That would bypass the required Maaref approval and could alter the legacy operating path.

3. `delivery_finance_ledger` is created in `20261201270000_delivery_finance_ledger_review.sql`.
   - It records delivery-company and platform entries separately.
   - A trigger creates entries after a settlement insert, with a unique key per delivery and party type.
   - Company review updates settlement, company ledger, and courier earning status; platform review is a separate platform-admin action.
   - This is a review ledger, not yet the complete courier remittance ledger requested.

4. `get_my_courier_earnings_by_order` in `20261206033000_courier_per_order_earnings.sql` reads two separate systems:
   - Company courier: `courier_wallet_ledger`, where posted positive values are earnings and negative values are deductions.
   - Maaref independent courier: `platform_courier_wallet_ledger`, where approved/paid earning, bonus, adjustment, and deduction types are interpreted separately.
   - It currently returns per-order earned, deductions, net, and pending; it does not implement the new separate Maaref remittance balance.

5. Existing courier self-read hardening migrations make platform courier profile, payout, and wallet reads invoker-scoped and column-limited. Preserve these restrictions in any unified read layer.

6. PR #71's partner assignment proposal stores partner assignment/events, but no approved partner compensation policy exists. Do not create partner earnings or subtract them from the primary courier without a separately approved snapshot policy.

## Blocking gaps before a financial migration

- The creation migration and all write/review RPCs for `platform_courier_wallet_ledger` and `platform_courier_payout_requests` have not yet been positively identified from the reviewed migration set. Existing read migrations reference these tables, but that is not enough to safely extend them.
- The full delivery completion trigger chain and the exact point at which food COD collection values become trusted server-side snapshots must be traced.
- The existing company lane's 85/10/5 model must remain the default, unchanged commercial behavior. The 100%-gross / 15%-Maaref / 85%-courier model must be implemented as an optional, company-requested, admin-approved add-on, with no automatic migration or historical recalculation. The current compensation-contract RPC is not an acceptable add-on activation path because company managers can create a new split without the add-on approval workflow.
- No company-side add-on request UI/table or Maaref admin approval/activation workflow has yet been identified in the inspected migrations. This is a missing additive workflow, not permission to alter the existing contract RPC.
- The exact eligible product-unit definition for the EGP 2 surcharge and the >= EGP 1,000 boundary remain unresolved.
- No isolated PostgreSQL replay/test evidence was produced during this audit.

## Required next actions

1. Locate the original platform courier wallet/payout creation migrations and every mutation RPC; inspect their complete SQL and callers.
2. Trace delivery completion, restaurant COD snapshots, and company/platform settlement triggers end-to-end.
3. Preserve the existing 85/10/5 company contract and settlement flow as-is. Design a separate optional add-on activation workflow: company request → admin review/decision → effective-dated activation for future eligible deliveries only. Do not rewrite historical settlements.
4. Build only additive, append-only remittance entries with idempotency, linked reversals, partial remittances, and courier-scoped reads.
5. Resolve the open policy boundaries before encoding surcharge eligibility or partner pay.
6. Run migration replay and role/concurrency/regression tests in an isolated PostgreSQL environment only.

## Safety

No SQL migration was authored or executed. No production database was queried for writes or modified. No pull request was merged and no live pricing or wallet behavior was activated.
