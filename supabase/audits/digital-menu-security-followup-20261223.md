# Digital menu security follow-up — 2026-12-23

## Scope and safety
Read-only inspection of Supabase project `llkxjglbxxsrhagjfhqx` (PostgreSQL 17.12). No production schema, data, grants, policies, or settings were changed. This report is a review artifact on `feature/maaref-commercial-platform`; it is not a migration.

## Current database health and linter findings
- Supabase project status: `ACTIVE_HEALTHY`.
- Security checks returned no critical-severity findings.
- Warning: four SECURITY DEFINER functions are executable by `anon`:
  1. `public.admin_list_notification_batches()`
  2. `public.admin_search_notification_recipients(text)`
  3. `public.admin_send_platform_notification(text, uuid, text, text, text, text, text[])`
  4. `public.commercial_public_tenant_storefront(text, text)`
- The three admin notification functions currently have explicit EXECUTE grants to `anon`, `authenticated`, and `service_role` (no inherited `PUBLIC` grant was found). They include an internal `private.has_platform_permission('reports.read')` guard, but should not be callable by anonymous clients. The public storefront RPC is intentionally anonymous and must remain available subject to its publication/license checks.
- The send function checks `reports.read` rather than a dedicated send capability. Recommend changing this to a specific `notifications.send` permission after confirming the permission catalog and all callers.
- Auth leaked-password protection is disabled. This is a project Auth setting, not a SQL migration; enablement requires an owner-approved settings change.
- Linter reports 303 authenticated-executable SECURITY DEFINER functions and 24 multiple-permissive-policy cases. These are review queues, not proof of vulnerabilities; inspect each function's authorization and each policy's intended OR semantics before changing anything.
- One extension warning: `pg_net` is installed in `public`; defer schema relocation until dependencies and deployment effects are reviewed.

## Recommended remediation sequence
1. Preserve anonymous execution only for `commercial_public_tenant_storefront`.
2. Revoke `EXECUTE` from `anon` on the three admin notification RPCs; keep intended authenticated/service-role grants and verify exact UI callers.
3. Introduce/use a dedicated `notifications.send` permission for sending; keep read/list/search permissions separate. Review recipient search because it returns user email and phone.
4. Add an isolated ACL regression test proving anon cannot execute admin RPCs and can execute the public storefront RPC.
5. Review the 303 authenticated SECURITY DEFINER functions in groups by domain; do not blanket-revoke.
6. Review the 24 multiple-permissive-policy warnings for unintended policy OR widening and performance.
7. Enable leaked-password protection through the Supabase Auth settings after owner approval.

## Digital-menu public access test status
The disposable PostgreSQL suite passed in workflow run [51313059118](https://github.com/mohamed01111881242-jpg/Mohammed-power-steel-/actions/runs/51313059118). Five scripts passed: core RLS contract, proposed-policy integration against production-named synthetic tables, commercial visibility migration smoke test, admin notification anonymous-ACL smoke test, and dedicated `notifications.send` permission migration smoke test. The menu fixtures cover 11 scenarios under PostgreSQL 17 with an actual `anon` role and RLS enabled, including company-backed commercial units, active branches, inactive relationships, license/publication states and preservation of the manager policy. This remains a synthetic production-shaped contract test, not a full production-schema replay or a live anonymous REST integration test. The production migration history is four migrations behind the development branch; see `supabase/audits/commercial-production-migration-gap-20261223.md`. See `supabase/audits/digital-menu-public-access-contract-run-20261223.md` for boundaries and next gate.

## Prepared but not deployed
- A proposal-only ACL hardening script is staged at `supabase/proposed/20261223_admin_notification_anon_execute_hardening.sql`. It revokes anonymous EXECUTE from the three administrative notification RPCs while preserving the public storefront RPC and authenticated grants.
- The disposable regression test at `supabase/tests/admin-notification-anon-acl-smoke.sql` passed as part of workflow run `51313059118`; it verifies that the three admin notification RPCs lose `anon` EXECUTE, authenticated access remains, and the public storefront RPC remains executable by `anon`.
- A separate proposal at `supabase/proposed/20261223_platform_notification_send_permission.sql` adds `notifications.send` to the platform-staff allowlist and changes the send RPC guard from `reports.read` to `notifications.send`. The owner console in `admin.html` now exposes the dedicated permission and a sender preset. Its isolated SQL smoke test passed in run `51313059118`; the migration remains proposal-only and has not been applied to production.
- The send RPC still uses `reports.read` instead of a dedicated `notifications.send` capability. The live platform-staff permission allowlist currently has no `notifications.send` entry, so changing this safely requires updating the permission constraint, owner-managed permission list, and function together.

## Release boundary
No production DDL/DML, no production grants/policy changes, no migration replay against production, and no merge to `main`.
