# Production Read-only Audit — 2026-12-24

## Scope and safety

This document records a read-only inspection of the active Supabase project on 2026-12-24. No SQL writes, migrations, policy changes, data edits, deployments, paid resources, or production mutations were performed.

- Supabase project: `al-maaref-platform`
- Project ref: `llkxjglbxxsrhagjfhqx`
- Database: PostgreSQL 17.12
- Project status at inspection: `ACTIVE_HEALTHY`
- Application branch reviewed: `feature/maaref-commercial-platform`
- Application commit at inspection: `dacf70f3c7cecdacff487eb64673c8f4263b2f86`

## Migration history

The live migration ledger returned **415 applied migration records**. The latest recorded version was:

- `20261219195128`
- `commercial_support_l2_scope_and_team_privacy`

This is a live database ledger count, not proof that all 415 corresponding migration source files are present in the current Git branch. Reconcile the full ledger against repository history before applying any further DDL. Do not replay applied migrations or run `supabase/schema.sql` against this project.

The existing `supabase/SETUP.md` contains a historical snapshot that says 34 migrations were recorded through 2026-11-30 and describes some later files as unapplied. That section is now stale relative to the live ledger and must not be used as the current migration status. Preserve it as historical context until a source-to-ledger reconciliation is completed.

## Security findings

Supabase's current project checks completed for security, performance, and health. The warning-level findings include:

1. **Four SECURITY DEFINER functions callable by `anon`:**
   - `public.admin_list_notification_batches()`
   - `public.admin_search_notification_recipients(text)`
   - `public.admin_send_platform_notification(text, uuid, text, text, text, text, text[])`
   - `public.commercial_public_tenant_storefront(text, text)`

2. **Three admin notification functions require hardening review.** Their inspected bodies call `private.has_platform_permission('reports.read')`, but they do not explicitly reject a null `auth.uid()` at the top of the function. The helper is designed to return false when no platform-admin permission exists, but this should be confirmed with role-level tests. The safe intended policy is to remove `anon` execution from the three admin notification RPCs while retaining the required `authenticated` execution and the internal permission checks.

3. **The public storefront RPC is a separate case.** `commercial_public_tenant_storefront(text,text)` is intentionally a public read path for published tenant menus. Do not blindly revoke `anon` from it. Review the returned fields, published/verified-host gates, tenant license checks, and abuse/rate-limit posture separately.

4. **303 SECURITY DEFINER functions are executable by `authenticated`.** This is a review queue, not proof that all 303 are vulnerable. Each function needs classification by intended caller, explicit authorization check, search_path, and required grant. Do not blanket-revoke or convert functions without tracing their actual callers and tests.

5. Other warning-level findings:
   - Leaked-password protection is disabled in Supabase Auth.
   - `pg_net` is installed in the `public` schema.
   - 24 tables have multiple permissive RLS policies for the same role/action; review for redundant policy evaluation and unintended OR-composition.

### Required security remediation sequence

- Recover the exact source migration(s) that created the three admin notification RPCs and their grants.
- Prepare a narrow, separately reviewed grant-hardening migration that revokes `EXECUTE` from `anon` on those three exact function signatures only.
- Preserve `authenticated` access only where the authenticated caller is authorized by the function's explicit server-side permission check.
- Test anonymous denial, ordinary authenticated-user denial, and authorized platform-admin success in isolated PostgreSQL/Supabase staging.
- Re-run Supabase security checks after the staging change.
- Apply to production only after explicit approval and a verified backup/rollback plan.

No corrective SQL was applied during this audit.

## Electronic menu schema snapshot

The live public-schema inventory includes these relevant tables:

- `restaurant_menu_items`
- `restaurant_order_items`
- `restaurant_order_operations`
- `restaurant_operating_hours`
- `restaurant_pickup_locations`

The inspected `restaurant_menu_items` table currently uses:
- `category` as a text field (not a separate normalized public category table in this public-schema inventory);
- `price_options` and `addons` as JSONB;
- `image_url`, `is_available`, and `display_order`.

The order-item table stores immutable item snapshots and the restaurant operations table tracks restaurant-side order status/prep information. These records do not, by themselves, prove the full owner workspace, branch workflow, QR publishing, or end-to-end order lifecycle is release-ready.

The public storefront RPC assembles active, listed restaurant menu data for a tenant whose public branding is enabled and whose license/entitlements pass its checks. This is a useful backend foundation, but it is not a complete acceptance test of the menu manager.

## Release gates still open

1. Reconcile all 415 live migration versions with exact source files and Git history.
2. Validate the three admin notification RPC grants in isolated staging; preserve the public storefront RPC intentionally.
3. Review the 303 authenticated SECURITY DEFINER functions by authorization domain, not with a blanket change.
4. Provision a free isolated PostgreSQL test harness (for example, CI PostgreSQL service container/local Supabase CLI) without creating a paid Supabase branch or touching production.
5. Restore and test the exact original menu/order migrations before adding new schema.
6. Verify owner-scoped menu CRUD, category/item/add-on/price editing, branch isolation, public publish/unpublish, QR generation, and real customer preview.
7. Verify order creation is atomic and idempotent across request + order items + delivery linkage before selling online ordering.
8. Complete real Android installation/session/notification checks. Debug APK build success is not a signed public release.

## Current verified CI result

GitHub Actions run `51463113046` completed successfully:
- seven role APK build jobs succeeded;
- combined APK preview publication succeeded;
- seven role artifacts were uploaded.

GitHub Actions run `51463307508` completed successfully:
- JavaScript syntax checks passed;
- shared market/bus auth source-contract check passed.

The auth check is a source-level guard only; it does not replace runtime cross-page/PWA/Android session acceptance. The APKs are build artifacts, not signed production releases.

## Non-negotiable safety boundary

Keep `main` and production database unchanged until:
- the source/ledger reconciliation is complete;
- staging tests pass;
- the exact production change set and rollback are reviewed;
- the user explicitly approves production application.
