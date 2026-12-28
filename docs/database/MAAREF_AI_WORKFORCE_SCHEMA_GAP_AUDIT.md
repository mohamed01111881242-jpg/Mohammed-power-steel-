# Maaref AI Workforce — Schema Source and Safety Gap Audit

Date: 2026-12-28
Scope: repository review only. No database connection, migration, deployment, or production write was performed.

## Source comparison

Two versions of `docs/database/MAAREF_AI_WORKFORCE_SCHEMA_DRAFT.sql` were found:
- The QA branch version (blob `bace9b616dab7ab4c9f9d5cd78cad0b78f065eb8`) contains a wrapper `public.is_platform_owner()` calling `private.is_platform_admin()`, grants that wrapper only to `authenticated`, and uses `private.is_platform_admin()` in the RLS policies.
- The older `feature/maaref-ai-workforce` branch version (blob `e1cf54017c6345bfc39d34620788cbfb59c12934`) instead uses `memberships.member_role = 'owner'` as its policy condition. That is an organization-owner check, not an immutable platform-owner check, and must not be reused.

The QA version is the safer design candidate, but both files explicitly label themselves as a draft. Neither is an approved migration or evidence of production deployment.

## Confirmed schema gaps in the QA draft

1. **No idempotency model.** The seven workforce tables have no request idempotency key/ledger or unique constraint that can make retries safe. The four mutation RPCs therefore cannot yet implement durable replay protection using the present draft alone.
2. **Direct table writes can bypass audit coupling.** The draft grants authenticated users `insert, update` on tasks and `insert, update, delete` on meetings. Those permissions allow direct Data API mutation outside the required transaction-plus-audit RPC. Before activation, mutation privileges must be revoked from API roles for task/meeting state changes; only read access should remain where needed, with all mutations routed through the reviewed RPCs.
3. **Audit immutability is not explicit enough.** The draft grants audit insert only, but its policy is `FOR ALL`. The final migration should explicitly revoke UPDATE/DELETE/TRUNCATE from `PUBLIC`, `anon`, and `authenticated`, and add a regression check that audit rows cannot be changed or removed by API roles.
4. **Owner-check wrapper has no independently verified migration.** The wrapper appears inside the draft, but a separate canonical migration file for it was not found in the checked branches. The private helper's actual definition, grants, and deployed status must be recovered from canonical migration history and reconciled with the live migration ledger before any wrapper is promoted.
5. **Meeting lifecycle coverage is incomplete.** The table has timestamps and status constraints, but the draft does not provide transactional lifecycle RPCs. The Edge Function's start/complete actions must remain closed until the RPCs enforce valid transitions, compare-and-set, timestamp ordering, and atomic audit.
6. **No complete migration lineage for these seven tables was found.** The draft is the only located workforce table definition in the checked branches. It does not establish that these objects exist in production.
7. **Conversation/message writes need their own integrity review.** The current direct chat flow writes the owner message, calls the provider, writes the assistant reply, then writes audit separately. This is not one atomic transaction. It needs explicit partial-failure handling and idempotent request semantics before persistent cross-device chat is considered production-ready.

## Required changes before a database test can be authoritative

- Recover the exact canonical definitions of `private.is_platform_admin()`, relevant role grants, and the existing `auth.uid()` / RLS conventions from the approved migration chain.
- Produce a reviewed schema fixture from the QA draft only after resolving its differences from the older branch and documenting the source of truth.
- Add a dedicated idempotency table or equivalent unique request key design, with ownership and retention semantics.
- Remove direct task/meeting mutation grants and route state changes through SECURITY DEFINER RPCs with empty `search_path`, fully qualified names, explicit ACLs, and in-function authorization.
- Make audit append-only at both privilege and test levels.
- Add transaction rollback, concurrent compare-and-set, retry replay, owner/non-owner/anon, and RLS tests on disposable PostgreSQL.

## Safe next step

A PostgreSQL service in GitHub Actions is technically feasible and already used by other repository workflows, but running the current workforce draft as though it were authoritative would only test the draft against itself. First recover the exact helper/migration lineage and close the privilege/idempotency gaps. Then build the disposable fixture and tests. No Supabase paid branch/project is needed for this path.

## Release boundary

Keep `transactionalWritesReady = false`. Do not apply SQL, change production, deploy the Edge Function, enable provider inference, add API keys, or merge the draft PR until all source, security, and isolated database gates pass and separate approval is obtained.


## Verified canonical platform-owner helper — 2026-12-28

The default branch `main` contains the authoritative migration:
`supabase/migrations/20261127173046_subscription_policy_and_private_rls_helpers.sql`
(blob `616af99a7ddc382aba3594c333000999cf36798d`; migration commit `7e0f112a70669e8506ca4645b6d058c53d8850e5`).

Its canonical definition is:

```sql
create or replace function private.is_platform_admin()
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.platform_admins a
    where a.user_id = (select auth.uid()));
$$;
```

The same migration:
- revokes all execution from `PUBLIC` on the private helper;
- grants execution to `authenticated` only (not `anon`);
- sets the helper as `SECURITY DEFINER` with an empty `search_path`.

A later migration `20261129040000_lock_used_platform_owner_bootstrap.sql` revokes execution of `public.claim_platform_admin(text)` from `PUBLIC`, `anon`, and `authenticated` after the one-time bootstrap was consumed. A separate migration `20261203020000_platform_staff_permissions.sql` creates delegated staff permissions; `private.has_platform_permission(text)` includes either the immutable platform owner or a delegated staff permission, whereas `private.is_platform_admin()` checks only the `public.platform_admins` owner table. Therefore the workforce owner check must use `private.is_platform_admin()`, never the broader staff permission helper and never organization membership.

### Remaining lineage limitation

This verifies the canonical helper's definition and ACL from the repository's default-branch migration. It does **not** prove the production database currently has the same migration applied, nor does it independently recover the complete DDL/immutability protections for `public.platform_admins` and the original bootstrap function. Production ledger/runtime state must be reconciled separately before any deployment. The current workforce draft's call to `private.is_platform_admin()` is aligned with this canonical definition, but the draft remains unapproved and unapplied.


## Verified platform owner table and bootstrap lineage — 2026-12-28

The repository's ordered replay fixture
`supabase/tests/fixtures/main-replay-bootstrap/20261127172534_subscription_foundation.sql`
(blob `45c45e328d35e4ecb8d5b181df1845ad290c7803`) defines:

```sql
create table if not exists public.platform_admins (
  user_id uuid primary key references auth.users(id) on delete cascade,
  granted_at timestamptz not null default now(),
  note text
);
```

The fixture enables RLS on `public.platform_admins` and explicitly documents that there are no client-side policies; initial owner assignment was intended to be performed manually in the SQL editor after verifying the `auth.users` UUID. The table has a primary key on `user_id`, not a singleton constraint: by itself it permits more than one distinct platform-admin user. The foreign key cascades on auth-user deletion. The fixture does not define an immutability trigger or a database-level guard preventing owner-row updates/deletes by privileged roles. RLS without client policies blocks ordinary client access but is not an immutable-owner guarantee against service-role/SQL-editor operators.

A later ordered replay fixture,
`supabase/tests/fixtures/main-replay-bootstrap/20261128012926_secure_first_owner_claim.sql`,
defines a one-time `public.claim_platform_admin(text)` bootstrap path. It requires an authenticated user, checks that the owner table is empty, locks the private bootstrap row, validates a one-time hashed code and expiry, inserts the owner, and marks the code used in the same transaction. The subsequent migration
`supabase/migrations/20261129040000_lock_used_platform_owner_bootstrap.sql`
revokes execution from `PUBLIC`, `anon`, and `authenticated`, with a comment that the code was consumed and the initial owner exists. Do not copy or re-enable the bootstrap code or RPC.

### Consequences for workforce authorization and tests

- Use the verified `private.is_platform_admin()` helper for owner-only workforce controls.
- Treat `platform_admins` as the owner identity source, not `memberships.member_role='owner'` and not delegated staff permissions.
- Include negative tests for anon, ordinary authenticated users, organization owners, and delegated platform staff without owner membership.
- Include owner-positive tests and verify the fixture has exactly the intended owner test identity.
- Do not infer single-owner immutability from the current table DDL. If workforce requires immutable singleton ownership, that needs an explicitly approved, separately reviewed design; no such new protection is added here.

### Source / deployment boundary

The table DDL and one-time claim implementation above were recovered from the repository's ordered `main-replay-bootstrap` test fixtures, not from a standalone production migration that independently proves current live state. The fixture itself labels manual SQL-editor bootstrap as the original setup. The repository migration that disables the claim RPC confirms the later intended lock-down, but neither the fixture nor migration alone proves the production ledger and live ACLs at this moment. Production remains read-only and no bootstrap or owner data was changed.


## Production read-only reconciliation — 2026-12-28

Read-only inspection of the configured Maaref production project confirmed:

- Migration ledger contains `20261127172534_subscription_foundation`, `20261127173046_subscription_policy_and_private_rls_helpers`, `20261128012926_secure_first_owner_claim`, `20261129035352_lock_used_platform_owner_bootstrap`, and `20261212152517_revoke_direct_access_to_platform_admins`.
- No migration name matching AI workforce/assistant is present in the 417-entry live migration ledger.
- Live `public.platform_admins` exists with the same three columns and primary key recovered from the fixture; it currently contains two rows. No row identities were retrieved or included in this audit.
- RLS is enabled. No table policies and no user-defined triggers were found on `public.platform_admins`.
- The live table grants returned only `postgres` and `service_role`; no direct table privileges were returned for `anon` or `authenticated`.
- Live `private.is_platform_admin()` is `STABLE SECURITY DEFINER`, has an empty `search_path`, denies EXECUTE to `anon`, allows EXECUTE to `authenticated`, and denies EXECUTE to `service_role`.
- Important drift: the live helper contains an additional JWT identity allowlist predicate before checking membership in `public.platform_admins`. The repository's canonical migration definition only checks the table membership. The extra live predicate's migration source was not found in the current `main` tree; the live ledger records `20261212152517_revoke_direct_access_to_platform_admins`, but that SQL file is absent from the inspected repository tree. Do not remove or simplify the live predicate based only on the older migration source.

### Decision for workforce implementation

The production live helper is the authorization oracle for production, but the disposable test fixture must reproduce the live helper semantics only after its missing migration source is recovered from an approved repository/history source. Until then, a test that copies the older main-branch helper would not faithfully test production authorization. The live table's two rows and lack of client policies/privileges were observed without exposing identities or modifying data.

No production data, schema, privileges, functions, or migrations were changed. All queries in this reconciliation were read-only.


## Exact live helper snapshot (read-only catalog extraction)

The following body was returned by `pg_get_functiondef('private.is_platform_admin()'::regprocedure)` from the configured production database on 2026-12-28. This is a verified live catalog snapshot, **not** a recovered original migration file:

```sql
CREATE OR REPLACE FUNCTION private.is_platform_admin()
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select lower(coalesce((select auth.jwt() ->> 'email'), '')) = '<platform-owner-email>'
     and exists (
       select 1 from public.platform_admins a
       where a.user_id = (select auth.uid())
     );
$function$
```

The literal email value is intentionally redacted in this documentation copy. The live function's EXECUTE ACL was separately checked: `anon=false`, `authenticated=true`, `service_role=false`. This snapshot may be used to understand production behavior, but do not treat it as a substitute for recovering the applied migration artifact or its rationale. The workforce test fixture must not silently omit the email predicate.



## Production migration-source recovery follow-up — 2026-12-28

A read-only query of the live `supabase_migrations.schema_migrations` ledger recovered the exact recorded statement for version `20261212152517` / `revoke_direct_access_to_platform_admins`:

```sql
revoke all privileges on table public.platform_admins from anon, authenticated;
```

This migration **does not alter** `private.is_platform_admin()` and therefore does not explain the additional JWT email allowlist predicate in the live function body. A targeted read-only search across the live migration ledger for statements that create, replace, or alter `private.is_platform_admin()` returned only the canonical `20261127173046_subscription_policy_and_private_rls_helpers` definition, which checks `platform_admins.user_id = auth.uid()` without that extra predicate.

Repository history/branch review also did not locate a source file for the `20261212152517` migration in the inspected branches; its exact statement was recovered from the live ledger only. The extra predicate's origin and approval rationale remain unresolved. Do not copy the live function body into a new migration, remove the predicate, or claim a canonical source has been recovered.

The production ledger and live catalog were queried read-only. No production schema, data, privileges, functions, or migration records were changed.

## PostgreSQL CI harness discovery

The repository already contains a disposable PostgreSQL 17 GitHub Actions service in `.github/workflows/food-order-atomic-v2-isolated-check.yml`. It starts an ephemeral Postgres service, loads a test-only fixture, applies a proposal to that disposable database, and runs SQL, RLS, anonymous-denial, and concurrency tests. This provides a free CI pattern to reuse for workforce integration tests once the authoritative workforce schema and owner authorization source are resolved. Do not reuse the food-order fixture as a workforce schema substitute.


## Live owner-helper body versus canonical migration — read-only confirmation

A read-only catalog query of the production database recovered the deployed body of `private.is_platform_admin()`. The live function adds a fixed JWT-email allowlist predicate before checking the authenticated user's row in `public.platform_admins`.

The only matching canonical migration statement in the live migration ledger is version `20261127173046_subscription_policy_and_private_rls_helpers`. Its function definition checks only whether `platform_admins.user_id = auth.uid()`; it does not include the extra JWT-email predicate. The separate version `20261212152517` only revokes direct table privileges and does not alter this function.

**Finding:** the extra predicate is live database drift or an out-of-band hardening change whose approved source and rationale have not yet been recovered. This is not proof of malicious change and is not a basis to remove or replicate it. Keep it intact. Before promoting any workforce owner wrapper, recover its approval record/change provenance and add regression tests proving both the canonical admin-row check and the intended extra identity restriction.

The catalog query was read-only. No function, role, policy, grant, table, or data was modified.
