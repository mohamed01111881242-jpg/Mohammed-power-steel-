# Supabase migration inventory (development branch)

- Repository: `mohamed01111881242-jpg/Mohammed-power-steel-`
- Branch: `feature/maaref-commercial-platform`
- Inspected: 2026-12-21
- Directory API response: 256 entries. This is an API directory listing, not proof that all migrations have been successfully applied.
- No migration was executed. No Supabase project (production or paid branch) was accessed or changed.

## Execution configuration

`supabase/config.toml` currently sets `[db.migrations].enabled = false`. Therefore the normal local migration replay is intentionally disabled. Do not flip this switch until the bootstrap sequence is proven.

`supabase/schema.sql` is a legacy bootstrap schema (public profiles/organizations/memberships/service_requests/offers/activity_log). It is not a verified, complete baseline for the current commercial schema. `supabase/seed.sql` was not found at the checked path.

## Rough filename-domain counts

الهوية والسوق والاشتراكات: 57 ملف (تصنيف اسمي تقريبي)
المطاعم والتوصيل والمندوبون: 120 ملف (تصنيف اسمي تقريبي)
الحافلات: 31 ملف (تصنيف اسمي تقريبي)
الدعم والإشعارات: 39 ملف (تصنيف اسمي تقريبي)
المنصة التجارية والمالك والوسطاء: 36 ملف (تصنيف اسمي تقريبي)
الذكاء الاصطناعي والتقارير: 10 ملف (تصنيف اسمي تقريبي)

Counts overlap because a migration can cover more than one domain. They are filename-based labels, not a semantic audit.

## Timestamp collisions / ordering review

- 20261206023000: 20261206023000_courier_delivery_ratings.sql, 20261206023000_notify_admins_on_courier_support_replies.sql
- 20261206030000: 20261206030000_courier_demand_insights.sql, 20261206030000_courier_support_chat_reliability_and_notifications.sql

Migrations sharing a timestamp prefix require an explicit deterministic ordering check. Also review legacy names without a full timestamp prefix.

## Known review blockers before local replay

1. Establish the actual baseline: determine whether `schema.sql` is applied before migrations, and whether it is compatible with the earliest migration.
2. Verify all migration files and ordering from the Git tree, including any API pagination limits; the directory listing is not a substitute for a complete recursive tree.
3. Check duplicate timestamp prefixes and migrations with identical blob content.
4. Inspect extension dependencies (including Supabase Auth, Realtime, Storage, pg_net, and private schema objects) before selecting a plain PostgreSQL service versus Supabase CLI.
5. Run the read-only privilege audit in an isolated local database, then add role-based negative/positive tests using synthetic identities and records.
6. Do not connect the owner dashboard to write operations until owner/reseller/tenant/support isolation tests pass.

## Important finding from the courier-dispatch migration

The courier dispatch migration contains SECURITY DEFINER RPCs and explicitly gates handoff detail disclosure until the assigned courier reaches the pickup-completed state. This behavior needs tests for: unrelated authenticated user, unrelated company member, assigned courier before pickup, assigned courier after pickup, and customer requester. Static inspection alone does not establish runtime security.

## Scope and safety

This inventory is documentation only. It does not modify migrations, config, database objects, RLS, grants, production data, or the main branch.
