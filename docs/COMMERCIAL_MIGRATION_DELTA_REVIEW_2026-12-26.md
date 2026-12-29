# Commercial migration delta review — 2026-12-26

## Scope and method
Read-only inspection of hosted Supabase project `llkxjglbxxsrhagjfhqx`, hosted migration history, promotion PR #51, and historical commercial branch commit `f903210f21431662fb74ec327c51025cb52bfef6`.
Current PR #51 head at inspection: `4491bcdab49fe9363b978d6adaca45b9957c2f8f`.
No production writes, DDL, migration push, or deployment.

## 1. Commercial historical baseline is recorded as applied
Hosted `supabase_migrations.schema_migrations` contains the commercial foundation and its follow-up chain, including:
- catalog/licensing foundation and initial catalog entries
- tenant memberships and invitation acceptance
- owner controls, reseller operations, portal and catalog controls
- reseller grant revocation and permissions/audit
- financial ledger, settlements, invoice periods and finance dashboards
- owner directory/company/catalog/license management
- tenant team permissions, branding/dashboard, operating units, entitlements
- tenant delivery workspace, restaurant branches and public storefront
- commercial support desk, notifications, scoped staff lookup, target directory, owner alerts, assist and L2 privacy

These hosted records use version prefixes around `202612191948xx` / `202612191951xx`, while the historical branch filenames use `20261217...` / `20261218...`. The names align after removing timestamp prefixes, so these are historical version aliases, not evidence of missing foundation migrations.

## 2. Late commercial migrations: object-level production comparison

### A. Restaurant/delivery delegated capability catalog — effect present
Historical source: `20261222100000_commercial_owner_restaurant_delivery_capabilities.sql`.
- Hosted production has `public.commercial_owner_set_access_policy(text,uuid,text,boolean)`.
- The live function body includes the restaurant and delivery capability keys `tenant.manage_restaurants` and `tenant.manage_delivery`, matching the key behavior of the historical source.
- Classification: **effect present / migration-history row not identified by matching name**. Do not reapply merely to create a version record.

### B. Direct tenant contact email separation — effect missing
Historical source: `20261223100000_commercial_owner_direct_tenant_contact_email.sql`.
- Production currently exposes only the three-argument function `commercial_owner_create_direct_tenant_for_email(text,text,text)`.
- The live body uses the registered owner account email as the company's `contact_email`.
- The historical source adds a four-argument overload separating owner account email from public company contact email, and changes the three-argument wrapper to preserve legacy behavior.
- Classification: **confirmed function-level delta absent**.
- Adoption order: after foundation and tenant-membership tests, because it creates tenants and memberships. Test that owner login email and public contact email remain distinct, invalid contact email is rejected, unregistered owner is rejected, and the legacy three-argument signature remains compatible.

### C. License issuance hardening — effect missing
Historical source: `20261223140000_harden_commercial_license_issuance.sql`.
- Production has the expected eight-argument `commercial_owner_issue_license`, but its live body is the older implementation.
- Missing from the live body are the pending-vs-active tenant/status guard, tenant row lock, plan/product row locks, reseller/product advisory lock, reseller grant revocation check, reseller tenant quota serialization/check, and the expanded immutable contract snapshot.
- Classification: **confirmed function-level delta absent**.
- Adoption order: before add-on activation. Test direct and reseller issuance, pending company restrictions, revoked grants, quota boundaries under concurrent calls, duplicate issuance races, entitlement snapshots, and audit behavior.

### D. Commercial audit corrections — effects missing / duplicates remain
Historical source: `20261221140000_commercial_owner_audit_corrections.sql`.
- Production still has both `commercial_licenses_audit` and `commercial_tenant_licenses_audit` triggers on `commercial.tenant_licenses`, indicating the duplicate-trigger correction has not taken effect.
- Production still has `commercial_owner_access_policies_audit`, while the candidate removes that generic trigger to avoid duplicate events from the explicit owner policy audit.
- The candidate's `commercial_invoices_audit`, `commercial_collection_reports_audit`, and `commercial_settlement_records_audit` triggers were not found in production.
- Classification: **confirmed trigger-level delta absent**.
- Adoption order: after verifying the append-only audit schema and actor semantics. Test exactly one audit event for license/policy changes, and correct before/after audit events for invoice, collection report, and settlement insert/update/delete; ensure sensitive free-text/payment reference fields are excluded.

### E. Add-on request lifecycle — fully absent
Historical source: `20261223150000_commercial_addon_request_lifecycle.sql`.
- Production has no `commercial.addon_requests` table.
- No `commercial_*_addon_*` lifecycle RPCs were found.
- Hosted migration history contains no matching `commercial_addon_request_lifecycle` record.
- Classification: **confirmed missing feature**, not a timestamp alias.
- Adoption order: after license hardening and audit corrections. The candidate uses the catalog, plans, tenant memberships, license issuance, and audit log. Its broad `REVOKE ALL ON ALL TABLES IN SCHEMA commercial` statement is a high-impact privilege change and must be separately assessed against every existing commercial RPC/table access path before any adoption. Do not run this migration as-is on production.
- Required tests: tenant owner/admin only submit; membership and tenant isolation; catalog lifecycle and plan validation; idempotent same-key retry and mismatched-payload rejection; concurrent duplicate submission; one open request per tenant/product; owner-only review; approval mode/plan consistency; activation idempotency; one effective license; trial/complimentary expiry; audit trail; RLS and grants for all existing commercial workflows.

## 3. Required adoption order
1. Disposable baseline replay of the canonical commercial foundation and all current historical dependencies.
2. Audit correction migration (`20261221140000...`) with exact-one-event and immutable-audit tests.
3. License issuance hardening (`20261223140000...`) with concurrency and reseller quota tests.
4. Direct tenant contact email separation (`20261223100000...`) with compatibility tests.
5. Add-on lifecycle only after privilege review and all lifecycle/security tests; do not use the broad schema/table revokes without a verified grant inventory and regression test.
6. Re-run the complete commercial chain on a clean disposable database and run tenant/reseller/owner role matrix tests.
7. Read-only production preflight and separate explicit production approval. No deployment or migration until that approval.

## 4. Current decision list
| Historical migration | Production finding | Decision |
|---|---|---|
| `20261222100000_commercial_owner_restaurant_delivery_capabilities.sql` | Key function behavior already present | Record as effect-present alias; do not reapply |
| `20261221140000_commercial_owner_audit_corrections.sql` | Duplicate triggers remain; finance audit triggers absent | Candidate missing; test before adoption |
| `20261223100000_commercial_owner_direct_tenant_contact_email.sql` | Four-argument overload absent; old email coupling remains | Candidate missing |
| `20261223140000_harden_commercial_license_issuance.sql` | Live function is older and lacks hardening controls | Candidate missing |
| `20261223150000_commercial_addon_request_lifecycle.sql` | Table and lifecycle RPCs absent | Feature missing; privilege review blocker |

## Safety boundary
This is a read-only reconciliation report and ordered test plan. It does not claim all 416 hosted history records have been content-matched. It does not authorize production changes. PR #51 remains draft/open/unmerged.

## 5. Test inventory gap
A repository-tree scan at commit `6aaed68351af909a790cb9fdaa177d7520d25821` found no dedicated SQL regression test file for the commercial add-on lifecycle, direct-contact-email split, hardened license issuance, or the audit-trigger corrections. The commercial owner UI files exist, but UI presence is not evidence of database lifecycle coverage. Before these candidates are considered adoption-ready, add disposable-PostgreSQL tests for the role matrix, RLS/grants, idempotency, concurrent activation/issuance, audit event cardinality, and legacy RPC compatibility described above.

## 6. Read-only privilege impact check for the add-on migration (2026-12-26)

A read-only production ACL inspection was run after reviewing the candidate's broad revokes:
- `has_schema_privilege('anon','commercial','USAGE') = false`
- `has_schema_privilege('authenticated','commercial','USAGE') = false`
- `has_schema_privilege('service_role','commercial','USAGE') = false`
- The `information_schema.role_table_grants` inventory for schema `commercial` showed no explicit table grants to `anon`, `authenticated`, or `service_role`; the returned explicit grants were for `postgres`.
- This indicates the current production client roles already have no direct schema usage/table grants in this schema. It does **not** justify a global revoke in a future migration: the statement is still unnecessarily broad, can erase grants added later, and is not scoped to the new add-on table.

Recommended source correction before any adoption:
- Keep `REVOKE ALL ON commercial.addon_requests FROM PUBLIC, anon, authenticated` for the new table.
- Remove `REVOKE ALL ON SCHEMA commercial FROM anon, authenticated` and `REVOKE ALL ON ALL TABLES IN SCHEMA commercial FROM anon, authenticated`.
- Preserve existing ACLs for all unrelated commercial objects.
- Add a disposable regression test that snapshots grants before/after the candidate and asserts no existing table/schema/function privilege changes except the new add-on table and its intended RPC grants.

This was a SELECT-only production inspection. No grants, schema, rows, functions, migrations, or production configuration were changed.
