# Production Schema Reconciliation — Read-only Findings
Date: 2026-12-26
Project: `llkxjglbxxsrhagjfhqx`
PR: https://github.com/mohamed01111881242-jpg/Mohammed-power-steel-/pull/51

## Scope and safety
This is a read-only catalog and migration-history inspection. No production DDL/DML, migration application, feature enablement, merge, or deployment was performed. Presence of an object is not proof that its full migration content, policies, grants, triggers, or data backfill matches a repository file.

## Migration inventory snapshot
- Hosted `supabase_migrations.schema_migrations`: 416 records; latest version observed `20261225181048`.
- Current promotion branch: 226 SQL migration files.
- Direct comparison of hosted migration `name` to repository filename stem: 180 matches, 234 hosted names without direct filename match, and 46 repository files without direct hosted-name match.
- This is a filename-level inventory only. Timestamp aliases, renamed migrations, duplicate historical versions, and manual/baseline provisioning can explain differences. The unmatched counts are **not** a list of migrations to apply.
- A separate historical commercial branch contains 43 migration files not present by filename on the promotion branch. A separate sports/bus branch contains 9 additional files. These branch-only files must be content- and object-reconciled before cherry-picking or applying anything.

## Commercial foundation: confirmed present by live catalog
The following objects were observed in production under schema `commercial`:
- Core catalog/licensing: `products`, `product_plans`, `plan_entitlements`, `resellers`, `reseller_product_grants`, `business_tenants`, `tenant_licenses`, `license_entitlements`, `audit_log`.
- Tenant and operating structure: `tenant_memberships`, `tenant_branches`, `tenant_branding`.
- Finance: `reseller_financial_terms`, `invoices`, `collection_reports`, `settlement_records`, `financial_ledger`.
- Support: `support_staff`, `support_cases`, `support_case_messages`, `support_case_audit`, `support_assist_sessions`.

Representative public RPCs also exist in production, including reseller status/collection controls, reseller tenant creation, invoice issue/collection reporting, commercial support create/dashboard, tenant dashboard/branding, and tenant branch creation. This confirms the commercial foundation is not wholly absent, despite filename differences.

## Specific confirmed gaps by object name
Read-only catalog checks found these expected objects absent:
- Commercial add-on request lifecycle: `commercial.addon_requests`, `public.commercial_tenant_list_addon_catalog`, `public.commercial_tenant_submit_addon_request`, and `public.commercial_owner_activate_addon_request`.
- Sports facility booking foundation: `public.sports_facilities`, `public.sports_courts`, `public.sports_bookings`, and `public.sports_booking_events` were not found; no `sports_*` tables/routines were returned by the all-schema catalog search.
- Recurring bus commute extension: no `bus_commute_*` tables or routines were returned by the all-schema catalog search. This does not mean every existing bus trip/seat feature is absent; it means this specific recurring-commute object family was not found.
- Atomic food checkout: `public.create_food_order_atomic_v2` is absent.
- Restaurant partner three-minute SLA: `turn_started_at` and `response_deadline_at` are absent from `public.restaurant_external_delivery_dispatch`; `private.refresh_restaurant_delivery_partner_sla` and `public.list_external_delivery_partner_requests_sla` are absent.

## Release implications
1. Do not apply all unmatched migrations as a batch.
2. For every candidate, recover the original SQL and map each table, column, function signature, trigger, policy, grant, and backfill against production. Classify each as present-equivalent, partially present, absent, or unresolved.
3. The add-on lifecycle, sports booking, recurring bus commute, atomic checkout, and restaurant SLA are distinct release candidates. They require dependency review and isolated replay before any production approval.
4. Keep customer atomic checkout disabled until its approved forward migration is applied and verified. The promotion branch currently intentionally keeps `ATOMIC_FOOD_ORDER_RELEASE_ENABLED=false`.

## Current conclusion
The production commercial tenant foundation is present. Several newer capabilities are not present by their expected object names. The 416-vs-226 migration-history discrepancy remains a reconciliation task, not authorization to run migrations. Production remains unchanged.
