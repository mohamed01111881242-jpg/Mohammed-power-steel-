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

## Platform-courier wallet and payout source review

The original creation SQL was recovered from the production migration ledger
(`supabase_migrations.schema_migrations`) and its matching CI bootstrap fixture:
- `20261203232745_free_courier_wallet_and_payouts` creates payout requests and the wallet/payout RPCs.
- `20261203233143_exclude_pending_entries_from_available_wallet_balance` corrects the wallet summary so only approved/paid earnings and deductions affect the withdrawable balance.
- `20261203233231_serialize_free_courier_payout_requests` locks the approved courier profile row before checking and reserving payout balance, serializing requests for the same courier.
The latter two migrations are present in the live production migration ledger and their definitions match the live function behavior. All four SQL files were recovered under `supabase/recovered-migrations/` and compared directly with the live migration ledger statements; the SQL text matches after trimming trailing whitespace. The archive README explicitly prohibits replaying these files.

Live production schema was inspected read-only on 2026-12-27:
- `platform_courier_wallet_ledger` columns: id, courier_user_id, optional delivery_request_id, entry_type, amount_egp, status, description, created_at. Allowed entry types are earning/bonus/adjustment/deduction; statuses are pending/approved/paid/reversed.
- `platform_courier_payout_requests` columns: id, courier_user_id, amount_egp, note, status, reviewed_by, reviewed_at, review_note, paid_at, created_at. Statuses are pending/approved/rejected/paid.
- The wallet has only its primary-key index; the payout table has its primary key and status/created index. Neither table has a business idempotency key, payout-to-ledger foreign key, or reversal reference.
- Both tables have RLS enabled and self-only SELECT policies for authenticated users. The read RPCs are SECURITY INVOKER with column-limited SELECT grants. Audit triggers record insert/update/delete events on both tables.
- No trigger automatically creates a wallet earning from `platform_delivery_assignments.status='delivered'`; the reviewed wallet writer is the manual finance/admin RPC.

Current production function behavior, verified from `pg_get_functiondef`:
- `get_my_platform_courier_wallet_summary` includes only approved/paid earnings and deductions in posted credit/debit. Pending rows are reported separately and are excluded from available balance.
- `request_platform_courier_payout` locks the approved `platform_courier_profiles` row `FOR UPDATE`, then rechecks available balance and inserts the payout request. This serializes requests per courier and fixes the race in the initial creation migration.
- `admin_review_platform_courier_payout` locks the payout-request row and enforces pending → approved/rejected and approved → paid. It updates payout status and sends a notification, but does not append a linked payout/debit event to `platform_courier_wallet_ledger`.
- `admin_post_platform_courier_wallet_entry` requires `finance.manage` and can add earning/bonus/adjustment/deduction rows, but the table does not capture an idempotency key or reversal reference. It is a manual adjustment path, not a safe automatic delivery-completion writer.
- The existing read hardening must remain intact: SECURITY INVOKER, self-only RLS, and column-limited SELECT grants.

## Live delivery-completion writer comparison

Read-only inspection of current production function definitions and triggers confirms two different completion paths:

- **Delivery-company courier:** `private.snapshot_delivery_fee_settlement` runs after the company assignment changes to `delivered`. It reads the active company/courier compensation contract, snapshots the percentages and amounts into `delivery_fee_settlements` (unique by delivery request), and inserts the courier earning into `courier_wallet_ledger` using the delivery-scoped idempotency key `delivery-earning:<request_id>`. The finance-ledger trigger creates separate company/platform entries. This is the existing 85/10/5 path and must remain untouched for legacy companies.
- **Maaref platform/free courier:** the current `update_platform_delivery_status` verifies the delivery handoff proof, changes the assignment to `delivered`, marks the service request completed, and sends the customer notification. It does not create an earning, a platform-share entry, or a remittance entry. The only reviewed writer for `platform_courier_wallet_ledger` is the manual finance/admin adjustment RPC. No completion trigger is attached to `platform_delivery_assignments`; the live table has only its operating-zone guard trigger.

Therefore, the platform-courier automatic earning path is a real missing integration, not an existing trigger to reuse. Its implementation must be additive and idempotent, and must not reuse the company settlement trigger or silently change company compensation contracts.

Remaining accounting gaps:
1. Payout requests are serialized and balance-checked, but a completed payout is represented only by the payout-request status/amount. There is no linked immutable payout event in the wallet ledger for a unified, auditable cash-disbursement history.
2. The platform wallet lacks delivery-level idempotency and reversal linkage. A future automated delivery writer cannot rely on table constraints alone for exactly-once posting.
3. The manual finance adjustment RPC has no delivery reference/idempotency parameter; do not repurpose it for automated settlement.
4. The platform courier UI displays approved/paid earnings, pending movements, and payout history; the reviewed admin UI can approve/reject/mark paid and manually add an earning. Neither reviewed UI path provides a separate Maaref remittance account for cash collections, partial remittances, or outstanding courier-to-Maaref liabilities.

No correction was applied to the live functions or tables. This is a read-only audit. Any future fix must be additive, preserve current access controls, and be verified in an isolated database.

## Blocking gaps before a financial migration

- The platform-courier source and two follow-up fixes are now recovered under `supabase/recovered-migrations/`, with SQL text verified against the live production migration ledger. They remain archival only and must not be replayed.
- The full delivery completion trigger chain and the exact point at which food COD collection values become trusted server-side snapshots must be traced.
- The existing company lane's 85/10/5 model must remain the default, unchanged commercial behavior. The 100%-gross / 15%-Maaref / 85%-courier model must be implemented as an optional, company-requested, admin-approved add-on, with no automatic migration or historical recalculation. The current compensation-contract RPC is not an acceptable add-on activation path because company managers can create a new split without the add-on approval workflow.
- No company-side add-on request UI/table or Maaref admin approval/activation workflow has yet been identified in the inspected migrations. This is a missing additive workflow, not permission to alter the existing contract RPC.
- The exact eligible product-unit definition for the EGP 2 surcharge and the >= EGP 1,000 boundary remain unresolved.
- The production catalog and migration ledger were inspected read-only. No isolated PostgreSQL replay/test evidence was produced during this audit.

## Required next actions

1. Design and test an additive platform-courier completion writer that records the delivery entitlement exactly once while leaving the current payout flow intact until its linked payout-ledger design is approved.
2. Trace delivery completion, restaurant COD snapshots, and company/platform settlement triggers end-to-end.
3. Preserve the existing 85/10/5 company contract and settlement flow as-is. Design a separate optional add-on activation workflow: company request → admin review/decision → effective-dated activation for future eligible deliveries only. Do not rewrite historical settlements.
4. Build only additive, append-only remittance entries with idempotency, linked reversals, partial remittances, and courier-scoped reads.
5. Resolve the open policy boundaries before encoding surcharge eligibility or partner pay.
6. Run migration replay and role/concurrency/regression tests in an isolated PostgreSQL environment only.

## Safety

No SQL migration was authored or executed. No production database was queried for writes or modified. No pull request was merged and no live pricing or wallet behavior was activated.
