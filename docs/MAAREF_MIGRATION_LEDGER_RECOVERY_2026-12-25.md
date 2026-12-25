# Production migration ledger recovery — 25 December 2026

## Source and method

The production Supabase migration ledger `supabase_migrations.schema_migrations` was queried using SELECT statements only. Its `version`, `name`, and `statements[1]` columns contain the original SQL statement for every applied migration.

Read-only checks established:
- 415 rows and 415 unique 14-digit versions.
- 0 blank or filename-unsafe names.
- 0 rows with empty or missing statements.
- Exactly one stored SQL statement per migration.
- Total stored SQL: 2,048,047 bytes.
- First version: 20261127172531.
- Last version: 20261219195128.

## Reconciliation performed on the development branch only

- Rebuilt `supabase/migrations/` from the exact SQL statements stored by production, using each row's original version and name.
- Moved 41 branch-only migration files to `supabase/pending-migrations/` so they are preserved but are not picked up by the standard Supabase migration runner.
- Removed 86 stale migration filenames whose logical names were already applied in production but whose local version prefixes differed.
- Removed 127 noncanonical old paths from the standard migration directory.
- No SQL was applied to production. No migration was executed against any database by this reconciliation.
- `main` was not changed. This commit targets only `reconcile/main-dev-safety-2026-12-24`.

## Important next gate

This restores the historical source files exactly as recorded by the production migration ledger. Before any future `db push` or deployment, run the full 415-file sequence on a disposable PostgreSQL 17 database, then review the 41 pending files separately and promote only intentionally new migrations with fresh versions after the current production head. Do not run `supabase db push` until that validation passes.


## Review of the 41 preserved branch-only migrations

The 41 files remain outside `supabase/migrations` and were not executed or promoted automatically. A read-only inventory of production objects shows that many of their capabilities already exist in production under the canonical 415-migration history:
- 16 of the representative tables named by the pending migrations already exist in production, including negotiation, restaurant menu, courier support/SOS/ratings/shifts, audit log, and unified support case tables.
- 22 representative functions from the pending set already exist in production, including offer response, request completion, courier dispatch, moderation, handoff proof, courier support, SOS, ratings, demand/earnings, shift review, restaurant delivery, and support case RPCs.
- Some live signatures differ from the pending file versions. Example: production `submit_courier_delivery_rating` accepts `p_assignment_id, p_source, p_rating, p_comment`; the pending file defines a different argument contract. Production `create_restaurant_food_order_delivery_request` also has a different signature from the older pending definition.
- The bus commute pending set defines six new bus commute tables; those table names were not found in the sampled production inventory. They remain candidates for a separate feature migration review, not part of repairing the historical 415 applied migrations.

Conclusion: these 41 files are not missing historical migration records. They are unapplied/alternate branch work, and some duplicate functionality that production already implements differently. Keeping them in `supabase/pending-migrations/` is intentional. Promote only after each file is reconciled against the live definitions, rewritten as a new forward-only migration where needed, and tested on disposable PostgreSQL.

## Disposable replay workflow diagnostics

- First attempt failed during `supabase start` while starting the full local stack; the migration replay step never ran.
- Second attempt failed before database startup because `setup-cli` could not resolve `latest` due GitHub API rate limiting.
- The workflow now pins the stable Supabase CLI version `2.122.1`, starts only the disposable local database, enables debug logs for startup/replay, and guards cleanup if CLI installation fails.
- Current retry: run `51802978219` is in progress at the database-start step. No migration replay result is available yet.


## Exact Git object verification

Beyond matching names, every SQL body was independently hashed using Git's blob SHA-1 format (`blob <byte-length>\\0<UTF-8 SQL>`). The computed hashes were compared with the 415 blob SHAs from the committed recursive Git tree:
- 415/415 exact blob hash matches.
- 0 SQL content mismatches.
- 415 canonical migration blobs in the directory.
This proves byte-for-byte identity between the SQL stored in the production ledger and the SQL files committed on the development branch, including UTF-8 content.



## Cron prerequisite found and isolated

The failed clean replay exposed a real historical external prerequisite:
- Migration `20261201200806_delivery_dispatch_background_worker` creates cron job 1 (`maaref-expired-delivery-dispatch`).
- Migration `20261202231438_guard_notification_dispatch_secret` calls `cron.alter_job(job_id := 2, ...)`.
- The production cron inventory confirms job 2 is `maaref-notification-dispatch-every-minute`, but its creation is not present in the 415-row migration ledger; it was provisioned outside that migration chain.
- A clean disposable database therefore correctly failed when job 2 did not exist.

The replay workflow now creates that one external prerequisite in a temporary, uncommitted test-only migration at version `20261202231437`, immediately before the historical guard migration. The canonical 415 SQL files remain untouched and their hashes remain exact. The workflow asserts 415 canonical records plus exactly one disposable bootstrap record (416 total). This fixture exists only inside the ephemeral CI checkout and is never sent to production.

Latest retry after this correction: `51803549663`; pending runner execution at the time of this note.


## Latest replay correction — run 51803735977

The prior run `51803549663` showed that Supabase CLI applies migrations during database startup, before the separate reset step. The first placement of the disposable cron bootstrap was therefore too late. The workflow was corrected so the temporary bootstrap migration is written immediately after `supabase init` and before `supabase db start`; its SQL uses a named dollar-quote delimiter. The workflow job timeout is capped at 20 minutes. Run `51803735977` is the current attempt; at this report update it has passed CLI installation, config generation, and creation of the temporary bootstrap, and is starting the disposable database. Replay success is not yet confirmed.


## Replay result — run 51803735977

The corrected run completed but the clean replay failed at migration `20261204003024_maaref_temp_courier_work_log_history.sql`. The failure is precise: `public.maaref_temp_courier_work_logs` does not exist when that migration creates `list_temp_courier_work_logs(uuid)`. The local database startup and temporary cron bootstrap both succeeded; the replay reached the temporary-courier work-log history migration before stopping.

This is a second historical-chain prerequisite/dependency gap, distinct from the external cron job. The failing canonical SQL is not modified. Before another replay, locate the authoritative creation SQL for `maaref_temp_courier_work_logs` from approved repository history/source and determine whether it is genuinely external provisioning or a missing predecessor in the canonical chain. Do not invent a table definition or add a guessed bootstrap. If the creation was external, add a disposable test-only fixture before the dependent migration and document the production evidence; if it was a missing historical migration, reconcile it against the production ledger before changing the canonical set. The 415/415 blob identity remains intact; full clean replay remains blocked and unverified.

## Replay follow-up — eight disposable prerequisites (25 December 2026)

The earlier replay notes above are historical snapshots; this section is the latest status and supersedes their "current attempt" wording.

The replay repeatedly exposed objects that are present in the production schema but are not created by the 415 canonical migrations. Each was checked against production using read-only catalog queries before adding a CI-only prerequisite. The workflow now provisions eight temporary objects/fixtures in its disposable checkout before database startup:
1. Notification dispatch cron job 2.
2. `maaref_temp_courier_work_logs`.
3. `courier_support_tickets` and `courier_support_messages`.
4. Baseline `admin_list_courier_shift_requests(text)` RPC.
5. `courier_shift_requests`.
6. Baseline `admin_review_courier_shift_request(uuid,text,text)` RPC.
7. Baseline `admin_list_temp_courier_bookings()` RPC.
8. `maaref_temp_courier_incidents`.

For `maaref_temp_courier_incidents`, the fixture was derived from the live production catalog: 12 columns, primary/foreign/check constraints, booking index, RLS enabled, and the participant-read policy. It is a test bootstrap only; it is not a new canonical migration and is not applied to production.

The verification step now requires exactly `415|423`: 415 canonical ledger rows and eight test-only bootstrap rows. Its label and excluded-version list were updated accordingly. The workflow file is on development branch commit `09f734c95b2f9725619914390af6f7bd33b7db37`.

The preceding run `51806637001` failed because `maaref_temp_courier_incidents` was absent in the clean database. A new run for the updated workflow has not yet been observed. A GitHub Actions dispatch attempt through the browser automation service did not start because its separate wallet balance is negative; no run was created by that attempt. The next gate is to dispatch the workflow on this branch and confirm its final verification output `415|423`.

Production remains read-only throughout this work. No merge to `main`, no production migration, no checkout activation, and no live menu/booking feature enablement occurred.


## Replay follow-up — ninth disposable prerequisite (25 December 2026)

- Run `51807219853` (commit `09f734c95b2f9725619914390af6f7bd33b7db37`) successfully started the disposable local PostgreSQL stack and replayed the canonical chain through migration `20261213000658_restrict_anonymous_public_table_column_access.sql`, then stopped at its column-level grant for `provider_reviews.moderation_status` because the column was absent in the clean replay schema.
- Read-only inspection of production `information_schema.columns` confirmed `provider_reviews.moderation_status` exists there as `text NOT NULL DEFAULT 'pending'`; read-only constraint inspection confirmed allowed values `pending`, `approved`, and `rejected`. The canonical table-creation migration `20261127234440_verified_customer_reviews_foundation.sql` does not create this column.
- Added a ninth disposable CI-only prerequisite at `20261213000657_ci_bootstrap_provider_review_moderation_status.sql` to the workflow, reproducing only that observed column/default/check before the failing migration. Canonical migration files remain unchanged. Verification target is now 415 canonical rows + 9 test-only rows = 424 total.
- Workflow change commit: `b9fd6c9f9d2264ccbedc00d94d136465dd4c3657`. No new run was visible immediately after the push; replay remains unverified until a run completes successfully.
- No production DDL/DML, migration apply, merge, or main-branch change was performed.


## Replay follow-up — tenth disposable prerequisite (25 December 2026)

- Run `51808051051` checked out commit `b9fd6c9f9d2264ccbedc00d94d136465dd4c3657`, started the disposable local PostgreSQL stack, and applied migrations through `20261213113952_secure_own_courier_rating_summary_invoker.sql`. It then failed because `public.courier_delivery_ratings` was absent in the clean replay database when that migration attempted to drop an existing policy.
- Recovered the original table/function definition from the exact repository source `supabase/pending-migrations/20261206023000_courier_delivery_ratings.sql` and verified the production table columns read-only. This migration was not part of the canonical 415 ledger rows; the source remains pending and was not promoted into the canonical migration history.
- Added that exact source as a disposable CI-only fixture at `20261206023000_ci_bootstrap_courier_delivery_ratings.sql`, before dependent canonical migrations. The workflow now excludes ten fixture versions from the canonical count and expects `415|425`. Canonical migration files and production remain untouched.
- Workflow update commit: `b629107d09008570caebd6fb6e2ff09606512dde`. No run was visible immediately after the push; this replay is not yet verified.
- No production DDL/DML, migration apply, merge, or main-branch change was performed.


## Replay follow-up — correction to the tenth fixture and run 18 (25 December 2026)

- Run 17 (`51808854545`) reached the disposable database startup stage and failed before replay. The job log identified malformed dollar-quote delimiters in the CI-only courier-rating fixture: the exact pending source uses `$$` around both function bodies, while the fixture had been rendered with single-dollar delimiters.
- Corrected only the generated fixture block in `.github/workflows/full-production-migration-chain.yml` to use the exact `$$` delimiters. Verified the committed workflow file contains two opening `as $$` delimiters and two closing `$$;` delimiters. The original pending migration and all canonical migrations remain unchanged.
- Correction commit: `4325771d6ce2a186dac624a8826da0c86b98ac30`. Run 18 (`51809252206`) was observed on the development branch and is currently in progress at disposable PostgreSQL startup; replay and final `415|425` verification are still pending.
- No production database writes, no main merge, and no deployment were performed.

## Read-only commercial/menu release gate (25 December 2026)

- Read-only inspection of `commercial.products` confirms `digital_menu` and `maaref_core` remain `in_development`.
- `commercial.business_tenants` contains the active direct tenant “الشرقاوي للكبدة” and one active branch, but `commercial.tenant_licenses` and `commercial.license_entitlements` contain no rows. No license or entitlement was issued.
- The current `restaurant_menu_items` manager policy checks restaurant membership/role but has no commercial license/entitlement predicate. Its public SELECT policy exposes available items for listed restaurants and likewise has no product entitlement gate. This means commercial menu publication must remain blocked until entitlement enforcement is implemented and tested.
- Read-only routine privilege inspection found `anon EXECUTE` on `admin_send_platform_notification`, `admin_search_notification_recipients`, and `admin_list_notification_batches`. Existing proposal SQL for anonymous revoke and owner-only send authorization is present in the development branch, but has not been applied to production.
- These findings are release blockers, not permission to mutate production. Checkout remains disabled; no live menu, notification, or licensing changes were applied.


### Clarification to the menu gate audit

A follow-up read-only inspection of the deployed function definitions confirmed that `commercial_tenant_set_publication(uuid,boolean)` and `commercial_public_tenant_storefront(text,text)` both already enforce an eligible license using `commercial.products.lifecycle_status`, license status/dates, and a positive `restaurants.max` entitlement. The storefront RPC is granted to `anon` and `authenticated` and is the intended public data path. The gap is the direct table path: `restaurant_menu_items` still grants `SELECT` to `anon`, and its public SELECT RLS policy also permits direct reads without the tenant license predicate; the manager ALL policy likewise has no license predicate. Therefore the correct hardening proposal is to route public reads through the license-gated SECURITY DEFINER storefront RPC and add license/tenant scope checks to direct authenticated menu reads and manager writes. This is a proposal-only finding; no grant or policy was changed.


### Menu direct-access hardening proposal

- Added `supabase/proposals/restaurant-menu-direct-access-license-guard-2026-12-25.sql` on the development branch. It proposes a fail-closed tenant-license helper for both linked restaurant organizations and branch organizations, revokes anonymous direct SELECT on `restaurant_menu_items`, routes anonymous storefront reads through the existing license-gated SECURITY DEFINER RPC, and requires the same eligible entitlement for authenticated customer reads and manager writes.
- This is intentionally a proposal file, not a canonical migration. It has not been applied to production and has not yet passed isolated database replay or client compatibility tests. Before approval, verify all public menu clients use the storefront RPC and run RLS tests for anon, authenticated customers, tenant managers, expired licenses, unlicensed tenants, and branch tenants.


## Replay follow-up — eleventh disposable prerequisite and run 18 failure (25 December 2026)

- Run 18 (`51809252206`) completed with failure during migration replay, after the disposable PostgreSQL startup succeeded. The exact failing statement was `ALTER FUNCTION public.list_my_courier_support_tickets() SECURITY INVOKER` in canonical migration `20261213114546_make_my_courier_support_tickets_invoker.sql`; the function did not exist in the clean replay database.
- Read-only production catalog inspection recovered the exact deployed zero-argument SQL function definition. It returns the courier's own support tickets and latest message metadata, filters by `auth.uid()`, is `STABLE`, and uses an empty search path. The definition was not guessed or edited.
- Added an eleventh disposable CI-only prerequisite at `20261213114545_ci_bootstrap_list_my_courier_support_tickets.sql`, immediately before the canonical migration that changes its security mode. The fixture reproduces the observed production definition and exists only in the ephemeral CI checkout.
- Updated the replay verification to exclude all eleven fixture versions and require exactly `415|426` (415 canonical migrations plus 11 test-only prerequisites). The 415 canonical SQL files remain unchanged.
- Workflow correction commit: `b209c08d8ff1e77b71cca1caa0b23c51eb61d786`. A new successful replay has not yet been observed; the next Actions run must finish and print `415|426` before the historical chain can be called verified.
- No production DDL/DML, no production migration apply, no main merge, and no deployment occurred.


## Replay follow-up — twelfth disposable prerequisite and run 19 failure (25 December 2026)

- Run 19 (`51811775813`) successfully started the disposable PostgreSQL database and replayed migrations through `20261213114633_make_my_platform_courier_wallet_entries_invoker.sql`. It then failed because canonical migration `20261213114703_make_my_courier_shift_requests_invoker.sql` alters `public.list_my_courier_shift_requests()`, which was absent from the clean replay baseline.
- Read-only production catalog inspection recovered the exact zero-argument SQL function definition. It returns the caller's own courier shift requests where the caller is requester or counterpart, includes the counterpart flag, orders by creation descending, limits to 50, is STABLE, and uses an empty search path.
- Added the twelfth disposable CI-only prerequisite at `20261213114650_ci_bootstrap_list_my_courier_shift_requests.sql`, before the canonical security-invoker migration. The canonical 415 files remain untouched.
- Updated verification to exclude twelve CI-only versions and require `415|427`.
- Workflow correction commit: `677ab8d7c040178ef9efc39e1d35518bece8853f`. A subsequent run must complete the replay and print `415|427` before this chain can be marked verified.
- No production DDL/DML, no production migration apply, no main merge, and no deployment occurred.


## Replay follow-up — twelfth disposable prerequisite and run 19 failure (25 December 2026)

- Run 19 (`51811775813`) successfully started disposable PostgreSQL and replayed migrations through the courier shift-request security migration, then failed because `public.list_my_courier_shift_requests()` was absent before canonical migration `20261213114703_make_my_courier_shift_requests_invoker.sql`.
- Read-only production catalog inspection recovered the exact deployed zero-argument SQL function. It returns the caller's own courier shift requests where they are requester or counterpart, includes the counterpart flag, is `STABLE`, and uses an empty search path.
- Added a twelfth CI-only replay prerequisite at `20261213114702_ci_bootstrap_list_my_courier_shift_requests.sql`, directly before the canonical invoker migration. The canonical 415 migration files remain unchanged.
- Updated the disposable replay verification to exclude twelve fixtures and require exactly `415|427`.
- Workflow correction commit: `74fe7adc003b8689d96d7b91ec0ec05b12f434d9`. A new replay result is pending and must pass the final count before the clean-chain verification is complete.
- No production DDL/DML, no production migration apply, no main merge, and no deployment occurred.


## Replay follow-up — thirteenth disposable prerequisite and run 20 failure (25 December 2026)

- Run 20 (`51814161475`) replayed the canonical chain through the temporary-courier hardening migration, then failed because `public.cancel_temp_courier_booking(uuid,text)` was absent before canonical migration `20261213125007_harden_temp_courier_and_bus_wallet_rpc_search_path.sql`.
- Read-only production catalog inspection recovered the exact deployed PL/pgSQL function definition, including its login check, row lock, requester/manager authorization, cancellation-state guards, application withdrawal, event insert, and JSON result. No function body was invented.
- The workflow already had the shift-request list fixture at version `20261213114650`; a duplicate later fixture was removed so the test-only count remains accurate.
- Added the thirteenth CI-only prerequisite at `20261213125006_ci_bootstrap_cancel_temp_courier_booking.sql`, immediately before the canonical search-path hardening migration.
- Verification now excludes thirteen fixture versions and requires `415|428`.
- Workflow correction commit: `4159a9b77074124b26df5c4a82d50568a322ed8a`. A new replay is pending; do not mark the canonical chain verified until the final count passes.
- No production DDL/DML, no production migration apply, no main merge, and no deployment occurred.


## Read-only revalidation of commercial release blockers (25 December 2026)

- Rechecked production grants and RLS without writes. `anon` still has direct `SELECT` on `public.restaurant_menu_items`; the public SELECT policy still exposes available items for listed restaurant organizations without checking a commercial menu entitlement.
- Authenticated users still have table-level SELECT/INSERT/UPDATE/DELETE grants on `restaurant_menu_items`; row-level manager policy checks membership role but does not include the commercial entitlement gate.
- `anon` still has EXECUTE on `admin_send_platform_notification`, `admin_search_notification_recipients`, and `admin_list_notification_batches`.
- The proposal files for menu direct-access license enforcement and admin notification RPC revocation remain proposal-only. These are release blockers until tested against a disposable database and explicitly approved for deployment.
- This revalidation was read-only; no production grants, policies, functions, data, or licenses were changed.


## Replay follow-up — fourteenth disposable prerequisite and run 22 failure (25 December 2026)

- Run 22 (`51821547945`) successfully started the disposable PostgreSQL stack and replayed the canonical chain through `20261213125007_harden_temp_courier_and_bus_wallet_rpc_search_path.sql`, then failed because `public.get_temp_courier_live_location(uuid)` was absent.
- Read-only production catalog inspection recovered the exact deployed function: it requires authentication, permits only the selected courier/requester/owner-admin-manager during an active checked-in shift, and returns only location samples updated within three minutes. The function body was recovered from production, not invented.
- Added the fourteenth CI-only prerequisite at `202612131250061_ci_bootstrap_get_temp_courier_live_location.sql`, ordered immediately before the canonical migration that hardens its search path.
- Updated the disposable verification to exclude fourteen fixture versions and require `415|429`.
- Workflow correction commit: `c28d349cfbcaf42f762cfe9c0d9ff05c08fc073f`. The next replay result is pending; the chain is not verified until the final count passes.
- Run 22 did not reach migration verification. No production DDL/DML, no production migration apply, no main merge, and no deployment occurred.


## Run 23 — canonical migration chain verified (25 December 2026)

- Run `51821855909` completed successfully on commit `c28d349cfbcaf42f762cfe9c0d9ff05c08fc073f`.
- Disposable PostgreSQL startup passed; the exact 415 canonical migrations replayed successfully; all fourteen CI-only prerequisites were excluded from the canonical count.
- Final verification output: `415|429` (415 canonical migrations plus fourteen disposable prerequisites).
- Disposable Supabase stack stopped successfully. This verifies clean replay of the canonical migration chain under the documented CI fixture set; it does not imply that pending proposals were deployed or that production was modified.
- No production DDL/DML, no main merge, and no deployment occurred.

## Direct menu-table license guard — isolated CI coverage added

- Added focused regression coverage for anonymous direct-table denial, licensed customer visibility, licensed tenant-owner writes, active branch inheritance, expired/unlicensed tenant denial, and cross-tenant write isolation.
- The disposable baseline policy now uses the exact production policy name so the proposal's DROP/CREATE behavior is exercised rather than leaving a duplicate permissive fixture policy.
- The menu guard proposal is applied only inside disposable PostgreSQL. No production grants or RLS policies were changed.


## Direct menu guard review refinement (25 December 2026)

- Aligned the direct-table license helper with the digital-menu pilot capability gate: active tenant, valid direct/reseller license scope, active reseller grant where applicable, positive `restaurants.max`, and `tenant.digital_menu_pilot`.
- Preserved standalone marketplace restaurant behavior; tenant-bound organizations cannot use the standalone fallback.
- Expanded disposable RLS coverage to include a valid license without digital-menu pilot permission and an available menu row on an unlicensed tenant. The direct guard runs after the digital-menu capability proposal so final policy composition is tested.
- These changes remain CI/proposal-only. Production grants, policies, functions, and data remain unchanged.


## Menu RLS regression isolation correction (25 December 2026)

- The first expanded direct-menu regression stopped at a malformed multi-row membership fixture; no production or persistent database was affected.
- Corrected the multi-row fixture and wrapped the complete test in a transaction ending with `ROLLBACK`, preventing test memberships or catalog rows from leaking into the later atomic checkout regression.
- The menu proposal and direct-table guard applied successfully in disposable PostgreSQL before the fixture syntax error. The complete suite is rerunning with corrected test isolation.


## Menu regression fixture key correction (25 December 2026)

- The direct-menu RLS suite passed, including anonymous denial, licensed customer access, licensed owner/branch writes, expired/unlicensed tenant denial, missing pilot capability denial, and cross-tenant isolation.
- The following atomic checkout regression exposed a fixture-only UUID collision: the newly added unlicensed-menu row reused an ID reserved by the existing atomic-order regression.
- Moved the unlicensed fixture row to an unused UUID. The test remains transactional and rolls back its temporary memberships and writes. No production data or schema was affected.


## Direct API boundary regression aligned with the menu license guard (25 December 2026)

- Updated the legacy anon RLS boundary test: it previously expected anonymous users to query `restaurant_menu_items` directly, which conflicts with the new license-safe design.
- It now asserts that anon has no direct SELECT grant and that direct table reads are denied, while preserving the separate order-item and delivery-handoff write-denial checks.
- Public menu delivery remains intended through the existing license-gated SECURITY DEFINER storefront RPC, not anonymous direct table access.


## Final isolated proposal suite result — run 27 (25 December 2026)

- Run `51822805480` completed successfully on commit `14616dc96f28e28f6680a6ba9dfabf16f67f5676`.
- Direct restaurant menu table license regression passed: anon direct SELECT denied; licensed customer read; licensed owner and active branch writes; expired and unlicensed tenant denial; missing digital-menu pilot capability denial; cross-tenant write isolation.
- The menu regression ran inside a transaction and rolled back its temporary memberships/catalog writes.
- Atomic order pricing/authorization/rollback regression passed; anon atomic checkout denial passed; direct API RLS boundary passed under the new no-anon-table-read rule; concurrent same-key checkout tests passed.
- Administrative notification ACL and owner-only send tests passed within the regression suite. All tests ran on disposable PostgreSQL only.
- No production grants, policies, functions, licenses, orders, or data were changed. The proposals remain un-deployed pending explicit approval and real client compatibility review.
