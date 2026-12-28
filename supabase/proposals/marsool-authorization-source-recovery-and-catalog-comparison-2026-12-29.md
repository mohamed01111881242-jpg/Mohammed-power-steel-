# Marsool authorization source recovery and production catalog comparison — 2026-12-29

Branch reviewed: `feat/automatic-egypt-city-boundaries-2026-12-28`
Branch base before this report: `c2d08051996c7bd519b87477beca70e7a5a5381f`
Production project inspected read-only: Maaref Platform (`llkxjglbxxsrhagjfhqx`)

## 1. Recovered canonical owner table source

The previously unresolved source was found in the tracked replay fixture:

`supabase/tests/fixtures/main-replay-bootstrap/20261127172534_subscription_foundation.sql`

Its opening DDL defines:

- `public.platform_admins.user_id uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE`
- `granted_at timestamptz NOT NULL DEFAULT now()`
- `note text` nullable
- RLS enabled on `public.platform_admins`
- Explicit source comment: no client-side policies; initial platform admins are bootstrapped manually through SQL Editor.

The fixture also contains an early public owner helper. That helper is historical source only; the deployed helper has since been hardened and moved to the private schema (see below). Do not restore the old public helper or its older security semantics.

## 2. Production catalog verification (read-only)

The live production catalog was queried using SELECT-only catalog introspection. It reports the same owner-table structure:

- Same three columns, types, nullability and `granted_at` default.
- Same primary key on `user_id`.
- Same FK to `auth.users(id)` with `ON DELETE CASCADE`.
- Same primary-key index.
- RLS enabled, not FORCE RLS.
- No row policies on `platform_admins`.
- No direct table privileges for `anon` or `authenticated`.
- Table owner is `postgres`; `service_role` has owner-level table privileges.

This closes the original-table-DDL discovery gap. It does not establish that a disposable replay at the current feature-branch HEAD has the same catalog; the latest branch still needs its own successful CI replay and catalog assertions.

## 3. Effective deployed owner and staff authorization

Production catalog inspection confirmed:

- `private.is_platform_admin()` is STABLE, SECURITY DEFINER, with an empty search_path. It requires both the configured owner identity claim and a matching row in `public.platform_admins`. The identity value is intentionally not copied into this report.
- `private.has_platform_permission(text)` is STABLE, SECURITY DEFINER, with an empty search_path. It returns true for the platform owner or an active `platform_admin_staff` row containing the requested permission.
- `public.admin_check_platform_permission(text)` is SECURITY INVOKER, with an empty search_path, and delegates to the private helper.
- Execute grants for the private helpers are limited to authenticated (and postgres as owner); the public probe is executable by authenticated and service_role as catalog-reported.
- `platform_admin_staff` is RLS-enabled and has no direct API-role table grants.

Do not conflate platform owner identity with delegated staff permissions.

## 4. Effective production organization and membership RLS

The production catalog currently reports:

### organizations
- RLS enabled, not FORCE RLS.
- Authenticated SELECT policy for organization members or platform owner.
- Separate authenticated and anon public-directory SELECT policies restricted to `is_listed = true`.
- Authenticated INSERT policy requires `created_by = auth.uid()`.
- Authenticated UPDATE policy requires owner/admin membership and enforces the same condition in WITH CHECK.
- No DELETE policy was found; despite table-level delete privilege for authenticated, RLS denies ordinary authenticated DELETE.
- Account type check currently permits the established types including `delivery_company`; no Marsool account type is present.

### memberships
- RLS enabled, not FORCE RLS.
- Authenticated INSERT policy permits only a row for the caller and only when the organization was created by that caller.
- Authenticated SELECT policy permits own membership rows or rows in organizations where caller is owner/admin.
- Authenticated UPDATE policy requires owner/admin in both USING and WITH CHECK.
- No DELETE policy was found; table-level DELETE privilege alone does not bypass RLS.
- Role constraint permits only `owner`, `admin`, `manager`, `staff`.
- Unique constraint on `(organization_id,user_id)`; FK to organization and auth user both cascade on delete.
- The live database has multiple membership triggers for quotas, courier-mode separation, operating-hours seeding and membership-code assignment. Marsool must not bypass or repurpose those triggers.

### Important branch-vs-production distinction
The feature branch contains `20261226190000_guard_membership_role_identity_updates.sql`, which adds a BEFORE UPDATE guard and a scoped role-change RPC. The production migration ledger inspected in this session does not include that migration version. Therefore this guard is branch-source behavior, not a verified deployed production control. The feature-branch replay must prove it installs and behaves as intended before Marsool depends on it.

## 5. Audit-log access

Production catalog confirms `platform_admin_audit_log`:
- RLS enabled, not FORCE RLS.
- Authenticated SELECT only, filtered by `private.is_platform_admin()`.
- No direct anon/authenticated INSERT, UPDATE or DELETE privileges.
- Service role retains privileged table access.

This proves ordinary API-client writes are blocked; it does not prove immutability against postgres/service_role operators.

## 6. What is now closed and what remains

Closed:
1. Canonical source for `platform_admins` recovered from the tracked bootstrap fixture.
2. Production owner-table catalog matches that DDL.
3. Production effective owner helper, staff helper, helper ACLs, and organization/membership RLS policies and table privileges inspected.
4. Existing organization account-type constraint confirmed; Marsool must use a separate contract and must not add a new account type.
5. Existing direct-client audit-log write denial confirmed at the privilege layer.

Still required before first Marsool migration:
1. Run the current feature-branch full disposable replay and assert the owner table, helpers, ACLs, organization/membership policies and triggers match expected catalog.
2. Resolve branch-vs-production migration drift explicitly; do not assume the branch membership-role guard is already deployed.
3. Add executable negative/positive RLS tests from the Marsool authorization matrix, including cross-company reads, company membership revocation, supervisor scope, audit client writes and contract-suspension/offer-acceptance concurrency.
4. Verify the replay fixture's owner bootstrap order and first-owner claim behavior against the recovered owner table. Never put a real owner token or identity secret into a repository fixture.

## Execution boundary

All Supabase inspection in this report was read-only catalog querying. No production DDL or data writes occurred. No Marsool migration was created or applied. No main merge or deployment occurred.
