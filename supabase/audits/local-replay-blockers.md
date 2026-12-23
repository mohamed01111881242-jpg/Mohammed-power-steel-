# Local replay blockers — verified on development branch

Date: 2026-12-21

## Scope

Static inspection only. No migration was executed. No Supabase project, production database, paid branch, RLS policy, grant, or production record was changed.

## Verified repository facts

- A recursive Git tree for the branch head returned 506 tree entries with `truncated=false`.
- Exactly 256 SQL files are present under `supabase/migrations/`.
- Two migration-version collisions exist:
  - `20261206023000_courier_delivery_ratings.sql`
  - `20261206023000_notify_admins_on_courier_support_replies.sql`
  - `20261206030000_courier_demand_insights.sql`
  - `20261206030000_courier_support_chat_reliability_and_notifications.sql`
- These pairs share the same version prefix. A migration runner records the version, not the descriptive suffix, so the repository does not currently provide a unique version identity for each file. Treat this as a hard replay blocker until the versions are made unique and the intended order is confirmed.
- `supabase/config.toml` explicitly disables migration replay with `[db.migrations].enabled = false`.
- The config comment says the legacy bootstrap SQL must be applied before migrations.
- `supabase/schema.sql` creates the legacy core tables: profiles, organizations, memberships, service_requests, offers, and activity_log. It does not create the commercial schema.
- The first timestamped migration, `20261127173046_subscription_policy_and_private_rls_helpers.sql`, defines `private.is_platform_admin()` by querying `public.platform_admins`, and also alters policies/uses subscription tables including `public.subscription_plans`, `public.subscriptions`, and `public.subscription_payments`. Those objects are not created by the checked `supabase/schema.sql`.
- The legacy `20261127_directory_and_profiles.sql` says it is run manually after `schema.sql`; it is not a clean, complete baseline for the later migration chain.
- `supabase/seed.sql` was not found at the checked path.

## Consequence

We cannot safely enable `supabase start` migration replay or run the full chain against an empty local database yet. The current config is intentionally protective; changing it now risks a failed or partially initialized local stack and would not solve the missing baseline dependencies.

## Required next actions (development branch only)

1. Identify the intended historical baseline that creates `platform_admins`, subscription tables, and all objects referenced by the first timestamped migration. Do not infer it from production.
2. Decide whether the legacy SQL files are one-time bootstrap scripts or should become versioned migrations; document the exact order.
3. Resolve both duplicate version prefixes. Do not rename either file until the semantic order is confirmed, because the second file in each pair may replace a function created by the first.
4. Check all 256 migration files for required Supabase-managed schemas/extensions (Auth, Storage, Realtime, pg_net, vault/cron if any) and for references to objects created only by prior migrations.
5. Only then create a disposable local test baseline, replay the complete chain, and run the read-only RLS/grant audit plus synthetic-role authorization tests.

## Explicit non-actions

- No edits to migration SQL or `supabase/config.toml`.
- No production database access or mutation.
- No paid Supabase branch.
- No merge to `main`.
