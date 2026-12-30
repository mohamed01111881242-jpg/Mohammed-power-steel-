# Staff/support authorization hardening candidate — validation note

Date: 2026-12-30

## Candidate branch
`fix/maaref-staff-support-auth-hardening-20261230`

## Changes staged
- `supabase/migrations/20261230220000_harden_platform_staff_support_authorization.sql`
  - Normalizes `admin_set_platform_staff` to an empty `search_path`.
  - Replaces the hard-coded email predicate in `support_list_agents` with membership in `public.platform_admins`.
  - Preserves the platform permission check, active-staff filter, authenticated-only execution grants, and owner audit trail.
- `supabase/tests/platform-staff-support-auth-hardening-checks.sql`
  - Adds catalog-level assertions for owner-registry lookup, empty search paths, function grants, and audit wiring.
- `supabase/tests/platform-staff-support-auth-hardening-static.test.mjs`
  - Adds source-level contract checks for the migration and SQL regression test.
- `.github/workflows/maaref-staff-support-auth-hardening.yml`
  - Adds a narrowly scoped GitHub Actions static-contract workflow for this candidate branch and relevant PR paths.

## Validation performed
A read-back validation fetched all four candidate files from GitHub and checked:
- both SECURITY DEFINER functions specify empty `search_path`;
- support owner enumeration uses `public.platform_admins` and no hard-coded email condition;
- support listing still requires the platform support read/manage permission;
- anonymous/public execution is revoked and authenticated execution is granted;
- platform staff changes still write to `public.platform_admin_audit_log`;
- regression SQL and workflow files are present.

All nine read-back contract checks passed.

## Not yet proven
- GitHub Actions did not report a run for the latest candidate commit at the time of this check (`workflow_runs=[]`). The workflow is therefore not claimed as CI-passed.
- The SQL regression file has not yet been executed against a disposable PostgreSQL/Supabase database.
- No authenticated browser acceptance test has been performed for staff management or support agent listing.
- The migration has not been applied to production.

## Safety
No production schema, data, permissions, secrets, deployment targets, or migration ledger were changed. This branch is isolated and is not merged into PR #124.
