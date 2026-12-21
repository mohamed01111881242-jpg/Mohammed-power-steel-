# Bootstrap dependency map — isolated local replay

**Branch:** `feature/maaref-commercial-platform`  
**Scope:** repository-source inspection only. No Supabase project was contacted and no SQL was executed.

## Confirmed bootstrap sources

The missing objects identified in the earlier replay review are not absent from the repository entirely. They are defined in a separate, manually applied bootstrap file:

| Required object | Source | Evidence |
|---|---|---|
| `public.platform_admins` | `supabase/subscriptions.sql` | `CREATE TABLE` near line 7 |
| `public.subscription_plans` | `supabase/subscriptions.sql` | `CREATE TABLE` near line 27 |
| `public.subscriptions` | `supabase/subscriptions.sql` | `CREATE TABLE` near line 63 |
| `public.subscription_payments` | `supabase/subscriptions.sql` | `CREATE TABLE` near line 88 |
| `public.profiles`, `organizations`, `memberships`, `service_requests`, `offers`, `activity_log` | `supabase/schema.sql` | Base schema declarations |
| `public.set_updated_at()`, `is_org_member()`, `has_org_role()` | `supabase/schema.sql` | Base helper functions |

The separate `database/schema.sql` is a legacy/general business schema (accounts, service_profiles, work_requests, quotations, etc.); it is **not** the Supabase marketplace bootstrap and must not be substituted for it.

## Repository-documented historical setup

`supabase/SETUP.md` explicitly says:

- `supabase/schema.sql` is for a **new Supabase project only**; do not run it on the existing production database.
- The setup history recorded 34 migrations applied in Supabase through 30 November 2026, but the current Git tree does not contain all source files corresponding to those historical records.
- Therefore a complete replay cannot safely assume that the current 256 timestamped migration files represent the whole historical database lifecycle.
- `20261127_directory_and_profiles.sql` itself says it is a one-time manual step after `schema.sql`.

The file `supabase/subscriptions.sql` separately says it must be applied **after** `supabase/schema.sql`. It creates the four missing subscription/admin tables, their RLS policies and subscription functions, and documents manual platform-owner bootstrap. Do not insert any real owner UUID in a disposable test database.

## Provisional clean-room dependency order

This is a source-derived candidate sequence, **not yet an approved executable replay plan**:

1. Start a brand-new disposable local Supabase/Postgres environment with no production credentials.
2. Apply `supabase/schema.sql` as the marketplace base schema.
3. Apply `supabase/subscriptions.sql` because it depends on `organizations`, `has_org_role()`, and `set_updated_at()` from the base schema.
4. Apply the one-time `supabase/migrations/20261127_directory_and_profiles.sql` bootstrap step only after reviewing its exact effects and checking whether later migrations supersede it.
5. Reconcile the remaining timestamped migrations against the historical 34-migration gap, duplicate timestamps, and all object dependencies before enabling automatic replay.

Do not treat step 5 as resolved: migration order and completeness remain unproven.

## Blocking issues before local replay

1. **Historical source gap:** setup documentation records 34 already-applied production migrations whose corresponding source files are not all present in the current repository. A fresh replay cannot reproduce production merely by running the visible directory.
2. **Duplicate migration versions:** the two pairs previously identified share version prefixes. Supabase migration history keys versions, so the duplicate versions need an intentional, reviewed resolution; do not rename them speculatively because later files may replace earlier function definitions.
3. **Manual bootstrap boundary:** `schema.sql`, `subscriptions.sql`, and `20261127_directory_and_profiles.sql` are not a clean, conventional timestamp-only migration chain. The local harness must encode their documented order without silently altering the source migration history.
4. **Config guard:** `supabase/config.toml` currently has `[db.migrations] enabled = false`. Keep this guard in place until the replay plan is proven.
5. **Security validation:** static SQL inspection is not an RLS test. Before any owner-dashboard write path is enabled, run isolated authenticated-user tests for anon, ordinary member, tenant owner/admin, reseller, support staff, and platform-owner roles, including negative cross-tenant access tests.
6. **No real seed identities:** platform admin bootstrap must use a synthetic local auth user only. Never copy production user IDs, customer data, credentials, or service-role keys into the test environment.

## Current conclusion

The specific missing subscription/admin tables have a repository source: `supabase/subscriptions.sql`. This resolves the earlier object-origin question, but **does not yet establish that all 256 migrations can be replayed safely**. No database was started, no migration was run, no RLS behavior was exercised, and the owner dashboard is not yet backend-connected.

## Next safe engineering step

Build a local-only replay manifest / preflight checker that records the manual bootstrap files, migration versions, duplicate versions, and historical gaps. It should fail closed before starting SQL replay if any ambiguity remains. Keep it on this feature branch and do not change `supabase/config.toml` or production.
