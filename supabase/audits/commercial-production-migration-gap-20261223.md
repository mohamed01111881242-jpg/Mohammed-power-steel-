# Production migration gap — commercial menu readiness — 2026-12-23

## Verified comparison
Read-only Supabase migration history for project `llkxjglbxxsrhagjfhqx` ends at version `20261219195128` (`commercial_support_l2_scope_and_team_privacy`).

The development branch contains four later migration files that are not recorded as applied in the live Supabase migration history:

1. `20261221140000_commercial_owner_audit_corrections.sql`
2. `20261222100000_commercial_owner_restaurant_delivery_capabilities.sql`
3. `20261223100000_commercial_owner_direct_tenant_contact_email.sql`
4. `20261223120000_commercial_public_menu_unit_visibility_fix.sql`

No migrations were applied during this inspection.

## Why the menu migration matters
The live `public.commercial_public_tenant_storefront(text,text)` definition still filters restaurant organizations with `account_type='restaurant'` and `is_listed=true`.

The branch migration `20261223120000_commercial_public_menu_unit_visibility_fix.sql` changes commercial tenant RPCs to recognize restaurant units stored as `account_type='company'` and to rely on commercial publication/license/active-unit state rather than the legacy directory `is_listed` flag.

This means the live production RPC and the latest branch migration are not yet aligned. The proposed direct-table policy split must be deployed only after the four pending migrations are reviewed and the RPC/table behavior is verified together; otherwise the direct REST policy and public storefront route could disagree.

## Read-only dependency checks completed
- The live commercial schema contains the tables and columns referenced by the four pending migrations: `invoices`, `collection_reports`, `settlement_records`, `resellers`, `business_tenants.contact_email`, `tenant_memberships`, and `owner_access_policies`.
- The three exact function signatures patched by `20261223120000` exist in production: `commercial_tenant_create_branch(uuid,uuid,text,text,text)`, `commercial_tenant_set_publication(uuid,boolean)`, and `commercial_public_tenant_storefront(text,text)`.
- The current three-argument `commercial_owner_create_direct_tenant_for_email(text,text,text)` exists; the four-argument overload is not yet present, as expected before `20261223100000`.
- These are metadata checks only. They do not prove the migrations execute successfully in an isolated replay or that applying them is safe without reviewing trigger/function dependencies.

## Recommended review order
1. Review and test the audit trigger correction migration (`20261221140000`).
2. Review the owner capability catalog extension (`20261222100000`).
3. Review the direct-tenant contact-email overloads and backward compatibility (`20261223100000`).
4. Review the company-backed restaurant-unit visibility changes (`20261223120000`).
5. Run all four in an isolated database in timestamp order, then run the public storefront and direct anonymous SELECT integration contracts.
6. Only then consider the separate proposed direct-table RLS split at `supabase/proposed/20261223_digital_menu_public_access_split.sql`.

## Release boundary
This report is a migration-history comparison, not an approval to deploy. No production DDL/DML, no grants or policies changed, and no merge to `main`. The missing migration source history and full clean replay blockers remain separate gates; do not reconstruct missing historical migrations from live snapshots.
