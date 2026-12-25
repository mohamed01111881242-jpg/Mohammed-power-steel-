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

### F-02 — Owner UI success messaging depended on RPC completion only — PATCHED IN ISOLATED BRANCH
- Finance invoice issuance now refreshes and verifies the returned invoice ID appears in the refreshed invoice list.
- Central payment confirmation compares the invoice's central-payment ledger total before and after the RPC.
- Collection-report and remittance-review actions refresh and verify the expected final status.
- If refresh fails or the expected state is absent, the UI explicitly warns not to retry blindly and directs the operator to inspect the financial ledger.
- Reseller commission terms still cannot be independently verified from the current finance dashboard payload; the UI says so rather than claiming an independently verified result.
- This is a UI assurance improvement, not a substitute for server-side transactional correctness or a browser/role acceptance test.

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


### F-04 — Payment/report RPC retries are not idempotent
- `commercial_owner_confirm_central_payment` stores the supplied payment reference in ledger metadata but does not enforce uniqueness or look up an existing event for that reference.
- `commercial_reseller_report_remittance` creates a new settlement row and ledger event on each accepted call; the inspected schema has no unique key for a client request/payment reference.
- The invoice row lock and amount caps prevent some over-collection races, but they do not make a retried request idempotent. A timeout followed by a retry may create a second valid-looking event if remaining balance permits.
- Recommended server-side correction: introduce a caller-generated idempotency key with a payload hash, persist it under a unique constraint, and return the original result for an identical retry while rejecting key reuse with a different payload. Define retention and uniqueness scope before implementation.
- Severity: High for payment integrity. No duplicate incident was established by this read-only review.


## Follow-up findings — 2026-12-25
- Expanded F-01: `public.commercial_owner_review_collection_report` also verifies a collection report without rejecting a void invoice. The isolated proposal now includes a guarded replacement for this function: verification is blocked on void invoices, while rejection remains possible.
- F-04 confirmed from the live schema: neither `commercial.financial_ledger` nor `commercial.settlement_records` has a dedicated request idempotency key or uniqueness constraint. Central payment confirmation writes the supplied payment reference only into JSON metadata; remittance reporting inserts a fresh settlement record on each accepted call.
- A separate design checkpoint now specifies the actor + operation + idempotency key + canonical payload hash contract and the required sequential/concurrent retry matrix.
- No idempotency migration or live function replacement has been applied. The current public RPC signatures must be migrated carefully; leaving old callable signatures alongside new overloads would permit bypass and may create PostgREST ambiguity.
- The latest static workflow run for the newest documentation/proposal commit was not returned by GitHub at the time of this check; no new CI pass is claimed for that commit.
