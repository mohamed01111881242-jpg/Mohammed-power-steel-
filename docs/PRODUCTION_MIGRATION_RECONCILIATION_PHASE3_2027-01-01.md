# Production migration reconciliation — phase 3 (2027-01-01)

## Scope and safety

Read-only comparison against the live migration ledger, plus branch-only source reconciliation and disposable CI validation. No production DDL/DML, migration repair, hosted migration push, feature-flag change, merge, or deployment was performed.

Production project: `al-maaref-platform` (`llkxjglbxxsrhagjfhqx`).
Release-work branch: `feature/maaref-takata-experience-20261231`.

## Current migration inventory

After exact source reconciliation:

- Production migration ledger: **420** versions.
- Release-work branch: **339** SQL migration files.
- Exact version overlap: **190**.
- Production versions still absent from the branch: **230**.
- Branch versions not present in production: **149**.

The branch initially had 338 files and 162 exact version overlaps after the prior commercial source recovery.

## Exact hosted source matches restored

There were 86 production-missing versions for which a branch file with the same migration name existed under a shifted timestamp. Each candidate body was compared directly with `supabase_migrations.schema_migrations.statements` in the production project.

- **28** candidates were byte-for-byte identical to the hosted SQL body.
- **58** candidates differed and were deliberately not renamed or substituted.
- The 28 exact hosted versions were restored using the exact production version IDs and hosted SQL bodies.
- They replaced 27 shifted branch files because the production ledger contains two identical, idempotent `harden_timeline_insert_audit_triggers` entries at separate versions; both hosted entries were preserved.

Verified exact versions restored:

| Production version | Migration |
|---|---|
| 20261201195221 | restaurant_menu_addons |
| 20261201195309 | link_food_orders_to_delivery_requests |
| 20261201195324 | target_food_orders_to_selected_restaurant |
| 20261201195329 | secure_delivery_handoff_details |
| 20261201195332 | delivery_courier_dispatch |
| 20261201195357 | courier_dispatch_accountability |
| 20261201195401 | restaurant_delivery_partners |
| 20261201195403 | courier_leave_wallet_incentives |
| 20261201195406 | courier_hours_compensation_settlement |
| 20261201195408 | courier_schedule_eligibility |
| 20261201195411 | delivery_finance_ledger_review |
| 20261201195418 | delivery_routes_and_km_pricing |
| 20261201195421 | delivery_route_quotes_per_company |
| 20261201195800 | delivery_pricing_management |
| 20261201200425 | delivery_courier_schedule_guard |
| 20261201200806 | delivery_dispatch_background_worker |
| 20261201203503 | secure_partner_external_routes |
| 20261202071243 | allow_contractor_organization_registration |
| 20261202230922 | admin_user_directory |
| 20261202231401 | secure_dashboard_report_permissions |
| 20261203082150 | first_month_full_feature_trial |
| 20261205225139 | enable_admin_courier_location_history_rls |
| 20261212165342 | route_restaurant_delivery_by_company_coverage |
| 20261212171248 | harden_timeline_insert_audit_triggers |
| 20261212171447 | harden_timeline_insert_audit_triggers |
| 20261213112903 | revoke_unused_legacy_authenticated_rpc_access |
| 20261214042810 | restrict_public_service_request_visibility_to_providers |
| 20261216210616 | save_restaurant_food_order_handoff |

## Disposable validation

The exact-version restoration was replayed from an empty disposable Supabase database:

- Workflow run: [53121694336](https://github.com/mohamed01111881242-jpg/Mohammed-power-steel-/actions/runs/53121694336)
- Commit: `6bc36fc265e4c9738f9e0c2aa3c9f282515917dc`
- Result: **success**
- Expected migration versions: **339**
- Applied migration versions: **339**
- Required Maaref core tables/RPCs: passed
- Commercial schema/RPC security contract: passed

The experience workflow then exposed stale static-test paths that still referenced two pre-reconciliation filenames. The test references were updated to the canonical hosted filenames in commit `8fed111305faf6b69ae34985aeb587e1fd8f350d`; the corresponding PR run `53121973671` passed PostgreSQL parser, isolated integration tests, Playwright/Chromium, routing, offline browser smoke tests, and static experience checks.

## Remaining reconciliation work

1. Review the 58 same-name candidates whose source SQL differs from hosted production SQL. A filename match is not sufficient to rename or replay them.
2. Recover or account for the 172 production versions that have no same-name source file in the release-work branch.
3. Review the 149 branch-only migration versions and determine which are true forward migrations, alternate histories, or superseded files.
4. Extend runtime commercial authorization tests across tenant owner/admin/member, reseller, platform owner, support L1/L2, unrelated authenticated user, and anon.
5. Compare security-critical function bodies and grants after the canonical replay.
6. Review PR #131 base-branch relationship and release promotion plan.

## New runtime role-matrix regression

Added `supabase/tests/commercial-tenant-role-matrix.test.sql` and wired it into the full disposable replay workflow. It tests:

- an authorized tenant owner with both restaurant and branch delegation can read their own branch dashboard;
- an owner in tenant A cannot read tenant B's branch dashboard;
- a tenant owner with `tenant.manage_restaurants` but without `tenant.manage_branches` cannot read the branch dashboard or create a branch.

The latest full replay including this runtime test is running on the updated branch; its result must be checked before treating this role-matrix gate as passed.

## Release gate

The production migration-history mismatch is **reduced but not resolved**. The branch is not approved for production migration push, PR merge, or deployment. The food-order release flag remains disabled. Continue only after the remaining source provenance and role-matrix gates pass.
