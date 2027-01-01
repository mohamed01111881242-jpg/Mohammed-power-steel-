# Production migration reconciliation — phase 2 (2027-01-01)

## Scope
Read-only comparison of the linked production migration ledger with the current release-work branch and historical source branches. This report does not modify Supabase, apply migrations, repair migration history, or authorize deployment.

Production project: `al-maaref-platform` (`llkxjglbxxsrhagjfhqx`).
Current work branch: `feature/maaref-takata-experience-20261231`, head `7780938adafd3e705520b7c4972fab4e40ce3429`.
Compared historical refs:
- `release/maaref-clean-predeploy-20261230`, head `dc7c99692d5d336dbf894c05ef287838943edd1a`
- `recovery/restore-courier-migration-sources-20261230`, head `4c6f885290c4718a6b88e72a9aaaa94415fe8fd4`
- `feature/maaref-commercial-platform`, head `b979e0f85d822ba7c1bdaf7fbde514e3559170ae`

## Verified inventory
- Production ledger: 420 migration versions.
- Current work branch: 304 migration SQL files.
- Exact version overlap previously computed: 129.
- Production ledger entries with a same-name file candidate in current branch: 215.
- Same-name mapping is not proof of equal SQL bodies or safe replay.

## Historical source branch comparison
Current work branch vs release candidate:
- Release candidate contains 249 migration files.
- Current work branch contains 304 migration files.
- 244 files have identical filenames and Git blob IDs across both refs.
- 2 shared filenames have different blob IDs and require semantic review:
  - `20261203050000_guard_notification_dispatch_secret.sql`
  - `20261213150403_move_admin_finance_overview_to_private.sql`
- 3 release-candidate files are absent from the current work branch:
  - `20261127_directory_and_profiles.sql`
  - `20261130160000_negotiation_foundation_and_private_messages.sql`
  - `20261201290000_maaref_private_conversations.sql`

Disposition of the three release-only files based on production ledger names and current source:
1. `20261127_directory_and_profiles.sql`: appears to be an older/manual directory bootstrap candidate; production ledger contains `authenticated_public_business_directory` at version `20261127174113`. Do not restore the old file without full body/dependency comparison.
2. `20261130160000_negotiation_foundation_and_private_messages.sql`: production has the separate canonical negotiation chain (`ai_negotiation_foundation`, `tighten_negotiation_message_permissions`, `secure_negotiation_approval_and_indexes`, and `maaref_hybrid_ai_negotiation_governance`). Do not restore this older alternate migration wholesale.
3. `20261201290000_maaref_private_conversations.sql`: production ledger has the canonical version/name `20261201195426_maaref_private_conversations`, and the current branch contains that exact versioned filename. The release-only timestamped duplicate should not be reintroduced.

## Reviewed changed shared files
- `20261203050000_guard_notification_dispatch_secret.sql`: current work branch replaces reliance on cron job id 2 with lookup by the stable job name. This avoids environment-specific numeric IDs. Keep the current candidate only after replay and scheduler-behavior tests.
- `20261213150403_move_admin_finance_overview_to_private.sql`: current work branch restores the privileged function definition before moving it to the private schema, because clean replay otherwise lacks the function. This is a replay-chain repair; verify grants, function body equivalence, and private-schema access before release.

## Commercial source recovery
The commercial feature branch contains 49 migration filenames absent from the current work branch, including the 33 production ledger entries documented in `docs/COMMERCIAL_MIGRATION_SOURCE_PROVENANCE_2026-12-30.md`. The source file timestamps differ from the production ledger versions. These are source candidates only; no bulk rename or copy is approved until each SQL body is matched to the hosted version and dependency order.

The commercial feature branch also has 13 shared filenames whose blob IDs differ from the current work branch. They require individual diff and provenance review before any adoption.

## Release gate
Still blocked:
1. Exact hosted SQL-body provenance for production versions not yet recovered.
2. Review of all divergent SQL bodies and later corrective migrations.
3. Full disposable replay using a reconciled canonical chain.
4. RLS/tenant isolation and role-matrix tests against the reconciled chain.
5. A production preflight and rollback plan.
6. Separate release approval after all checks pass.

No production DDL/DML, migration push/repair, feature enablement, merge, or deployment was performed as part of this phase.
