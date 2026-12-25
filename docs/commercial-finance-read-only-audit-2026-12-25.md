# Commercial Finance Read-Only Audit — 2026-12-25

## Scope and safety
- Reviewed the owner finance UI on `reconcile/main-dev-safety-2026-12-24` and the live Supabase function definitions/catalog using read-only queries.
- No SQL writes, migrations, production configuration changes, deployments, or merges were performed.
- This is a source/schema review, not a financial reconciliation or browser acceptance test.

## Confirmed safeguards
1. **Invoice issuance** (`public.commercial_owner_issue_invoice_for_period`)
   - Requires `private.is_platform_admin()`.
   - Locks the license row `FOR UPDATE`, validates tenant/license reseller attribution, positive amount and valid billing period.
   - Rejects an existing non-void invoice for the same license and period.
   - Inserts the invoice and its `invoice_issued` ledger event in one function transaction.
   - Database unique index `commercial_invoice_license_period_unique` independently enforces one non-void invoice per license/period.
2. **Central/direct payment confirmation** (`public.commercial_owner_confirm_central_payment`)
   - Requires platform-admin authorization, locks the invoice, rejects void invoices and reseller-collected invoices, requires a positive amount, and prevents confirmed central payments exceeding invoice amount.
   - Inserts the ledger event and updates invoice status in one transaction.
3. **Reseller collection reports** (`public.commercial_reseller_report_collection`)
   - Locks the invoice, checks reseller ownership and reseller collection mode, rejects void invoices, and caps reported + pending + verified amounts at invoice amount.
4. **Reseller remittance reports** (`public.commercial_reseller_report_remittance`)
   - Locks the invoice, checks reseller ownership and reseller collection mode, and caps pending + confirmed remittances at Maaref's due amount.
5. **Access**
   - Reviewed finance owner RPCs are SECURITY DEFINER with empty search_path and explicitly require `private.is_platform_admin()`.
   - The inspected finance RPCs deny EXECUTE to `anon`; EXECUTE is granted to `authenticated`, with authorization enforced inside each function.
6. **Ledger and constraints**
   - Financial ledger is append-oriented in the reviewed owner UI (read-only display).
   - Invoice constraints enforce positive amount, commission not above amount, Maaref due = amount - commission, supported status/currency, and valid billing-period pairs.
   - Collection and settlement tables constrain positive amounts and allowed workflow states.

## Findings requiring correction before commercial financial sign-off
### F-01 — Remittance report can be opened against a void invoice
- `public.commercial_reseller_report_remittance` checks reseller attribution and collection mode but does not reject `v_invoice.status = 'void'`.
- The owner review function `public.commercial_owner_review_remittance` locks the invoice but also does not reject a void invoice before confirming the settlement.
- Recommended correction: reject void invoices at both report creation and owner review; preserve the existing row locks and amount caps. Add regression tests for both paths.
- Severity: High for workflow integrity; no evidence in this review that this path has been exploited.

### F-02 — Owner UI success messaging depends on RPC completion only
- Finance forms display success after their RPC returns without a follow-up read of the specific affected record. The subsequent dashboard reload is helpful, but the UI does not verify that the returned state matches the intended invoice/payment/report transition.
- Recommended correction: after each mutation, refresh the finance dashboard and confirm the target record's resulting status/ledger event before showing definitive success; otherwise show “saved, refresh verification pending”.
- Severity: Medium; primarily user feedback/operational assurance.

### F-03 — Reseller remittance and tenant collection are distinct financial events
- The UI lists customer collection reports and reseller remittances separately. Keep this separation; do not infer that a verified customer collection means Maaref has received the reseller remittance.
- No design change recommended beyond explicit labels and reconciliation visibility.

## Not changed
- No live functions, policies, tables, indexes, or data were modified.
- No migration was authored or applied.
- Food checkout remains fail-closed; this finance audit does not change that gate.
- Main remains untouched; no production deployment or custom-domain activation occurred.

## Next safe engineering step
Prepare an isolated, schema-grounded patch proposal and regression tests for F-01. Do not apply it to production until the owner explicitly authorizes a reviewed migration and a safe deployment window.
