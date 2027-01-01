# Commercial production state and security verification — 2027-01-01

## Purpose and safety boundary
Read-only verification of the linked production database and source branch. No production DDL/DML, migration push/repair, data writes, grants, merges, or deployments were performed.

Project: `llkxjglbxxsrhagjfhqx`.
Work branch at start of this check: `feature/maaref-takata-experience-20261231`.

## Live production schema evidence
The linked production project currently contains:
- 26 tables in schema `commercial`.
- All 26/26 commercial tables have RLS enabled.
- Commercial schema has 8 routines matching the commercial/support inventory query.
- Related public routines include owner, reseller, tenant, and support RPC families.
- The schema inventory includes catalog, plans, entitlements, reseller grants, tenants, licenses, invoices, financial ledger, collection/settlement records, tenant branding/branches, and support cases/messages/audit/assist/notifications.

This confirms that the commercial subsystem is already materially present in production. The missing source files in the work branch must not be treated as permission to replay those features into production.

## Read-only function privilege review
For commercial/tenant/reseller/support-related routines returned by the audit:
- No audited routine had EXECUTE granted to PUBLIC.
- No audited commercial owner/reseller/support RPC had EXECUTE granted to `anon`.
- The public tenant storefront RPC `public.commercial_public_tenant_storefront(text,text)` is executable by `anon`, consistent with a public storefront endpoint; its body and output contract still require a separate focused review.
- Two unfiltered reseller dashboard variants were present but not executable by `anon` or `authenticated` in the audited privilege view.
- Security-definer routines inspected in this subset use an empty `search_path` setting; trigger-only routines are not client-callable.

This is a bounded inventory check, not a complete audit of every function body, ownership chain, dynamic SQL path, or policy predicate.

## Commercial table RLS
All 26 commercial tables report `rls_enabled = true`. No table in this schema was found with RLS disabled in this check. The list included:
`products`, `product_plans`, `plan_entitlements`, `resellers`, `reseller_product_grants`, `business_tenants`, `tenant_licenses`, `license_entitlements`, `audit_log`, `tenant_memberships`, `reseller_financial_terms`, `invoices`, `collection_reports`, `settlement_records`, `financial_ledger`, `reseller_financial_terms_history`, `owner_access_policies`, `tenant_branding`, `tenant_organization_links`, `tenant_branches`, `support_staff`, `support_cases`, `support_case_messages`, `support_case_audit`, `support_assist_sessions`, `support_notifications`.

RLS being enabled does not by itself prove correct tenant isolation. The next security test must exercise policies/RPCs as owner, reseller, tenant owner, tenant staff, support L1/L2, unrelated authenticated user, anon, and service role in an isolated database.

## Commercial migration source disposition
The existing provenance inventory identifies 33 production ledger entries with same-name source candidates on `feature/maaref-commercial-platform`, under earlier timestamps. This proves a candidate source location, not that the candidate SQL exactly matches the SQL applied to production. Production schema state cannot reconstruct original migration text byte-for-byte.

Therefore:
- Do not rename/copy these 33 files into the current active migration directory yet.
- Do not use migration repair or alter hosted history.
- Do not replay the commercial chain into production: the tables and RPC families already exist there.
- Preserve the source candidates and compare each migration body with Git object history and available original PR/release artifacts. Where exact source cannot be established, create a forward-only, explicitly documented baseline/reconciliation plan for future disposable environments rather than fabricating historical SQL.

## Resolved and remaining
Resolved in this phase:
1. Confirmed the commercial schema is not wholly absent from production.
2. Confirmed all 26 commercial tables have RLS enabled.
3. Confirmed no PUBLIC execute grants in the bounded set of audited commercial/support RPCs.
4. Identified the public storefront RPC as the anon-executable exception to review deliberately, not revoke blindly.

Still blocking release:
1. Exact source provenance for the 33 commercial migrations and all other production-only history.
2. Function-body review for all privileged owner/reseller/tenant/support RPCs.
3. Tenant-isolation tests across the role matrix.
4. Full migration reconciliation and clean disposable replay.
5. Final release review and rollback plan.

No production changes were made.
