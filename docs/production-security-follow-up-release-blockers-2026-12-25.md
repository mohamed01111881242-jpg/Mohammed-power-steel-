# Production security follow-up and release blockers — 2026-12-25

## Verification snapshot
Read-only Supabase advisor snapshot observed at 2026-12-25 10:07 UTC:
- Health advisor: no findings.
- Security advisor:
  - 4 anonymous-callable SECURITY DEFINER RPCs.
  - 303 authenticated-callable SECURITY DEFINER RPCs.
  - 1 leaked-password protection warning.
  - 1 extension-in-public warning (`pg_net`).
  - 73 RLS-enabled tables without policies in advisor scope (informational).
- Performance advisor:
  - 24 multiple-permissive-policy warnings (classified separately).
  - 170 unindexed foreign keys (informational).
  - 114 unused indexes (informational).
  - 1 no-primary-key finding (requires table-specific review before action).

## Work completed on development branch
- Added an owner-only notification-send authorization proposal. The currently deployed send RPC uses `reports.read`, which is a read permission and is too broad for a broadcast/write action. The owner-only proposal preserves the full deployed function body and changes only the authorization gate to `private.is_platform_admin()`.
- Added static regression assertions that reject `reports.read` as the send authorization gate and require the SECURITY DEFINER empty search_path hardening.
- Added workflow path coverage for the new proposal.
- CI run 65 and run 66 both completed successfully; the static owner-console check passed.
- No production SQL was applied.

## RLS without policy review
A catalog-wide query found 98 RLS-enabled base tables without policies; the advisor's 73 findings are its own scoped subset. The six tables with direct anon/authenticated table grants were all managed Storage tables. Two have SQL write grants, but RLS with no policies denies row access by default. Do not alter Supabase-managed Storage policies/grants without a concrete Storage API test.
- The public feature-control table was reviewed separately: five generic feature flags only; anonymous SELECT only; no anonymous writes; no personal or credential data observed. Public read is consistent with client feature gating.

## Remaining security work that cannot safely be completed by the current connected database interface
1. **Leaked-password protection:** Supabase advisor reports it disabled. The connected Supabase tools expose database SQL, project metadata, and advisors, but no Auth security-settings mutation operation. Do not attempt to emulate Auth configuration with SQL. Enable in Supabase Dashboard → Authentication → Settings / Password Security (exact label can vary), then verify the advisor clears and test signup/password update compatibility.
2. **pg_net in public:** extension version 0.20.4 reports `extrelocatable = false`. Do not issue `ALTER EXTENSION ... SET SCHEMA`, drop/recreate the extension, or change its schema in production as a lint-only fix. A supported Supabase migration path and dependency/caller review are required first.
3. **Anonymous admin notification RPC ACL:** the dedicated revoke proposal remains unapplied. Validate all browser and server callers in an isolated environment, then apply only after regression tests.
4. **Notification staff permission model:** no active staff permission keys were returned, and the owner console has no platform-staff permission editor. Do not invent `notifications.manage` until the staff management workflow, permission catalog, and audit trail are implemented. The owner-only send proposal is the safe interim design.
5. **303 authenticated SECURITY DEFINER RPCs:** broad inventory and targeted exception scan are complete; a full adversarial, function-by-function runtime test remains outstanding. Do not blanket-revoke authenticated execution because many client workflows depend on these RPCs.
6. **Performance lint:** do not bulk-drop unused indexes or add indexes for every FK automatically. Measure production query workload and migration lock impact in a disposable database first.

## Release boundary
Production remains unchanged. Main remains unchanged. No migrations, grants, Auth settings, RLS policies, extension changes, or live pilot licenses were applied. No independent preview URL has been deployed. Commercial release remains blocked on isolated database verification, Auth password protection, atomic checkout end-to-end validation, and a safe independent preview deployment.
