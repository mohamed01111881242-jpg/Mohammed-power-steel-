# Owner audit correction runtime report — 2026-12-21

## Scope and safety

- Branch: `feature/maaref-commercial-platform` only.
- Test environment: disposable local Supabase started and stopped inside GitHub Actions.
- Synthetic users and fixture records only.
- No production project, production data, production grants/RLS, or `main` branch changes.
- This report does not authorize enabling owner CRUD in the public preview.

## Corrections applied

Migration: `supabase/migrations/20261221140000_commercial_owner_audit_corrections.sql`

1. Removed the duplicate `commercial_tenant_licenses_audit` trigger, retaining the original license audit trigger.
2. Removed the generic owner-access-policy trigger. The owner policy RPC's explicit `owner_access_policy_changed` event remains the single audit event for that operation.
3. Added financial audit triggers for `invoices`, `collection_reports`, and `settlement_records`.
4. Finance audit metadata stores before/after row snapshots while excluding payment references and free-text report/review notes.
5. Existing `reseller_financial_terms_history` remains the immutable history mechanism for financial terms.

## Runtime evidence

GitHub Actions run: `50803205747` — **success**.

Verified in the disposable local database:

- All five owner read RPCs: anonymous denied, non-owner denied with SQLSTATE 42501, synthetic platform owner permitted.
- One remaining generic audit trigger for `tenant_licenses`; duplicate access-policy generic trigger absent.
- `audit_log` and `financial_ledger` reject UPDATE and DELETE.
- One license insert produces exactly one audit event.
- Invoice, collection-report, and settlement insert/update operations produce before/after audit metadata.
- Financial-terms insert/update creates immutable history entries.
- Anonymous and non-owner attempts to change an owner access policy are rejected; owner succeeds and creates exactly one explicit audit event.
- All test data is synthetic and the local database was stopped after tests.


## Browser integration evidence

GitHub Actions run: `50803610645` — **success**.

Using Chromium against the disposable local Supabase stack:

- The actual `commercial-owner-command-center-preview.html` loaded all five owner read panels successfully.
- The owner identity could read all five panels.
- The non-owner identity was denied by the live local PostgREST RPC with SQLSTATE 42501.
- The local Supabase stack was stopped after the browser run.


## Owner mutation permission matrix

GitHub Actions run: `50803781192` — **success**.

- Tested 15 owner mutation RPCs.
- Anonymous and non-owner identities were denied for every RPC.
- The non-owner denials used SQLSTATE 42501 where the RPC was callable; inaccessible overloads remained inaccessible.
- The audit-log count did not change during rejected permission probes.
- The disposable database was stopped after the matrix.


## Full isolated owner mutation lifecycle

GitHub Actions run: `50804957708` — **success**.

The previously failing success-flow test was corrected to follow the platform's explicit delegation rules. The synthetic reseller receives `reseller.create_companies` before delegated company creation and `reseller.report_collections` before collection/remittance submissions.

The full disposable-local flow passed:
- Product lifecycle change and plan creation.
- Direct and reseller tenant/license creation.
- Reseller activation, explicit permission delegation, collection-mode changes, product grant and soft revocation.
- Financial terms and history.
- Billing-period invoice issuance, duplicate-period rejection, central payment confirmation, reseller collection report/review, and remittance report/confirmation.
- The legacy invoice RPC remains denied to authenticated callers.
- Persisted state assertions passed, including paid invoices, ledger event count, confirmed settlement, revoked grant and financial-terms history.
- The local Supabase stack was stopped successfully after the test.

The test uses only synthetic identities and records in the disposable local stack. It does not enable production CRUD or change production database settings.


## Full owner dashboard browser write integration

GitHub Actions run: `50806156142` — **success**.

On the actual `commercial-owner-command-center-preview.html` page, Chromium verified:
- All five owner read panels load successfully for the synthetic platform owner.
- The isolated-only workbench changes a product lifecycle through the guarded owner RPC and the change persists in local PostgreSQL.
- The workbench creates a product plan through the guarded owner RPC and the plan persists.
- Each successful mutation creates exactly one expected audit event.
- A non-owner receives SQLSTATE 42501 for both owner read and write operations; the attempted write leaves product lifecycle and plan records unchanged.
- The disposable Supabase stack is stopped after the run.

The write workbench is intentionally gated to an explicitly marked local test runtime and exact localhost API URL. It is not enabled for the public preview or production.

## Remaining release gates

- Extend browser-level owner write controls beyond the two tested product actions to the remaining owner workflows (reseller, tenant, grants, permissions, and finance); test scope boundaries, retries, concurrency, and safe delete/soft-delete semantics. The isolated backend lifecycle test passes these business flows, but not every one is yet exposed in the browser workbench.
- Do not connect the public preview to production. A persistent isolated backend must be deliberately provisioned and approved before any public live data or write operations can be enabled.
- Full migration baseline remains a separate fail-closed blocker; this focused replay is not evidence that the entire repository migration history is ready.
