# Commercial source provenance and security contract — phase 3 (2027-01-01)

## Scope and safety
Read-only production inspection plus branch-only test automation. No production DDL/DML, grant changes, migration repair, merge, or deployment was performed.

Production project: `llkxjglbxxsrhagjfhqx`.
Source branch: `feature/maaref-commercial-platform`.
Release branch under validation: `feature/maaref-takata-experience-20261231`.

## 1. Historical provenance recovered
Path-specific GitHub commit history was queried for all 33 candidate commercial migrations listed in `docs/COMMERCIAL_MIGRATION_SOURCE_PROVENANCE_2026-12-30.md`. All 33 paths have commit history on the commercial feature branch. The original source location and change history are now known; this is stronger than matching filenames alone, but it still does not prove that every final SQL body is byte-identical to the SQL applied in hosted production.

Notable security and correctness changes in that history:
- `dfcf5d9d`: explicitly revoke direct commercial schema/table access.
- `263fd786` and `2f93cd3b`: reject fallback to an older reseller grant after the latest grant is revoked.
- `12c0bf37`: harden reseller onboarding membership and price validation.
- `c043bb83`: enforce reseller read/finance/reporting/pricing permissions.
- `5eaa1d6f`: prevent tenant admins from demoting or replacing other admins.
- `e9f833fb`: scope company portal RPCs to the selected tenant.
- `1c32b3be`: serialize licensed operating-unit creation.
- `040fa0b4`: require explicit branch-management delegation for restaurant branches.
- `6fe455a3`: allow level-two support to handle scoped cases.
- `75a00009`: correct tenant/license reseller attribution validation in invoice issuance.
- `ff945c65`: apply the same attribution correction to period-based invoices.
- `9cfa09d8`: correct SQL dollar quoting in the company support migration.

## 2. Runtime parity spot checks against hosted production
The following live function definitions were read from production and compared with the current source contracts:
- `public.commercial_owner_issue_invoice` includes the corrected tenant/license reseller attribution guard from `75a00009`.
- `public.commercial_owner_issue_invoice_for_period` includes the same corrected attribution guard from `ff945c65`.
- `public.commercial_tenant_create_branch` includes the tenant-row `FOR UPDATE` lock before quota counting and checks both restaurant and branch delegated permissions.
- `public.commercial_support_list_staff` checks case access and limits the returned staff roster to the same tenant/reseller support scope.

These are focused runtime parity checks, not a byte-for-byte comparison of all 33 historical migration bodies.

## 3. Production security posture confirmed
- 26/26 commercial tables have RLS enabled.
- No direct commercial policies were present.
- No table grants to `anon`, `authenticated`, or `PUBLIC` were present.
- Commercial access is deliberately RPC-only.
- The public tenant storefront is the sole anon-executable `commercial_*` RPC identified; owner, reseller, tenant, and support RPCs were not anon-executable.
- Audited SECURITY DEFINER commercial RPCs pin an empty search_path.
- The legacy invoice RPC is revoked from authenticated callers; the period-aware invoice RPC is the supported authenticated owner path.

The public storefront remains a deliberate exception and must keep publication/domain-verification checks. Do not revoke it blindly or add direct table policies.

## 4. New regression test added
Added `supabase/tests/commercial-production-security-contract.test.sql`. It verifies after a disposable full replay:
- commercial RLS and RPC-only table access;
- no accidental PUBLIC/anon execution grants;
- pinned empty search_path for commercial SECURITY DEFINER RPCs;
- publication-gated public storefront exception;
- tenant-row quota serialization and explicit branch permission;
- reseller quota serialization and latest-grant revocation;
- support case/tenant scope and L2/L3 assisted-access request controls;
- tenant owner/admin consent and expiry for assisted access;
- period-based invoice deduplication and append-only financial ledger trigger.

Updated `.github/workflows/maaref-full-migration-replay.yml` so this regression file runs only after all committed migrations replay successfully in disposable local Supabase.

## 5. Current validation
A new GitHub Actions run was started by the workflow change:
- Run ID: `53118701237`
- Commit: `80fc9f0cd1918e2a5251220d232b47cb7b81009d`
- Workflow: Maaref full migration replay — disposable Supabase
- At report creation, disposable Supabase startup was still in progress; no pass/fail result is claimed.

## Remaining release blockers
1. Complete run `53118701237` and fix any failures it exposes.
2. Extend hosted-vs-source parity checks to all security-critical commercial RPCs and triggers.
3. Establish exact hosted migration-body provenance or document an explicit baseline strategy for clean environments.
4. Run isolated tenant/reseller/support role-matrix tests, including negative cross-tenant reads and writes.
5. Complete the overall production migration-history reconciliation and release review.

No production schema, data, grants, migration ledger, feature flags, or deployment targets were changed.


## 6. Hosted migration source recovery — completed on the release branch
The production migration ledger contains 33 commercial migrations with IDs from `20261219194850` through `20261219195128`. The release branch originally contained none of these 33 files.

Restored all 33 migration files to `supabase/migrations/` using the exact hosted version IDs and names:
- 31 files matched the hosted `schema_migrations.statements` body exactly when compared against the source branch.
- Two current source files had later edits. Their historical pre-edit Git blobs were recovered and compared against the hosted statements; both matched exactly:
  - `commercial_tenant_operating_units`: historical blob from commit `6da3bb9015af866f09e1c56ea641849af6389823`.
  - `commercial_tenant_restaurant_branches`: historical blob from commit `dc9baf73c6d3e10956dab0a3f55fac117a3a840e`.
- The files were restored with production IDs, not their earlier source-branch timestamps, so an already-migrated production project will recognize the same migration versions. No production migration ledger was changed.

The commercial feature branch has 40 commercial-named migration files total. Seven later migrations are not in the hosted ledger and remain separate future candidates; they were not copied as historical production migrations.

## 7. New disposable validation run
The restored 33 files triggered:
- Run ID: `53119835965`
- Commit: `ddd3940ce115c7804e05821de1c1a672297bd83a`
- URL: https://github.com/mohamed01111881242-jpg/Mohammed-power-steel-/actions/runs/53119835965
- At report update, the disposable Supabase stack was starting; no result is claimed yet.

## 8. Known follow-up differences
The latest commercial feature branch contains later edits to the two historical migration files. Those edits are not silently substituted into production history. They need explicit forward migrations and tests if adopted:
- Operating-unit account-type behavior changed after the hosted migration.
- Branch create/dashboard functions gained an additional `tenant.manage_branches` delegated-permission check after the hosted migration.
The later branch-only visibility migration `20261223120000_commercial_public_menu_unit_visibility_fix.sql` depends on the hosted storefront and publication functions and remains a forward-migration candidate, not historical baseline.

The release branch now contains the 33 hosted commercial migration sources, but overall production-history reconciliation and role-matrix release gates remain open.


## 9. Full replay result and branch-permission correction
Run `53119835965` completed with a failure in the new security contract step, not in migration replay:
- Disposable Supabase startup: success.
- Full replay from empty database: success.
- Expected migration versions: 337.
- Applied migration versions: 337.
- Required Maaref core tables/RPCs: passed.
- Security contract: correctly exposed that the historical production branch RPC lacked the later `tenant.manage_branches` delegated-permission check.

Added a forward-only hardening migration:
`supabase/migrations/20270101200000_commercial_require_branch_management_permission.sql`
It replaces the tenant branch create/dashboard RPCs with the later scoped definitions, requiring both `tenant.manage_restaurants` and `tenant.manage_branches`, while retaining the tenant-row lock and authenticated-only execution.

Also strengthened the security test to require at least 26 commercial tables, preventing an empty/missing commercial schema from passing vacuously, and fixed the workflow path filter so edits to this security test trigger a full replay.

A follow-up full replay was started on commit `82ec00bafed994a0e28d76495a77e0d5bb947225` (run `53120091519`); it was still running at the time of this note. The latest test/workflow-trigger update is commit `37ee5b7b00a66d5214167d91f005642ecaf4c254`, with its replay queued separately.
