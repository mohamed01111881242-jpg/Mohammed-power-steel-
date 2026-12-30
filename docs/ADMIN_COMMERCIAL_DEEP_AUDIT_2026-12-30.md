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
1. `commercial_owner_create_product_plan` inserts a plan but does not append an audit_log record.
2. `commercial_owner_create_reseller` inserts a pending reseller but does not append an audit_log record.
3. Two overloads of `commercial_owner_revoke_reseller_product_grant` exist. The one-argument overload updates revoked_at without revoked_by, reason, or audit_log; the two-argument overload records those fields and an audit event. This duplicate API is confusing and should be reconciled after dependency review.
4. `commercial_owner_set_reseller_financial_terms` writes current terms but does not visibly append an audit_log record in its body. Confirm the history trigger/table behavior before changing it.
5. `commercial_owner_create_product_plan` does not visibly check duplicate code at the function level; confirm table constraints and expected error handling.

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
