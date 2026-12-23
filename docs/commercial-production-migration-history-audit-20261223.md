# Commercial Production Migration-History Audit
Date: 2026-12-23
Branch: feature/maaref-commercial-platform

## Read-only method
Inspected only the metadata table supabase_migrations.schema_migrations and PostgreSQL catalog/function definitions. No tenant, customer, restaurant, license, or order records were read. No production DDL/DML or configuration changes were performed.

## Verified production migration ledger

The production migration ledger reports:
- Applied migration versions: **415**
- Earliest recorded version: 20261127172531
- Latest recorded version: 20261219195128
- Commercial foundation/tenant/branch migration range 20261217180000 through 20261217410000: **0 recorded applied versions**
- Any 20261223* migration: **0 recorded applied versions**
- The two duplicate version groups currently found in the repository are not present as duplicate rows in the production ledger.

## What this means

1. The commercial migration files added to feature/maaref-commercial-platform are not recorded as applied by the production migration ledger. Do not assume a matching file means production has run it.
2. The production commercial schema and functions exist despite the ledger having no recorded commercial foundation migration versions. The live schema therefore cannot be treated as a clean replay of the current branch's commercial migration chain.
3. The observed live branch RPCs differ from the canonical branch migration: the source requires both tenant.manage_restaurants and tenant.manage_branches, while the live functions checked in the read-only audit only require the former.
4. The live license issuance RPC differs from the hardened branch proposal: it permits issuance of trialing or active licenses without requiring the tenant to be active, and its contract snapshot omits plan terms and purchase-price detail even though the license row separately stores purchased price/currency.
5. The repository has 262 migration SQL files at this audit point, while the production ledger has 415 applied versions. The source repository is not a complete one-to-one replay record of production history.
6. Repository replay preflight remains correctly blocked by duplicate migration versions, a non-versioned migration file, missing historical sources, and missing authoritative CREATE TABLE sources for 12 live courier/delivery relations. The existing preflight must not be bypassed or weakened.

## Decisions

- Do not rename historical migration files or rewrite the production migration ledger based only on the current mismatch.
- Do not mark branch migrations as applied or run migration repair.
- Do not deploy the two new hardening migrations to production yet.
- First prove the commercial-only migration chain in a disposable local Supabase instance using the documented bootstrap, then review its differences against the live catalog.
- Treat production migration provenance as an independent release blocker. A green isolated commercial test does not establish that the entire historical production schema can be reconstructed.
- Once the migration chain is proven and reviewed, require explicit approval before any production deployment.

## New branch-only hardening prepared

- 20261223130000_reassert_tenant_branch_dual_permissions.sql: reapplies the exact branch RPC definitions from the existing canonical branch migration, including both required capabilities.
- 20261223140000_harden_commercial_license_issuance.sql: requires a valid tenant lifecycle state, permits only pending licenses for pending tenants, locks tenant and plan rows during issuance, snapshots plan terms and commercial pricing, and records an explicit issuance audit event.
- commercial-license-and-branch-release-hardening-checks.sql: checks owner-only execution, both branch capabilities, tenant state, immutable terms snapshot, and audit requirements.

These files are branch-only proposals until isolated tests and the full provenance review pass. They have not been applied to production.
