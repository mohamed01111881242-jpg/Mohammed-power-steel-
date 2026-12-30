# Commercial Admin Deep Audit — 2026-12-30

Scope: read-only inspection of Supabase project `al-maaref-platform` and the commercial admin preview. No database writes, migrations, RPC mutations, production aliases, or credential changes were performed.

## Verified directory contract

`public.commercial_owner_admin_directory()` returns JSONB with four top-level arrays:
- `products`: product_id, code, name, description, lifecycle_status, active_licenses, all_licenses.
- `direct_companies`: tenant_id, display_name, status, contact_email, contact_phone, mapped_organization_id, created_at, licenses[].
- `reseller_companies`: same tenant fields plus reseller_id, reseller_name, reseller_status, licenses[].
- `resellers`: reseller_id, legal_name, status, collection_mode, contract_starts_at, contract_ends_at, company_count.

Each nested license has license_id, product_id, product_code, product_name, product_status, plan_id, plan_name, license_status, starts_at, ends_at, grace_ends_at, purchased_price, currency, collection_mode_snapshot.

The current preview's four top-level collection names match the verified RPC contract. Its company counts correctly use nested licenses arrays. It does not yet expose license details, plans, entitlements, financial terms, or audit history.

## Function-body review

Reviewed definitions for the directory, product-plan create/update, plan entitlement, reseller create/status/contract/collection/financial terms, and reseller grant/replace/revoke functions.

Positive controls:
- All reviewed owner mutations call `private.is_platform_admin()` and reject non-owner access.
- Functions use an empty search_path.
- Inputs have validation for status, currency, price, date windows, limits and entitlement formats.
- Several sensitive reseller lifecycle and grant mutations append `commercial.audit_log` entries.

Gaps requiring a deliberate DB change (not applied):
1. `commercial_owner_create_product_plan` does not write an audit row explicitly in its body, but the `commercial_plans_audit` AFTER INSERT/UPDATE/DELETE trigger calls `commercial.capture_audit_event()`. The plan creation audit path therefore exists via trigger.
2. `commercial_owner_create_reseller` has no matching audit trigger shown in the inspected trigger inventory and no explicit audit insert in its body. Audit coverage for reseller creation remains a gap to review.
3. Two overloads of `commercial_owner_revoke_reseller_product_grant` exist. The one-argument overload updates revoked_at without revoked_by, reason, or explicit audit fields; the two-argument overload records those fields. Both are covered by the `commercial_reseller_grants_audit` AFTER UPDATE trigger, but the overloads still produce inconsistent metadata and should be reconciled after dependency review.
4. `commercial_owner_set_reseller_financial_terms` writes current terms without explicit audit_log insertion, but the `commercial_reseller_financial_terms_history` AFTER INSERT/UPDATE trigger calls `commercial.capture_reseller_financial_terms_history()`. Verify that history table captures actor and before/after values before considering a change.
5. Product-plan duplicate-code enforcement was not confirmed from the returned constraint metadata; inspect the table constraints separately before relying on database rejection.

## ACL snapshot

For the enumerated `commercial_owner_*` functions:
- `anon` EXECUTE was false for all inspected overloads.
- `authenticated` EXECUTE was true for most, with the exception `commercial_owner_issue_invoice(uuid,numeric,timestamptz)` (false). The period-based invoice function was executable by authenticated.
- EXECUTE alone does not grant owner authority; reviewed bodies include owner checks. A real JWT owner/non-owner test was not performed.

## Security advisor snapshot

The Supabase security advisor returned:
- 74 `rls_enabled_no_policy` informational findings across commercial/private/public schemas. RLS with no policies is restrictive by default for direct client table access, but this must be interpreted alongside grants, SECURITY DEFINER RPCs, and intended server-only access. Do not add blanket policies.
- 1 warning: `pg_net` extension installed in public schema.
- multiple SECURITY DEFINER functions in public executable by authenticated, flagged for manual review; this is not proof of exploitability. Each function body must be checked for authorization and scope checks.
- leaked-password protection disabled warning.

No advisor findings were automatically remediated because broad revokes, schema moves, or policy additions could break production flows.

## Deployment

Existing Vercel deployment `dpl_CP1YSRSTTgDY31PM9KSQjibnZA7t` is READY and has no aliases; it is a preview deployment. This does not prove successful browser login or owner/non-owner access.

## Acceptance blockers

- No authorized owner login test or non-owner denial test.
- No real JWT integration tests.
- No isolated staging database available/confirmed for mutation tests.
- No write RPCs have been invoked.
- No end-to-end commercial lifecycle test (product → plan → direct company/reseller → license → invoice/settlement).
- No remediation of advisor warnings.
- Preview UI is read-only and does not yet render nested license detail or expose safe write actions.

## Recommended safe sequence

1. Review and classify all SECURITY DEFINER advisor findings by function body and intended audience.
2. Test owner and non-owner sessions against read RPCs in a controlled browser session without sharing passwords in chat.
3. Add audit coverage and reconcile the duplicate revoke overload only after checking triggers, constraints, callers, and migrations.
4. Build isolated staging test data and run complete lifecycle acceptance tests.
5. Only then add guarded UI actions and deploy a preview; production remains untouched until separately approved.


## Broader SECURITY DEFINER review (public schema)

A second inventory inspected public-schema SECURITY DEFINER routines executable by anon or authenticated:
- No anon EXECUTE was found for the inspected admin/business functions except the intentionally public `commercial_public_tenant_storefront(text,text)`.
- The public storefront function accepts exactly one public slug or verified host and filters to active tenants, enabled public branding, active eligible licenses and listed restaurants/menu items. Its public execution is expected for a storefront, but it should remain a narrow data projection and be regression-tested against unpublished/expired tenant data.
- Functions that did not contain the initial marker set (`auth.uid()`, `is_platform_admin`, `admin_check_platform_permission`, `is_organization_member`) were manually sampled. Several use alternative guards: `private.has_platform_permission(...)` or `private.has_org_role(...)`. Examples include admin notification listing/search/send (reports permission) and delivery-company ledger, courier and restaurant delivery status functions (organization role checks). Therefore, absence of the first marker set is not evidence of missing authorization.
- A small subset still needs full-body review rather than keyword classification, especially notification recipient search/send and storefront data projection. Do not blanket revoke EXECUTE; that could break customer, company, and public storefront workflows.

## Constraint and audit-trigger verification

- `commercial.product_plans` has a unique constraint on `(product_id, code)`, a restrictive product FK, checks for currency format, billing period, nonnegative price, plan name length, and JSON object terms. Duplicate plan codes are therefore prevented at the database constraint level.
- `commercial_plans_audit` covers INSERT/UPDATE/DELETE on product_plans.
- `commercial_reseller_grants_audit` covers INSERT/UPDATE/DELETE on reseller_product_grants. The two revoke overloads remain inconsistent in metadata even though updates are trigger-audited.
- `commercial_reseller_financial_terms_history` captures INSERT/UPDATE history through a dedicated trigger. The function body itself does not explicitly insert into audit_log; history trigger is the active mechanism.
- No schema changes were applied.
