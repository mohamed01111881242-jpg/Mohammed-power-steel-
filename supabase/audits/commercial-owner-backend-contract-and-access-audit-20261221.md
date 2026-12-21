# Commercial Owner Backend Contract and Access Audit

Date: 2026-12-21  
Project inspected: production catalog `llkxjglbxxsrhagjfhqx` (metadata/function-definition reads only)  
Code branch: `feature/maaref-commercial-platform`

## Scope and method

This is a read-only catalog inspection of PostgreSQL metadata and selected function definitions. No application data rows were selected, no RPC was invoked, no write statement was run, and no production schema, grant, policy, or data was changed.

The owner preview HTML remains unconnected: it has no Supabase client initialization, RPC calls, or fetch calls. This report identifies backend contracts that exist in the live catalog and what can be connected later, but it does not claim the UI has been connected or that authorization has passed runtime testing.

## 1. Confirmed owner read endpoints

The following authenticated-callable functions were found in the live catalog. Each selected function body checks `private.is_platform_admin()` before returning owner-level data.

| UI area | Existing read RPC | Returned content / purpose |
|---|---|---|
| Owner home | `commercial_owner_dashboard()` | Resellers, grants, tenant counts, products and plans |
| Companies and licenses | `commercial_owner_admin_directory()` | Direct tenants, reseller tenants, licenses, resellers, products |
| Owner access and scope | `commercial_owner_access_targets()` | Resellers, tenants, owner access policy rows |
| Finance | `commercial_owner_financial_dashboard()` | Invoices, collection reports, settlements, financial ledger |
| Support | `commercial_owner_support_dashboard()` | Support staff, cases, open/critical/overdue counts |

All five are SECURITY DEFINER and use an empty search_path in the inspected live definitions. The owner gate is explicit in their function bodies. Their EXECUTE privilege is available to `authenticated`, not `anon`.

These five endpoints are the strongest candidates for the first read-only UI adapter. Before connecting, the client must still establish an authenticated session and the runtime test must verify both allowed-owner and denied-user behavior.

## 2. Confirmed owner write/management RPCs

The live catalog contains a broader set of owner functions. The following groups were confirmed by name, signature, SECURITY DEFINER status, authenticated EXECUTE ACL, and a static body check for `private.is_platform_admin()`.

### Company / reseller lifecycle
- `commercial_owner_create_direct_tenant_for_email(text,text,text)`
- `commercial_owner_create_tenant(text,text,uuid,uuid,text,text,uuid)`
- `commercial_owner_create_reseller(uuid,text,text,timestamptz,timestamptz)`
- `commercial_owner_create_reseller_for_email(text,text,text,timestamptz,timestamptz)`
- `commercial_owner_set_tenant_status(uuid,text)`
- `commercial_owner_set_reseller_status(uuid,text)`
- `commercial_owner_update_reseller_contract(uuid,text,timestamptz,timestamptz)`
- `commercial_owner_set_reseller_collection_mode(uuid,text)`
- `commercial_owner_set_reseller_financial_terms(uuid,text,numeric,text)`

### Product / plan / license
- `commercial_owner_create_product(...)`
- `commercial_owner_update_product(...)`
- `commercial_owner_create_product_plan(...)`
- `commercial_owner_update_product_plan(...)`
- `commercial_owner_set_product_lifecycle(uuid,text)`
- `commercial_owner_set_plan_entitlement(uuid,text,jsonb)`
- `commercial_owner_plan_entitlements(uuid)`
- `commercial_owner_issue_license(...)`
- `commercial_owner_update_license(uuid,text,timestamptz,timestamptz,timestamptz)`

### Reseller product grants
- `commercial_owner_grant_reseller_product(...)`
- `commercial_owner_replace_reseller_product_grant(...)`
- `commercial_owner_revoke_reseller_product_grant(uuid)`
- `commercial_owner_revoke_reseller_product_grant(uuid,text)`

### Finance / collection review
- `commercial_owner_issue_invoice_for_period(...)`
- `commercial_owner_review_collection_report(uuid,text,text)`
- `commercial_owner_review_remittance(uuid,text,text)`
- `commercial_owner_confirm_central_payment(uuid,numeric,text)`

### Owner access / support staffing
- `commercial_owner_set_access_policy(text,uuid,text,boolean)`
- `commercial_owner_set_support_staff(uuid,smallint,boolean,text,uuid,text[])`

This list is a catalog/signature inventory, not permission to expose these mutations. Each write needs its exact argument mapping, business-rule review, audit semantics, idempotency/retry handling, and isolated negative tests before it is wired to a UI button.

## 3. Important access findings

### A. Commercial tables are not directly exposed to API roles

The following 22 tables were checked:
`audit_log`, `business_tenants`, `collection_reports`, `financial_ledger`, `invoices`, `license_entitlements`, `owner_access_policies`, `plan_entitlements`, `product_plans`, `products`, `reseller_financial_terms`, `reseller_product_grants`, `resellers`, `settlement_records`, `support_assist_sessions`, `support_case_audit`, `support_case_messages`, `support_cases`, `support_notifications`, `support_staff`, `tenant_licenses`, `tenant_memberships`.

Observed for all 22:
- RLS enabled.
- FORCE RLS disabled.
- No table policies found.
- No table-level grants to `anon`, `authenticated`, or `service_role` in the inspected information_schema grant view.

This supports an RPC-mediated access model rather than direct browser table CRUD. The UI should not be given direct table grants as a shortcut. SECURITY DEFINER function owners bypass ordinary table RLS, so each such function's own authorization guard and data scope are critical.

### B. Owner RPC authorization pattern

The inspected owner functions are SECURITY DEFINER and use `SET search_path TO ''`. The owner functions in the `commercial_owner_%` namespace were statically checked for a call to `private.is_platform_admin()`; the inspected results showed this guard on the functions returned by that scan.

This is a source-level presence check only. It does not prove that the helper's identity claims are configured correctly, that all function branches are safe, or that a real authenticated non-owner is rejected. Those require isolated runtime tests using separate owner and non-owner test identities.

### C. A concrete ACL mismatch to resolve

`commercial_owner_issue_invoice(uuid,numeric,timestamptz)` exists and its body contains the platform-owner guard, but the live ACL inspection reports:
- `authenticated EXECUTE = false`
- `anon EXECUTE = false`

By contrast, `commercial_owner_issue_invoice_for_period(...)` is executable by authenticated. Do not wire the non-period invoice RPC to the UI until its intended caller model and ACL are reconciled in a reviewed migration/test environment. No production grant change was made.

### D. Audit coverage is not uniform

The static body scan found explicit writes to `commercial.audit_log` in some owner mutations (including tenant status, license update, access-policy, support-staff, product and reseller-related operations), but not in every function. Absence of that literal reference does not prove absence of trigger-based audit, nor does it prove an audit defect. The next review must trace table triggers and any alternate audit routines for every sensitive write before UI activation.

## 4. Read-only first integration plan

1. Use only the five read endpoints in section 1 for the first adapter.
2. Authenticate through Supabase Auth; never ship service-role credentials to the browser.
3. Add a small typed client adapter with explicit response validation and loading/error/empty states.
4. Keep the existing preview localStorage data clearly labeled as demo data and do not silently mix it with live rows.
5. Test in an isolated/free environment with synthetic tenant, reseller, license, invoice, support and policy records.
6. Verify:
   - platform owner can read expected records;
   - authenticated non-owner receives permission denied;
   - anonymous caller cannot execute the owner RPCs;
   - no direct table read/write is available to anon/authenticated;
   - returned data contains only the intended fields;
   - cross-tenant access is impossible through all exposed operations.
7. Only after those tests, connect read-only UI pages. Keep all mutation buttons disabled or in preview mode.
8. Review every mutation separately before enabling writes. Finance confirmation, invoice issuance, tenant suspension, license changes, access policy, support staffing and reseller financial terms are high-impact operations and must remain gated.

## 5. Not yet established

- No live owner session was exercised.
- No function was invoked as anon, authenticated owner, or authenticated non-owner.
- No row data was retrieved.
- No frontend code was changed or deployed.
- No local isolated database replay has passed; the earlier migration baseline blockers remain.
- No commercial owner RPC is yet proven end-to-end from the current HTML UI.

## Conclusion

The live backend has a meaningful owner RPC layer already: five useful read endpoints and a substantial set of owner management functions. The preview UI has not been wired to any of them. The commercial tables are intentionally not directly granted to API roles and have RLS enabled without policies, which makes the guarded SECURITY DEFINER RPC boundary central to safe integration.

The next safe milestone is a typed, read-only adapter for the five owner read endpoints in an isolated environment, followed by owner/non-owner/anon authorization tests. Do not enable CRUD or change production grants as part of this milestone.
