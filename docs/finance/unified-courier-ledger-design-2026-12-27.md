# Unified courier settlement ledger — approved design

Date: 2026-12-27
Status: approved design / implementation pending isolated schema and regression tests
Scope: primary courier, partner courier, delivery-company courier, and Maaref platform courier.
Safety: proposal branch only. No production database writes, no migration execution, no live pricing activation.

## Approved business rules

### Commercial model compatibility and optional add-on

1. The existing company model remains the default and must continue unchanged for every company using or leasing the current Maaref delivery system: 85% courier / 10% delivery company / 5% Maaref.
2. The 15% Maaref / 85% courier model is a separate optional add-on, not a replacement, migration, or automatic change to the existing company model.
3. A company may request the add-on from its company dashboard. Only Maaref administration may approve, reject, activate, suspend, or set its effective date. A company must never activate it for itself.
4. The add-on is inactive by default. Companies that do not request it, or whose request is not approved and activated, remain on the existing 85/10/5 model.
5. Model selection is recorded as an immutable/effective-dated policy snapshot for each eligible delivery settlement. Activating or suspending the add-on affects future eligible deliveries only; it must never recalculate or rewrite historical contracts, settlements, wallet entries, or remittances.
6. Preserve both models through additive schema changes and regression tests. Do not overwrite the existing contract percentages or change the current completion trigger behavior for legacy companies.

### Maaref's own platform/free couriers — automatic policy

7. A courier directly approved and dispatched by Maaref is automatically on the Maaref platform-courier model; no company add-on request is involved.
8. The courier's gross delivery entitlement is the full delivery fee before the Maaref share. Maaref receives 15% of gross; the courier earns the remaining 85%.
9. Add EGP 4 after each successfully completed delivery. It is not earned for cancelled, failed, reversed, or duplicate completion events.
10. For restaurant food orders in this Maaref platform-courier lane, the customer pays EGP 2 per product unit. If persisted product subtotal is below EGP 1,000, cap the fee at EGP 12 per order; if subtotal is EGP 1,000 or more (including exactly EGP 1,000), there is no cap. Delivery distance, delivery fees, and separately charged service fees are not units. The courier owes this collection to Maaref only when the courier actually collects it.

### Company deliveries — optional add-on only

11. A company remains on its existing 85% courier / 10% company / 5% Maaref model unless it requests the separate add-on and Maaref administration approves and activates it.
12. For a company delivery covered by an activated add-on, use an effective-dated policy snapshot for the approved 15% Maaref / 85% courier split. Do not assume the EGP 4 incentive or product-unit fee applies to that company unless the approved add-on policy explicitly includes it.
13. The add-on must never alter the legacy contract or historical settlements; only future eligible deliveries use the approved snapshot.
14. The courier app exposes only that courier's net earnings, incentive, remittance due, remittance paid, and remittance balance. It must not expose Maaref revenue, the 15% amount/rate, company margin, or another courier's information.
15. The internal finance/admin view may show the full gross, applicable platform share, net courier entitlement, customer collections, remittance liabilities, selected model, and settlement status.
16. Keep the courier earnings subledger separate from the Maaref remittance subledger. A single delivery may create both sets of entries, but never collapse them into one balance or deduct the same amount twice.
17. All financial entries are immutable append-only events. Corrections use linked reversal/adjustment entries; no destructive edits or deletion of posted entries.

## Illustrative arithmetic

For a 20 km road route at EGP 7/km:
- Customer delivery charge / gross courier entitlement: EGP 140.
- Maaref share: EGP 21 (15% × 140).
- Courier net delivery earning: EGP 119.
- Completion incentive: EGP 4.
- Courier net entitlement after completion: EGP 123.
- EGP 21 is a remittance liability/credit due to Maaref, not an additional deduction from EGP 123.
- Any product-unit surcharge collected in cash is separately recorded as Maaref remittance due, not courier earnings.

## Existing schema discovered — reuse before extending

The branch already contains:
- `courier_wallet_ledger` and `courier_payout_requests` for delivery-company couriers.
- `delivery_fee_settlements` with gross delivery fee and courier/company/platform split.
- `delivery_finance_ledger` with delivery-company and platform finance entries.
- `platform_courier_wallet_ledger` and `platform_courier_payout_requests` referenced by existing read RPCs and per-order earnings RPC.
- `delivery_company_ledger` for dispatch-related company ledger events.
- `delivery_route_details` / `delivery_pricing_rules` for route and per-kilometre quote foundations.

These are distinct historical systems. Do not create a parallel wallet or blindly backfill. The original platform-courier dispatch/wallet/payout migrations and both corrective payout safeguards are confirmed in the live production migration ledger and have been restored under `supabase/recovered-migrations/` as an archival-only source set. The archive README prohibits replaying them. The corrections are active in production: pending earnings are excluded from available balance, and payout requests lock the approved courier profile row before checking/reserving funds. Remaining gaps: paid payouts have no linked wallet-ledger disbursement event; the wallet has no delivery idempotency key or reversal reference; and there is no separate courier-to-Maaref remittance ledger. Preserve the current SECURITY INVOKER, self-only RLS, and column-limited read model.

The live company-courier completion trigger snapshots the active compensation contract and posts an idempotent company-courier earning. The Maaref platform/free-courier lane is separate: `submit_delivery_handoff_proof` writes the proof and changes the platform assignment to `delivered`, while `update_platform_delivery_status` also supports a proof-gated delivered transition. Neither path posts a wallet earning, platform share, or remittance entry. Any completion hook must listen to the assignment's delivered transition so it catches the actual handoff-proof path, and must not replace either existing RPC or alter the legacy company-courier trigger.

The global parcel price is stored in `delivery_route_quotes` with `organization_id IS NULL`; `service_requests.delivery_fee_egp` is not populated by the reviewed quote writer. The current platform assignment has no quote snapshot columns, so reading the current quote only at delivery completion would be vulnerable to quote replacement/deletion after assignment. The safe prerequisite is to snapshot the global quote (ID, fee, road distance, pricing rule, created/expiry times, and validity at assignment time) when the platform assignment is first inserted, then preserve that snapshot as immutable.

A draft proposal now exists at `supabase/proposals/platform-courier-completion-snapshot-proposal.sql`. It adds an immutable completion fact when assignment status first becomes `delivered`, with idempotency on assignment/request. Missing or already-expired quotes are flagged for finance review. This proposal deliberately does **not** write to `platform_courier_wallet_ledger`, create the 15% share, add the EGP 4 incentive, or create remittance entries. The platform-courier policy is now confirmed; isolated regression tests and a verified payment/collection source remain required before financial posting.

## Required unified accounting model

For each completed delivery, use one immutable, idempotent settlement identity and post balanced, separately typed events:

A. Courier entitlement ledger:
- gross_delivery_earning (gross 100% basis)
- maaref_share_deduction (15%)
- courier_net_delivery_earning (net 85%, derived exactly once)
- completion_incentive (+EGP 4)
- partner_courier_entitlement (only if a partner was assigned and accepted; separately calculated under an approved partner split policy)
- payout / payout reversal / correction

B. Maaref remittance ledger:
- platform_share_collected_due (15% share collected by courier from COD customer)
- product_unit_surcharge_due (EGP 2/unit; cap EGP 12 only when persisted product subtotal is below EGP 1,000; no cap at/above EGP 1,000)
- other explicitly approved customer collections due to Maaref
- remittance payment / partial remittance / remittance reversal / correction

Do not assume the 15% is a second deduction from the courier after the net is calculated. The 15% must be reflected once in the earnings subledger and once as the corresponding liability/collection in the remittance subledger, with linked references and no duplicate balance impact.

## Partner courier rules

- Primary courier remains accountable for the delivery unless a separate approved reassignment event transfers responsibility.
- Partner courier entitlement is a separate earning, not an automatic deduction from the primary courier.
- Do not invent a partner percentage or split. Require an explicit policy snapshot for each partner assignment before posting partner earnings.
- Support may initiate/coordinate a partner assignment but cannot edit balances, approve payouts, or waive remittances.

## Required invariants and tests

1. 20 km × EGP 7 = EGP 140; Maaref share = EGP 21; net delivery earning = EGP 119; completed-order incentive = EGP 4; courier net = EGP 123.
2. Repeated delivery-completed trigger / retry creates exactly one earning, one platform share, one incentive, and one remittance liability per relevant collection type.
3. A cancelled/failed/uncompleted delivery creates no completion incentive and no posted earning.
4. Reversal creates linked inverse entries and preserves the original audit record.
5. Food-order surcharge is EGP 2 × product units; cap at EGP 12 only below EGP 1,000 product subtotal; no cap at/above EGP 1,000.
6. Surcharge does not count delivery distance, add-on line items, or fees as product units unless an explicit product-unit definition says otherwise.
7. Test subtotal below EGP 1,000, exactly EGP 1,000, and above EGP 1,000; the exact-boundary eligibility must be encoded explicitly.
8. Test 0, 1, 2, 6, and 10 product units; cap applies at EGP 12.
9. Test cash-on-delivery collection, partial remittance, full remittance, duplicate remittance attempt, and remittance reversal.
10. Test primary courier only, company courier, platform courier, primary + accepted partner, rejected partner, and partner timeout.
11. Courier-scoped reads return only that courier's net earning and own remittance balance. They never expose Maaref gross revenue, 15% rate/share, company margin, or another courier's data.
12. Company manager, support agent, platform finance admin, and courier roles are tested against explicit allow/deny matrices.
13. Concurrent completion, payout, and remittance operations are serialized/locked to prevent double posting or overspending.
14. No direct authenticated/anon table writes; all mutations go through narrowly scoped, audited RPCs.
15. Existing courier wallet, payout, finance overview, dispatch, and restaurant checkout tests remain green.
16. Pending platform-courier earnings are excluded from withdrawable balance until approved; two concurrent payout requests cannot reserve the same balance.
17. Each paid payout is represented by a linked, idempotent payout ledger event; payout reversal/failed transfer uses a linked reversal rather than editing the original event.
18. Existing platform-courier reads retain SECURITY INVOKER, self-only RLS, and column-limited grants; courier users cannot write wallet/payout tables directly.

## Open policy details to resolve before financial migration

- Partner courier compensation split/bonus: not approved yet.
- Product-unit surcharge is approved for restaurant food orders: EGP 2/unit, capped at EGP 12 only below EGP 1,000 product subtotal; no cap at/above EGP 1,000. Non-product parcel deliveries have no product-unit surcharge.
- Remittance settlement timing and channels (daily cutoff, cash office, bank/wallet) need a product/operations policy.
- Company-employed courier payout path must remain compatible with company payroll/settlement and not be double-counted with platform payouts.

## Implementation gate

Do not author or apply the financial migration until the existing platform-courier ledger creation and write RPCs, the delivery completion trigger chain, partner-assignment events, and isolated PostgreSQL test harness are all inspected. Run all migration and regression tests against an isolated database only. Keep production read-only.
