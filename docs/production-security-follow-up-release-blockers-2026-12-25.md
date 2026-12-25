# Production security follow-up and release blockers — 2026-12-25

## Verification snapshot
Read-only Supabase advisor snapshot observed at 2026-12-25 10:07 UTC:
- Health advisor: no findings.
- Security advisor:
  - 4 anonymous-callable SECURITY DEFINER RPCs.
  - 303 authenticated-callable SECURITY DEFINER RPCs.
  - 1 leaked-password protection warning.
  - 1 extension-in-public warning (`pg_net`).
  - 73 RLS-enabled tables without policies in advisor scope (informational).
- Performance advisor:
  - 24 multiple-permissive-policy warnings (classified separately).
  - 170 unindexed foreign keys (informational).
  - 114 unused indexes (informational).
  - 1 no-primary-key finding (requires table-specific review before action).

## Work completed on development branch
- Added an owner-only notification-send authorization proposal. The currently deployed send RPC uses `reports.read`, which is a read permission and is too broad for a broadcast/write action. The owner-only proposal preserves the full deployed function body and changes only the authorization gate to `private.is_platform_admin()`.
- Added static regression assertions that reject `reports.read` as the send authorization gate and require the SECURITY DEFINER empty search_path hardening.
- Added workflow path coverage for the new proposal.
- CI run 65 and run 66 both completed successfully; the static owner-console check passed.
- No production SQL was applied.

## RLS without policy review
A catalog-wide query found 98 RLS-enabled base tables without policies; the advisor's 73 findings are its own scoped subset. The six tables with direct anon/authenticated table grants were all managed Storage tables. Two have SQL write grants, but RLS with no policies denies row access by default. Do not alter Supabase-managed Storage policies/grants without a concrete Storage API test.
- The public feature-control table was reviewed separately: five generic feature flags only; anonymous SELECT only; no anonymous writes; no personal or credential data observed. Public read is consistent with client feature gating.

## Remaining security work that cannot safely be completed by the current connected database interface
1. **Leaked-password protection:** Supabase advisor reports it disabled. The connected Supabase tools expose database SQL, project metadata, and advisors, but no Auth security-settings mutation operation. Do not attempt to emulate Auth configuration with SQL. Enable in Supabase Dashboard → Authentication → Settings / Password Security (exact label can vary), then verify the advisor clears and test signup/password update compatibility.
2. **pg_net in public:** extension version 0.20.4 reports `extrelocatable = false`. Do not issue `ALTER EXTENSION ... SET SCHEMA`, drop/recreate the extension, or change its schema in production as a lint-only fix. A supported Supabase migration path and dependency/caller review are required first.
3. **Anonymous admin notification RPC ACL:** the dedicated revoke proposal remains unapplied. Validate all browser and server callers in an isolated environment, then apply only after regression tests.
4. **Notification staff permission model:** no active staff permission keys were returned, and the owner console has no platform-staff permission editor. Do not invent `notifications.manage` until the staff management workflow, permission catalog, and audit trail are implemented. The owner-only send proposal is the safe interim design.
5. **303 authenticated SECURITY DEFINER RPCs:** broad inventory and targeted exception scan are complete; a full adversarial, function-by-function runtime test remains outstanding. Do not blanket-revoke authenticated execution because many client workflows depend on these RPCs.
6. **Performance lint:** do not bulk-drop unused indexes or add indexes for every FK automatically. Measure production query workload and migration lock impact in a disposable database first.

## Release boundary
Production remains unchanged. Main remains unchanged. No migrations, grants, Auth settings, RLS policies, extension changes, or live pilot licenses were applied. No independent preview URL has been deployed. Commercial release remains blocked on isolated database verification, Auth password protection, atomic checkout end-to-end validation, and a safe independent preview deployment.

## Additional read-only review — primary key and notification RPC (2026-12-25)

### The single no-primary-key table
A direct catalog check narrowed the advisor's no-primary-key finding to `public.maaref_conversation_participants` only. The table currently has zero rows. It has:
- `conversation_id uuid NOT NULL`
- `user_id uuid NULL`
- `organization_id uuid NULL`
- `participant_role text NOT NULL`
- `last_read_at timestamptz NULL`
- `joined_at timestamptz NOT NULL DEFAULT now()`
- a UNIQUE constraint on `(conversation_id, user_id, participant_role)`
- a check allowing a NULL user only when `participant_role = 'platform'`.

The unique constraint does not fully substitute for a primary key because PostgreSQL permits multiple NULL values in a normal UNIQUE constraint. A possible correction needs an explicit product/data decision for platform participants (for example, whether exactly one platform participant per conversation/role is valid), followed by a migration design and isolated tests. No primary key or index was added to production.

### Notification RPC boundary
The live `admin_send_platform_notification(text, uuid, text, text, text, text, text[])` is SECURITY DEFINER with an empty search_path, but its current authorization gate is `private.has_platform_permission('reports.read')`. The owner-only proposal changes the authorization boundary to `private.is_platform_admin()`; it remains a proposal and has not been applied or runtime-tested. Before applying, compile and exercise the full function in a disposable database, including all target types, empty/NULL inputs, channel preferences, and recipient exclusions. In particular, the current validation should explicitly reject NULL `p_target_type` and NULL `p_sector` when target_type is `sector`; SQL three-valued logic can otherwise bypass a simple `NOT IN` check. Preserve the public storefront and unrelated notification RPCs.

### Foreign-key lint disposition
The 170 unindexed-FK notices remain informational, not a request to create 170 indexes. Several relate to audit/actor columns and optional history references; index choice must be based on actual filter/join workload, table size, write overhead, and lock-safe migration strategy. Do not bulk-create indexes in production. The 24 multiple-permissive-policy notices also remain individually classified; do not merge policies without proving identical access semantics.

### Notification RPC ACL snapshot
A fresh read-only privilege check confirmed that all three administrative notification RPCs currently grant EXECUTE to `anon`, `authenticated`, and `service_role`:
- `admin_list_notification_batches()`
- `admin_search_notification_recipients(text)`
- `admin_send_platform_notification(text, uuid, text, text, text, text, text[])`

All three are SECURITY DEFINER with an empty `search_path`. The ACL proposal's signatures match the live catalog, and it revokes only anonymous execution while explicitly preserving authenticated and service-role execution. This remains unapplied; browser/server caller compatibility still needs isolated verification.

## Live production schema reconciliation — read-only checkpoint (2026-12-25 13:16 UTC)

The Supabase production project was inspected using catalog/listing reads only. No DDL, DML, migration, grant, or function invocation that mutates state was performed.

### Sports booking
- Production migration history contains 415 applied migrations; the latest returned migration is 20261219195128 commercial_support_l2_scope_and_team_privacy.
- None of the proposed first-phase booking tables exist in production: booking_providers, booking_resources, booking_resource_hours, booking_resource_exceptions, booking_price_rules, booking_reservations, booking_reservation_events, or booking_notification_outbox.
- Therefore the sports booking engine, owner controls, customer booking UI, and notification dispatcher remain development-branch proposals/code only. They cannot be enabled by toggling a UI flag; a separately reviewed migration set and controlled rollout are required.
- Disposable PostgreSQL 17 run [51790723086](https://github.com/mohamed01111881242-jpg/Mohammed-power-steel-/actions/runs/51790723086) passed including customer denial of provider registration/owner decisions/exception edits, cross-tenant reservation invisibility and decision denial, idempotency, special hours, notification leases, lifecycle, and the competing-customer slot race. This is fixture validation, not production migration compatibility.

### Restaurant/menu pilot
- Production currently exposes public.restaurant_menu_items with item name/description/category, EGP price, availability/order, addons JSONB, and price_options JSONB. RLS is enabled and two policies exist: listed public menu read and restaurant manager management.
- The live table inventory returned no separate restaurant_menus or restaurant_menu_categories table. Related live tables include restaurant_operating_hours, restaurant_pickup_locations, restaurant_order_items, and restaurant_order_operations.
- The current menu schema therefore supports stored menu items/options/add-ons, but the read-only catalog does not establish a complete menu publication/branding/QR/branch-specific menu model. Those requirements need precise schema and UI reconciliation before the 30-day pilot is issued.
- restaurant_pickup_locations and restaurant_delivery_partners have RLS enabled but no direct table policies in the catalog snapshot; existing privileged RPC paths must remain the access boundary unless a specific caller test justifies changing it.
- Live restaurant order functions were inventoried read-only. No function was changed and no order was created.

### Release decision
- Keep the restaurant atomic checkout guard disabled until its dedicated pilot capability, server-side pricing, idempotency, and one-transaction order creation are validated against the actual live schema in an isolated database.
- Keep sports booking inactive until the missing booking tables and RPCs are approved, migrated through the recovered migration history, and tested with real owner/customer accounts.
- No production change, no merge to main, no license issuance, no edge-function deployment, and no public activation occurred.
### Migration-history reconciliation detail
A read-only comparison of the live Supabase migration ledger against the current development branch's supabase/migrations directory returned:
- 415 live migration ledger entries versus 220 SQL files in the branch.
- 93 exact version-and-name matches.
- 88 additional live entries whose migration name exists in the branch but whose version prefix differs.
- 234 live migration names with no same-name file in the branch.
- 39 branch migration files whose names do not appear in the live ledger.
- The live ledger's latest entry is 20261219195128; the branch directory's latest file is dated 2026-12-17.
The repository path history contains 348 commits and includes multiple migration rename/alignment/removal operations. That is a potential recovery source, but it does not itself prove that every live migration body is recoverable or that a renamed file's contents are byte-for-byte the applied SQL. Do not mass-rename, synthesize, or apply migrations from filename similarity. Recovery must map each live version to its exact historical blob or an explicitly approved source, then verify order and dependencies.

## Cross-domain verification update — 25 December 2026

The digital-menu RLS proposal, atomic checkout proposal, administrative notification ACL/owner-only guard proposals, finance idempotency and legacy void-invoice guards have now passed their disposable PostgreSQL 17 regression workflows. Booking owner/dispatcher static checks and Deno typecheck also pass; the isolated sports booking engine race/lifecycle workflow passed separately.

Live production remains unchanged. Read-only ACL inspection confirms the three administrative notification RPCs currently grant EXECUTE to anon, authenticated, and service_role. The new proposal removes anon while preserving authenticated/service_role, and the owner-only send guard rejects reports.read staff. This was proven in the disposable workflow only; production still has the anonymous grants until an approved migration is applied.

Live production also still has the tenant-linked restaurant menu write policy without a commercial license/capability predicate, and the public storefront/publication RPCs do not yet enforce tenant.digital_menu_pilot. The proposed replacement and regression passed in disposable PostgreSQL. The pilot tenant remains active but has no license and no menu/checkout pilot permissions; digital_menu and maaref_core remain in_development.

No production migration, policy, RPC, grant, license, entitlement, cron schedule, Edge Function deployment, or data write was performed. No merge or deployment occurred. main remains at 8b4b58cf3adba5b0e2ce67cdda487b2e03dabd57.


## Migration recovery checkpoint — 25 December 2026, 16:40 Cairo time

A second read-only pass checked the current branch head and historical GitHub path records:

- Code head inspected before this documentation-only checkpoint: `9a0d863b05561a3c82dd6237d137ba7bcb5ab040`; the documentation update is now at `94bd2e937db6c743e38196555ba26d3ddda875e7`. `main` remains `8b4b58cf3adba5b0e2ce67cdda487b2e03dabd57` (479 commits ahead, 0 behind after this documentation-only update).
- Production migration ledger still reports 415 applied entries; the development branch has 220 files in `supabase/migrations`, with the previously recorded exact-version/name and logical-name gaps above.
- GitHub path-history lookups returned no commits for representative missing production migrations: the commercial catalog foundation, owner-control RPCs, public tenant storefront, commercial support L2/team privacy, and admin notification center. Therefore these exact migration bodies are not recoverable from those expected repository paths/history. This does not prove that no external approved archive exists; it does prove that filename reconstruction or a mass rename would be unsafe.
- The branch's current head has no push-triggered workflow run. The latest observed passing owner-console run `51800542284` belongs to predecessor commit `69c8d8523796b2f86f77032c6af9f1a1e3a659e9`, not the current head. Do not describe the current head as CI-verified.
- The food-order workflow only triggers for a defined set of code/test paths or manual dispatch; this connector has no workflow-dispatch action. No synthetic dispatch or unverified test claim is made.

### Safe decision

Do not apply any production migration, recreate missing historical migration files from live schema guesses, toggle checkout, deploy cron/Edge Functions, or merge to `main`. Continue only with source-backed recovery from an approved archive/export or a separately reviewed schema baseline, then run the full ordered migration chain on disposable PostgreSQL 17. The five path-history checks above are evidence of a recovery gap, not permission to fabricate SQL.
