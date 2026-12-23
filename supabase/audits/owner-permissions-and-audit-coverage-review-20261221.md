# Owner permissions and audit coverage review — 2026-12-21

Branch: `feature/maaref-commercial-platform`  
Review type: static source review of migrations and previously inspected catalog metadata  
Status: findings recorded; write operations remain blocked pending isolated runtime tests.

## Scope and safety

Reviewed the commercial owner access-policy migration, owner control RPCs, reseller operations, catalog controls, financial ledger/settlement migration, support desk migration, and the shared audit trigger definition.

This was a source-only review. No production RPC was invoked, no production rows were read, and no production schema, grants, RLS, or data were changed. No migration was applied. No write button was enabled. Findings below are static observations and must be confirmed with isolated PostgreSQL tests before any write path is exposed.

## 1. Authorization model observed

- The five owner read RPCs are protected by `private.is_platform_admin()`; previous disposable-local runtime tests exercised anonymous denial, authenticated non-owner denial (42501), and owner success.
- The owner mutation RPCs reviewed in the migrations use the same platform-owner guard in their function bodies. This is a static source check, not a fresh runtime authorization test for every mutation.
- The owner access-policy table has RLS enabled and revokes direct table privileges from public/anon/authenticated. Access is intended through narrowly scoped RPCs.
- `private.commercial_scope_access_allowed` defaults missing policy rows to false. The policy setter validates target type, target existence, and an allowlisted capability catalog.
- Reseller APIs scope the reseller record using `auth.uid()`; delegated permissions gate company, grants, finance, collection reporting, and customer pricing.
- Support APIs check case ownership/requester membership or staff scope/capability. Internal notes and assisted access have stronger permission/consent checks.

## 2. Audit coverage confirmed in source

### Generic append-only audit log

`commercial.capture_audit_event()` writes an audit_log row containing actor, table, entity ID, and operation label. The shared migration attaches it to:
- products
- product_plans
- resellers
- reseller_product_grants
- business_tenants
- tenant_licenses
- plan_entitlements
- license_entitlements

The audit_log itself has a before-update/delete trigger that rejects mutation.

### Access policies

`owner_access_policies` has a generic capture-audit trigger. The owner policy setter also explicitly inserts an `owner_access_policy_changed` row into `commercial.audit_log`.

### Support

Support case messages, assignment, status changes, and assistance-consent decisions explicitly write to `support_case_audit`. The support audit table has a before-update/delete trigger that makes its records append-only. Updating support staff through the owner RPC explicitly writes to `commercial.audit_log`.

### Finance

The financial ledger has a before-update/delete trigger that makes ledger rows append-only. Reviewed finance RPCs write ledger events for invoice issuance, reseller collection reports/reviews, central payment confirmation, and remittance reporting/review. This is a domain ledger, not a complete before/after audit trail for every related table.

## 3. Gaps and duplication risks requiring resolution

1. **Duplicate tenant-license audit events:** the foundation migration creates two AFTER INSERT/UPDATE/DELETE triggers on `commercial.tenant_licenses` (`commercial_licenses_audit` and `commercial_tenant_licenses_audit`), both invoking the same generic audit function. A single row mutation is therefore expected to generate duplicate generic audit rows. Confirm in isolated PostgreSQL and retain only one trigger in a reviewed migration.
2. **Duplicate access-policy audit events:** the policy table has the generic audit trigger, while `commercial_owner_set_access_policy` also inserts a specific audit_log event. A policy change is expected to create both records. Decide whether both are intentional; otherwise consolidate into one structured event.
3. **Reseller financial terms lack an evident audit trail:** `commercial_owner_set_reseller_financial_terms` writes `reseller_financial_terms`, but the reviewed migration shows no audit trigger or explicit audit/ledger insert for that table/function. Add a before/after audit event before exposing this operation.
4. **Financial business tables lack generic audit triggers in the reviewed migration:** invoices, collection_reports, and settlement_records do not show the shared generic audit trigger. Their related RPCs do create ledger events for key financial actions, but ledger entries are not a substitute for a complete change record (especially review notes, status transitions, and changed terms). Define and test the required audit coverage.
5. **Reseller financial terms are outside the append-only ledger:** changing commission type/value/currency has no evident financial-ledger event in the reviewed function. It needs a separate immutable audit record with old/new values and effective time.
6. **Tenant membership changes are not covered by the listed generic audit triggers:** tenant creation also inserts a tenant owner membership. The tenant row is audited, but the membership insert is not covered by the listed trigger set. Review membership lifecycle audit requirements.
7. **Generic audit detail is minimal:** `capture_audit_event()` records operation type and entity ID, not old/new values. For high-impact lifecycle and pricing changes, an explicit reason and redacted before/after snapshot are needed; avoid copying secrets or unnecessary personal data.

These are source-level findings, not claims that production currently contains duplicate rows or missing historical events.

## 4. Write enablement decision

**Do not wire or enable owner mutation buttons yet.** In particular, keep disabled:
- tenant/reseller create, suspend, reactivate, terminate, and contract changes;
- product/plan/grant/license create, update, revoke, or lifecycle changes;
- financial terms, invoice issue/void, collection review, remittance review, and payment confirmation;
- support staffing, case assignment/status changes, internal notes, and assisted access;
- access-policy changes.

The previous five-RPC read-only browser test does not authorize any of these writes.

## 5. Required isolated test plan before writes

Use a disposable local Supabase database and synthetic users/records only. Do not copy customer data.

1. Test each mutation RPC as anonymous, authenticated non-owner, and platform owner; expect denial for the first two and only narrowly intended success for the owner.
2. Test cross-tenant and cross-reseller attempts, including mismatched scope IDs and inactive/suspended/terminated records.
3. For each successful write, assert the expected audit/ledger rows and actor, entity, action, timestamp, reason, and before/after fields.
4. Assert rejected writes leave business tables and audit tables unchanged.
5. Confirm audit and financial ledger append-only triggers reject UPDATE and DELETE.
6. Confirm tenant-license and access-policy changes do not create unintended duplicate events.
7. Test retries/idempotency and concurrent requests for financial and license issuance operations.
8. Only after the above passes, enable one low-risk non-financial write flow at a time, with a visible confirmation step and a server-side permission check.

## Conclusion

The access model has useful server-side owner and delegated-scope checks, and several important audit protections already exist. However, audit coverage is not uniform and two likely duplicate-audit paths were found. The safe next action is to resolve these findings in a disposable test environment, then run a per-RPC authorization and audit matrix. No CRUD operation is approved for the current preview.
