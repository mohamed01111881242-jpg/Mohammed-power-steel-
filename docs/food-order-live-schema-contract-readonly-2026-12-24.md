# Food-order schema contract captured from production (read-only) — 2026-12-24

## Scope and safety

This note records catalog metadata read from the Maaref Supabase production project using SELECT-only queries. No table rows were read, no data was changed, no DDL/DML was executed, and no migration was applied. This is a schema-contract observation, **not** a recovered migration and must not be used to recreate the missing historical SQL verbatim.

## Confirmed production contract

### public.restaurant_order_items

Columns, in order:
- `id uuid not null default gen_random_uuid()`
- `request_id uuid not null`
- `restaurant_organization_id uuid not null`
- `menu_item_id uuid null`
- `item_name text not null`
- `variant_name text not null default 'السعر الأساسي'`
- `quantity integer not null`
- `unit_price_egp numeric not null`
- `addons jsonb not null default []`
- `extras_total_egp numeric not null default 0`
- `line_total_egp numeric not null`
- `created_at timestamptz not null default now()`

Constraints observed:
- quantity is 1..50; unit and extras totals are non-negative.
- addons must be a JSON array with at most 20 entries.
- item_name length is 1..160; variant_name length <=120.
- line_total_egp must equal round((unit_price_egp + extras_total_egp) * quantity, 2).
- FKs exist for request_id, restaurant_organization_id, and menu_item_id.
- Primary key is id.

Indexes observed:
- PK on id; request_id index; (restaurant_organization_id, created_at DESC) index.

RLS policies observed:
- authenticated customer INSERT requires a matching food_order service_request, targeted restaurant, requester membership and creator identity, plus restaurant account_type.
- authenticated SELECT is available to either side of the associated request (request organization or restaurant organization).
- No UPDATE or DELETE policy was returned for this table.

### public.restaurant_order_operations

Columns:
- `request_id uuid not null` (primary key)
- `restaurant_organization_id uuid not null`
- `status text not null default 'confirmed'`
- `prep_minutes integer not null default 20`
- `kitchen_note text not null default ''`
- `updated_by uuid null`
- `created_at timestamptz not null default now()`
- `updated_at timestamptz not null default now()`

Constraints observed:
- status is one of confirmed, preparing, ready.
- prep_minutes is 5..240.
- kitchen_note length <=1000.
- FKs exist for request_id, restaurant_organization_id and updated_by.
- Primary key is request_id.

Indexes observed:
- PK on request_id; (restaurant_organization_id, status, updated_at DESC) index.

RLS policies observed:
- authenticated manager read is allowed to owner/admin/manager of the restaurant or platform admin.
- No direct INSERT/UPDATE/DELETE policies were returned.

Triggers observed:
- AFTER INSERT and AFTER UPDATE both call private.notify_maaref_customer_restaurant_order_stage().

## Release implications

1. The live catalog confirms the deployed shape and several invariants, but cannot establish the original migration ordering, exact historical DDL, grants, function dependencies, or the intent of removed/renamed migrations.
2. The source files corresponding to migration ledger versions `20261213143635` and `20261214084519` remain absent from the checked repository history/branches. The branch tree contains only the recovered historical atomic-creation candidate under `supabase/recovered/`.
3. Do not synthesize replacement CREATE TABLE migrations from this note. First recover the original source from a trusted backup/archive or the original commit/tree.
4. The historical atomic checkout SQL remains review-only. It lacks payload-hash idempotency and commercial tenant/branch/license validation, and it does not match the current staged delivery lifecycle.
5. Keep checkout and courier task creation separate: checkout creates the food order; the restaurant's ready transition remains the point at which delivery handoff is initiated.
6. Before any production rollout, implement and test a new atomic checkout function against a fully isolated PostgreSQL fixture that includes the confirmed constraints, RLS behavior, relevant parent tables and current RPC contracts. Require duplicate-key/same-payload, duplicate-key/different-payload, cross-tenant, invalid branch/license, price tampering, partial failure rollback, and ready-to-delivery lifecycle tests.

## CI evidence

On commit `cb11172fd20d7fca66638bdc4bcf25e3e9112e05`, GitHub Actions run `51471741905` (Digital menu static validation, run 64) completed successfully. Its job completed the recovered atomic checkout source safety gate and the other static release gates. This is static validation only; it is not a PostgreSQL integration test and does not certify checkout as commercially ready.

## Current decision

**HOLD production migration and commercial checkout release.** Continue source recovery and isolated implementation. No changes to `main` or production data were made.


## Additional repository-history search (2026-12-24)

A second pass checked the current development branch and the available release, integration, QA, restaurant-operations, and main branch trees. None contains the original migration files for `20261213143635` or `20261214084519`. The release branch contains the previously recovered `20261219000300_atomic_food_order_creation.sql` candidate only. Path-specific commit history for the two expected migration filenames returned no commits. A commit search for `restaurant_order_operations` found commit `0a9e4f3269d4d955015144c8e8ad5a38df041ecb`, but its changed file is `restaurant.html` styling only; it does not contain database DDL. This is evidence that the available Git branches are insufficient, not proof that no external backup exists.

## Progress estimate — scoped to restaurant menu + food-order commercial release

These are engineering estimates, not a measured project-wide completion metric:
- Product/UI foundation and restaurant workspace: approximately 80% implemented.
- Database-backed checkout safety and delivery handoff: approximately 35% release-ready.
- End-to-end commercial release readiness for this path: approximately 55% complete / 45% remaining.

The 45% remaining is concentrated in high-risk gates, not cosmetic work: recover trusted schema source, implement payload-hash idempotent atomic checkout with tenant/branch/license and trusted-price validation, run isolated PostgreSQL integration and rollback tests, verify ready-to-delivery handoff, and complete real Android/customer/restaurant/courier device tests. These gates are mandatory before enabling live commercial orders. Do not interpret the UI percentage as launch readiness.


## Expanded source and release-asset sweep (2026-12-24)

A further read-only sweep checked:
- The recursive Git tree at development commit `598ad0d388b4557fb805a2af646acc8e8ac366a9`, including all tracked SQL migration paths. The tree contains neighboring restaurant migrations (including menu price options, handoff saving, delivery routing, and secure ready-state delivery), but no file matching the two missing ledger versions and no file defining either missing table by its expected migration filename.
- GitHub Actions artifact inventory across all 1,099 listed artifacts (12 pages). No artifact name indicated a database dump, schema export, migration archive, project source archive, or SQL backup.
- The available recent GitHub Releases and their visible assets; these are Android preview APK assets, not SQL/schema exports.
- Commit search for the exact migration identifiers `restaurant_order_items_snapshots` and `restaurant_order_operations_and_dashboard`; neither returned a matching commit.
- The current development commit's push workflow run `51472193664`: completed successfully. Its two deployment jobs succeeded and produced the isolated Pages preview artifact `17721603141`. This is a preview deployment, not a database migration or checkout integration test.

This expands the negative evidence to tracked tree paths, commit search, release assets, and the paginated Actions artifact inventory. It still cannot rule out an external workstation backup, private storage export, or original CI artifact that has expired or was never uploaded. The authoritative-source blocker therefore remains open.

## Preview publication note

The commercial feature branch preview is published separately under `/preview-commercial/`; the workflow explicitly excludes database/migration files from the Pages bundle and copies only the approved read-only owner preview modules. The workflow's GitHub Pages fallback URL for the digital menu manager is:
`https://mohamed01111881242-jpg.github.io/Mohammed-power-steel-/preview-commercial/digital-menu-manager.html`.
Do not interpret this browser preview as production deployment or as permission to enable live checkout.
