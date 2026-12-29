# Maaref post-launch change and incident procedure

This procedure applies after a separately approved production launch. It does not authorize any production write, migration, merge, or deployment by itself.

## 1. Classify the change

- P0 — security exposure, cross-tenant data leak, lost/duplicated orders, payment or authorization corruption: contain first; pause only the affected workflow if safe; preserve evidence; notify the platform owner.
- P1 — core ordering, restaurant dispatch, courier assignment, booking, or login unavailable: prepare a hotfix and regression test; avoid unrelated changes.
- P2 — isolated UI defect or non-critical workflow defect: normal patch release.
- P3 — enhancement or cosmetic request: schedule into a planned release.

## 2. Standard patch path

1. Record the incident, affected route/RPC/table, time, symptoms, and a reproducible example. Never put passwords, tokens, private customer details, or full payment credentials in an issue.
2. Reproduce against a local/disposable environment using sanitized fixtures.
3. Create a focused branch from the currently deployed commit. Do not patch an old promotion branch if production has advanced.
4. Add a regression test that fails before the fix and passes after it.
5. Run JavaScript checks, relevant SQL tests, tenant-isolation tests, and the disposable migration replay when schema or RPC behavior changes.
6. Review the exact diff and confirm no unrelated migrations, permissions, secrets, or production data are included.
7. Produce a preview build and test the affected route at mobile and desktop sizes. For auth/tenant work, test two independent accounts.
8. Prepare a rollback plan. For schema changes, prefer additive/expand-and-contract migrations; do not drop or rewrite live data as a quick rollback.
9. Obtain explicit approval for merge and production deployment. Deploy the smallest safe patch.
10. Run post-deploy smoke checks and read-only monitoring. Keep the prior artifact/commit reference and migration identifiers with the incident record.

## 3. Database safeguards

- Never edit an already-applied migration to change production history; add a new forward migration.
- Do not run a migration until it has replayed on a disposable database built from the intended baseline.
- Check RLS, grants, SECURITY DEFINER search_path, tenant scoping, concurrency, idempotency, and audit behavior for every affected RPC.
- Back up and verify recovery procedures before destructive or data-transforming changes.
- A rollback for application code does not automatically reverse a database migration. Prefer a forward corrective migration when data or schema has changed.
- Never run broad REVOKE/GRANT statements without an inventory of existing access paths and regression tests for every dependent RPC/UI.

## 4. Release controls

- Separate preview/build success from production deployment.
- Keep production secrets out of browser bundles, logs, test fixtures, screenshots, and artifacts.
- Use disposable identities for automated tests; do not create test users or orders in production.
- Android changes require real-device install, sign-in, notifications, GPS/background, and end-to-end workflow acceptance before being called commercially accepted.
- Preserve an audit trail: issue, branch, commit, CI runs, reviewer, approval, deployment identifier, smoke-test result, and rollback reference.

## 5. Current candidate status

As of 2026-12-26, PR #51 is still draft/open/unmerged. The automated candidate evidence and outstanding release blockers are recorded in `FINAL_RELEASE_READINESS_2026-12-26.md`. This procedure is a post-launch operating standard, not a statement that production launch has occurred.
