# Marsool authorization catalog comparison — 2026-12-29

Reviewed feature branch: `feat/automatic-egypt-city-boundaries-2026-12-28`
Reviewed repository HEAD: `c2d08051996c7bd519b87477beca70e7a5a5381f`
Production project inspected: `llkxjglbxxsrhagjfhqx`
Production access: read-only SQL catalog queries; no writes, DDL, migration execution, or data changes.

## 1. Owner identity source resolved

The original owner table definition is in the replay bootstrap fixture:

`supabase/tests/fixtures/main-replay-bootstrap/20261127172534_subscription_foundation.sql`

It defines `public.platform_admins` with:
- `user_id uuid primary key references auth.users(id) on delete cascade`
- `granted_at timestamptz not null default now()`
- nullable `note text`
- RLS enabled and explicitly no client-side policies.

The live production catalog matches the table's columns, primary key, and auth.users foreign key. Live ACL shows no direct table privileges for `anon` or `authenticated`; `postgres` and `service_role` are present. No policies were found for the table. This closes the previous DDL source gap for the owner table.

## 2. Production organization and membership RLS snapshot

Live production catalog inspection found RLS enabled (not FORCE RLS) on both `public.organizations` and `public.memberships`.

### Organizations policies
- INSERT: authenticated creator only (`created_by = auth.uid()`).
- SELECT: organization members or platform owner; a separate authenticated public-directory policy for `is_listed = true`; a separate anon public-directory policy is present.
- UPDATE: organization owner/admin only through `private.has_org_role`.
- No DELETE policy exists.

Authenticated has table-level CRUD privileges, but RLS policies constrain effective access. Service role has table privileges and bypasses RLS by normal PostgreSQL role behavior. RLS is not FORCE, so table owners/superusers are not constrained by it.

### Membership policies
- INSERT: authenticated user may insert their own membership only when they are the organization's `created_by`.
- SELECT: user may see their own membership or memberships in organizations where they have owner/admin role.
- UPDATE: organization owner/admin only, with the same scoped role condition in USING and WITH CHECK.
- No DELETE policy exists.
- The live table ACL includes SELECT for `anon`, but no anon membership SELECT policy exists, so RLS returns no rows to anon. Keep this grant/policy mismatch visible in future catalog checks rather than assuming it is harmless without testing the actual API path.

Membership constraints include unique `(organization_id,user_id)`, FK to organizations with ON DELETE CASCADE, FK to auth.users with ON DELETE CASCADE, and member_role limited to owner/admin/manager/staff.

Organization account_type remains constrained to the existing set, including `delivery_company`; no Marsool-specific type should be added.

## 3. Critical repository-vs-production migration drift

The feature branch contains migration:

`supabase/migrations/20261226190000_guard_membership_role_identity_updates.sql`

It creates `private.guard_membership_role_identity_updates()`, attaches a BEFORE UPDATE trigger to protect membership id, organization_id, user_id and member_role, and defines `public.set_organization_member_role(uuid,text)` as the scoped role-change RPC.

However, the live production migration history does NOT contain version `20261226190000`. Read-only catalog checks confirm:
- the guard function is absent;
- the guard trigger is absent;
- `set_organization_member_role(uuid,text)` is absent;
- membership UPDATE remains allowed by the owner/admin RLS policy and authenticated has table-level UPDATE privilege.

This is a production-vs-feature-branch drift finding, not permission to apply the migration. No production change was made. Before any future migration rollout, this missing version must be reconciled against the complete canonical migration history and reviewed as a separate deployment decision. Do not treat the branch's guard as active in production.

## 4. Security implications for Marsool design

1. Do not rely on general organization membership to authorize Marsool operations.
2. A company representative can be identified through the existing organization membership, but Marsool contract approval/activation remains platform-controlled.
3. Marsool must keep its own company contract, courier membership, groups, shift assignments, requests, dispatch, audit and finance records.
4. New Marsool RPCs must check the contract and membership state inside the same transaction that creates assignments or changes state.
5. Do not reuse the legacy organization membership role-change path as a Marsool authorization grant.
6. Before Marsool's first migration, test whether the intended baseline migration set includes the pending membership guard migration, and resolve its ordering/deployment status without changing production.
7. Negative tests must cover guessed UUID access across organizations, membership role escalation, direct DELETE attempts, anon membership reads, owner/staff distinction, and contract suspension racing with offer acceptance.

## 5. Current gate

The original `platform_admins` source gap is closed, and a live production RLS/ACL snapshot is documented. The membership guard migration is present on the feature branch but absent from production, so its protection must not be assumed live.

Still required before the first Marsool migration:
- replay the current feature branch from the canonical migration set and verify whether `20261226190000` is included and applied in the disposable environment;
- compare the final disposable catalog to this production snapshot and explain expected drift;
- add executable positive/negative RLS tests using non-production fixtures;
- run the suspension/acceptance and membership-revocation concurrency tests;
- ensure the replay CI is attached to the latest feature-branch commit.

## Execution boundary

This document records read-only catalog observations and repository review. It creates no database objects, performs no production writes, does not merge to main, and does not deploy anything.
