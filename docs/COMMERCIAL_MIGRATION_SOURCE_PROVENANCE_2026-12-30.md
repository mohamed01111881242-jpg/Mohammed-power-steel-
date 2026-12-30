# Commercial migration source provenance — 2026-12-30

## Purpose

This record resolves the first source-location question for the 33 commercial and commercial-support migration versions present in the linked Supabase migration ledger. It is a provenance inventory only. It does **not** copy, rename, replay, mark-as-applied, or modify any migration, and it does not change Supabase.

## Inspected references

- Supabase project: `al-maaref-platform` (project ref `llkxjglbxxsrhagjfhqx`), read-only migration inventory.
- Release candidate: `release/maaref-clean-predeploy-20261230`, inspected head `8ad1f9803061de0410d35e6bf12d03f778e5dcfd`.
- Candidate source branch: `feature/maaref-commercial-platform`, inspected head `f903210f21431662fb74ec327c51025cb52bfef6`.
- `main` inspected at `3ce9fd54adcf114554bb84b27f113e2b70300846`.

The 33 ledger entries below have matching migration-name candidates in the feature branch. Their source filenames use earlier 20261217/20261218 prefixes, while the production ledger versions use 20261219 prefixes. None of the 33 matching candidate files were present in the inspected release-candidate tree or main tree. This establishes source-location evidence, **not yet proof that each file is byte-for-byte the exact SQL originally applied in production**.

## Ledger-to-source mapping

| Production ledger version | Ledger name | Candidate source path on feature branch |
|---|---|---|
| 20261219194850 | commercial_catalog_licensing_foundation | supabase/migrations/20261217180000_commercial_catalog_licensing_foundation.sql |
| 20261219194856 | commercial_initial_catalog_entries | supabase/migrations/20261217190000_commercial_initial_catalog_entries.sql |
| 20261219194901 | commercial_tenant_memberships | supabase/migrations/20261217200000_commercial_tenant_memberships.sql |
| 20261219194904 | commercial_owner_control_rpcs | supabase/migrations/20261217210000_commercial_owner_control_rpcs.sql |
| 20261219194906 | commercial_reseller_operations | supabase/migrations/20261217220000_commercial_reseller_operations.sql |
| 20261219194908 | commercial_tenant_invitation_acceptance | supabase/migrations/20261217230000_commercial_tenant_invitation_acceptance.sql |
| 20261219194911 | commercial_portal_rpcs | supabase/migrations/20261217240000_commercial_portal_rpcs.sql |
| 20261219194913 | commercial_owner_catalog_controls | supabase/migrations/20261217250000_commercial_owner_catalog_controls.sql |
| 20261219194916 | commercial_reseller_grant_revocation | supabase/migrations/20261217250100_commercial_reseller_grant_revocation.sql |
| 20261219194936 | commercial_financial_ledger_and_settlements | supabase/migrations/20261217260000_commercial_financial_ledger_and_settlements.sql |
| 20261219194941 | commercial_finance_history_and_dashboards | supabase/migrations/20261217270000_commercial_finance_history_and_dashboards.sql |
| 20261219194943 | commercial_owner_admin_directory | supabase/migrations/20261217280000_commercial_owner_admin_directory.sql |
| 20261219194945 | commercial_owner_company_management | supabase/migrations/20261217290000_commercial_owner_company_management.sql |
| 20261219194947 | commercial_owner_catalog_management | supabase/migrations/20261217300000_commercial_owner_catalog_management.sql |
| 20261219194949 | commercial_owner_license_management | supabase/migrations/20261217310000_commercial_owner_license_management.sql |
| 20261219194951 | commercial_reseller_permissions_and_audit | supabase/migrations/20261217320000_commercial_reseller_permissions_and_audit.sql |
| 20261219194954 | commercial_owner_access_policies | supabase/migrations/20261217330000_commercial_owner_access_policies.sql |
| 20261219194958 | commercial_tenant_team_permissions | supabase/migrations/20261217340000_commercial_tenant_team_permissions.sql |
| 20261219195005 | commercial_invoice_billing_periods | supabase/migrations/20261217350000_commercial_invoice_billing_periods.sql |
| 20261219195009 | commercial_tenant_branding_and_dashboard | supabase/migrations/20261217360000_commercial_tenant_branding_and_dashboard.sql |
| 20261219195011 | commercial_tenant_operating_units | supabase/migrations/20261217370000_commercial_tenant_operating_units.sql |
| 20261219195013 | commercial_plan_entitlement_controls | supabase/migrations/20261217380000_commercial_plan_entitlement_controls.sql |
| 20261219195015 | commercial_tenant_delivery_workspace | supabase/migrations/20261217380100_commercial_tenant_delivery_workspace.sql |
| 20261219195018 | commercial_tenant_restaurant_branches | supabase/migrations/20261217400000_commercial_tenant_restaurant_branches.sql |
| 20261219195020 | commercial_public_tenant_storefront | supabase/migrations/20261217400100_commercial_public_tenant_storefront.sql |
| 20261219195107 | commercial_company_support_desk | supabase/migrations/20261218100000_commercial_company_support_desk.sql |
| 20261219195112 | commercial_support_notifications_and_company_cases | supabase/migrations/20261218110000_commercial_support_notifications_and_company_cases.sql |
| 20261219195115 | commercial_support_permission_hardening | supabase/migrations/20261218120000_commercial_support_permission_hardening.sql |
| 20261219195117 | fix_commercial_support_scoped_staff_lookup | supabase/migrations/20261218130000_fix_commercial_support_scoped_staff_lookup.sql |
| 20261219195120 | commercial_support_company_target_directory | supabase/migrations/20261218140000_commercial_support_company_target_directory.sql |
| 20261219195122 | commercial_support_critical_owner_alerts | supabase/migrations/20261218150000_commercial_support_critical_owner_alerts.sql |
| 20261219195125 | commercial_support_assist_and_unassigned_alerts | supabase/migrations/20261218160000_commercial_support_assist_and_unassigned_alerts.sql |
| 20261219195128 | commercial_support_l2_scope_and_team_privacy | supabase/migrations/20261218170000_commercial_support_l2_scope_and_team_privacy.sql |

## Required next verification gates

1. Inspect the full SQL content of all 33 candidates and compare their dependency/order assumptions with the production ledger and schema.
2. Recover commit history and original PR provenance for the source files; compare blob identities where an original production artifact is available.
3. Confirm there are no duplicate effects or later corrective migrations that change the replay order.
4. Only after provenance is established, create a branch-only exact-version replay candidate and run a fresh disposable PostgreSQL replay plus commercial RLS/RPC/tenant-isolation tests.
5. Do not modify the production migration ledger, run migration repair, apply migrations, or deploy without explicit approval.

## Current status

- 33/33 ledger entries have a same-name SQL candidate located in the feature branch.
- 0/33 have been copied or renamed in this change.
- No production database, production records, secrets, or deployment targets were changed.
- The release candidate remains a draft pending full migration provenance and end-to-end release validation.
