# Commercial Database Audit — Read-only review

Date: 2026-12-20
Project: `al-maaref-platform` (`llkxjglbxxsrhagjfhqx`)
Branch context: `feature/maaref-commercial-platform`

## Scope and safety
This is a read-only inspection of the live Supabase schema, migration history, RLS metadata, selected RPC definitions, and project security findings.
No table, policy, function, migration, data row, or project setting was changed.
This document is an audit note, not an executable migration.

## Confirmed existing commercial foundation
The dedicated `commercial` schema contains 26 tables, all with RLS enabled:

- Tenant identity and structure: `business_tenants`, `tenant_memberships`, `tenant_organization_links`, `tenant_branches`, `tenant_branding`.
- Products and licensing: `products`, `product_plans`, `plan_entitlements`, `tenant_licenses`, `license_entitlements`.
- Resellers: `resellers`, `reseller_product_grants`, `reseller_financial_terms`, `reseller_financial_terms_history`.
- Finance: `invoices`, `collection_reports`, `settlement_records`, `financial_ledger`.
- Support and audit: `support_cases`, `support_case_messages`, `support_case_audit`, `support_assist_sessions`, `support_notifications`, `support_staff`, `audit_log`, `owner_access_policies`.

The commercial schema is separate from the core `public.organizations` / `public.memberships` model. The latter currently serves Maaref's core marketplace and must not be repurposed as the commercial tenant root.

## Existing RPC layer
The database has 72 `public.commercial_%` functions; all 72 are marked `SECURITY DEFINER`.
Selected function definitions were inspected:
- Owner operations check `private.is_platform_admin()`.
- Tenant dashboard checks authenticated identity, active tenant membership, allowed role, and scoped capability.
- Member invitation checks active owner/admin membership and prevents admins from appointing other admins.
- Reseller dashboard derives reseller identity from `auth.uid()` and applies scoped capability checks.
- Support dashboard checks active support staff and scoped case access.
- Public storefront is intentionally callable by `anon`; it filters for active tenant, enabled publication, verified custom domain or slug, valid license, and required entitlement.

These checks are positive signals, not a complete audit of all 72 functions. Every SECURITY DEFINER function still requires a per-function authorization and data-exposure review.

## RLS and security findings
- All 26 commercial tables have RLS enabled.
- No row policies were returned by `pg_policies` for the `commercial` schema. Direct table access is therefore not currently exposed through row policies; the design relies on RPC functions.
- Project security checks reported warnings for SECURITY DEFINER functions executable by `anon` (4 findings project-wide), including the public storefront, plus a much larger set executable by `authenticated`. These findings require review of grants and function guards; they are not by themselves proof of an exploitable vulnerability.
- Leaked-password protection is disabled.
- `pg_net` is installed in `public`; the linter recommends moving extensions out of the exposed schema.

No security warning was changed or suppressed during this review.

## Important boundary: core operations vs commercial tenants
The core database already has Maaref delivery, courier, restaurant, and bus tables in `public`. The commercial schema currently has tenant links and entitlement controls for restaurant and private-delivery workspaces, but this review did not find a dedicated commercial booking engine schema or a complete tenant-scoped commercial delivery-order model.

Do not attach external companies' operational orders to Maaref's internal delivery/restaurant records without an explicit ownership boundary and authorization design. Do not merge Qafla's `qafla` schema into commercial tenant data.

## Next implementation design (not applied)
1. Review every commercial RPC's grants, `auth.uid()` checks, owner/reseller/member/support scope checks, and returned JSON fields.
2. Define commercial booking tables for resources, services, availability, exceptions, rate rules, bookings, and immutable booking events.
3. Define tenant-scoped delivery operations for merchants, branches, couriers, zones, orders, courier offers, assignments, tracking, proofs, settlements, and ledger entries.
4. Add branch-level member scopes and explicit role-capability mappings only where the existing model does not already cover them.
5. Use transactional exclusion/locking for booking conflicts and atomic courier assignment.
6. Define RLS or private-schema access patterns and least-privilege RPC grants; avoid broad SECURITY DEFINER execution.
7. Add acceptance tests for tenant isolation, cross-tenant denial, reseller scope, support scope, booking collision, courier race conditions, and audit trails.

## Approval gate
No SQL migration, DDL, policy, function, grant, data mutation, production deployment, or merge to `main` is authorized by this audit. A concrete migration proposal must be reviewed and explicitly approved before application.
