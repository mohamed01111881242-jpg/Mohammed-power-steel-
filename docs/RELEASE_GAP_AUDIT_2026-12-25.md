# Maaref release-gap audit — 2026-12-25

Scope: repository and workflow inspection on `reconcile/main-dev-safety-2026-12-24`.
This is a static release-readiness audit. It does not authorize production writes, a merge to `main`, a Pages deployment, an Edge Function deployment, or a public launch.

## Verified CI evidence

- Isolated Supabase Auth/RLS workflow run `51829264615`: completed successfully. It covers signup/password login, anonymous admin denial, and isolation of its dedicated fixture rows. It is not a full policy audit of the platform schema.
- Disposable PostgreSQL migration replay run `51834452725`: completed successfully on the development branch. It replayed 419 canonical migrations plus 14 CI-only bootstraps and passed the notification-permission negative tests and owner assignment test. It is not a production migration.
- Owner console safety run `51834895635`: completed successfully, including booking Edge Function type-check, owner-console wiring, and notification-permission static assertions.
- Owner console safety run `51835076337`: completed successfully after extending the test to cover the new permission boundary SQL path.
- Food-order atomic-v2 checks run `51832388944`: completed successfully on disposable fixtures; this is not evidence that the feature is enabled for production tenants.
- Full migration-chain run `51835076349`: completed successfully after adding positive-path assertions. The assigned notification manager successfully searched the fixture recipient and sent one in-app notification inside a transaction that rolled back.
- Backup workflow static safety run `51835415927`: completed successfully. This validates the manual-only guard, Auth/Storage metadata dump coverage, privilege defaults, custom trigger/RLS extraction, archive checksums, and isolated restore ordering. It does NOT execute the external backup or restore rehearsal.
- Owner/Edge Function source-safety run `51835933161`: completed successfully, including Deno type-check of the notification dispatcher and static assertions for its service-role/project/expiry checks, auth-check endpoint, bounded queue, and conditional job claim.
- Owner/Edge Function + notification-client run `51836059390`: completed successfully. It also type-checked the dispatcher, ran `node --check` on `maaref-notifications.js`, and verified browser permission, service-worker registration, VAPID config fetch, subscription persistence, and explicit WhatsApp consent logic.
- Compared all 10 ACTIVE production Edge Functions against repository source: 9 matched exactly. `maaref-notification-dispatcher` had deployed-only security hardening (project-bound service-role JWT claims and `auth-check`); its exact deployed source was synchronized into the development branch and now passes type/static checks. No Edge Function was redeployed.

## Blocking gaps found in repository/workflow review

### 1. Backup workflow is not yet an accepted disaster-recovery proof

File: `.github/workflows/encrypted-external-backup-restore.yml`

- Manual-only; requires six repository secrets and a configured private S3-compatible bucket.
- No successful execution/restore rehearsal has been verified. The workflow remains manual and requires six repository secrets plus a private S3-compatible bucket.
- The workflow was corrected to export Auth schema records and Storage bucket/object metadata separately with `pg_dump`, excluding local-managed Auth migration/instance rows and ephemeral flow-state rows. It now preserves `service_role` default privileges while revoking target defaults only for `anon` and `authenticated`.
- These changes are still unexecuted. A real fresh local-stack restore must prove Auth users, public rows, and Storage metadata counts match before this is accepted as a recovery control.
- Exclusions remain: binary Storage object contents, Edge Function runtime/deployments and secrets, Vault secrets, project Auth/provider/SMTP configuration, custom domains/JWT/API keys, and cron job reactivation.
- Do not run this against production as a restore target. Source connection is read-only export; restore target must remain disposable.

### 2. Notifications require operational setup and device proof

File: `docs/NOTIFICATIONS_SETUP.md`

- Read-only production check: all seven `pg_cron` jobs are active; each showed successful runs in the last 24 hours. The notification dispatcher Edge Function is ACTIVE (version 11), and its cron HTTP responses were HTTP 200 in the sampled 24-hour window.
- This proves scheduler-to-function reachability, not end-user push delivery. Current aggregate data shows **0 registered push subscriptions**, 8 users with push enabled, and 0 WhatsApp-consented users; there are no pending push/WhatsApp jobs. Thus push delivery and WhatsApp delivery are not yet demonstrated.
- VAPID secrets must be verified in Supabase Edge Function secrets; the connector does not expose secret values. The cron Vault currently has the project URL and service-role secret names, but that does not prove VAPID configuration.
- Real Android background delivery has not been proven. WhatsApp remains optional and requires Meta credentials, an approved template, and explicit user consent. Do not make it a launch dependency.

### 3. Android workflows prove builds, not installed-app behavior

Files: `.github/workflows/build-android-apk.yml`, `.github/workflows/build-courier-apk.yml`

- CI APK build/signing checks do not prove installation, login, camera QR scanning, location permission behavior, background task reliability, or notification delivery on a physical device.
- Courier background location and task-alert service code exists, but must be exercised on real Android versions and tested for permission denial, battery restrictions, process restart, logout, and token expiry.
- A signed release build requires signing secrets. Do not publish a release artifact as a production app without device acceptance.

### 4. Deployment workflows have explicit production impact

Files: `.github/workflows/deploy-pages.yml`, `.github/workflows/deploy-supabase-functions.yml`

- Pages deploys from `main` and also checks out named integration/release branches. It publishes a public site; do not dispatch it as a test.
- Edge Function deployment targets project `llkxjglbxxsrhagjfhqx`. It is gated by a typed confirmation or a special commit message. Do not trigger it without a separate release approval.
- Keep the current work on the development branch. No deployment or production mutation is included in this audit.

### 5. Production database security review remains incomplete

Prior Supabase advisor evidence includes many SECURITY DEFINER functions and permissive-policy/index findings. Linter findings are review signals, not proof of vulnerabilities. The latest read-only production scan found only one anon-executable public SECURITY DEFINER RPC: `commercial_public_tenant_storefront(text,text)`, which intentionally serves active, licensed, public-enabled tenants and requires a verified custom domain when host-based lookup is used. A source scan found no `http_get/http_post/http_put/http_delete` references in public/private function definitions. The notification-permission fix (`notifications.manage`) is validated on the development branch but is NOT applied to production; production still has the old `reports.read` guards until an approved migration deployment. A targeted helper review confirmed `admin_check_platform_permission` delegates to `private.has_platform_permission` (owner or active staff permission via `auth.uid()`), `private.has_org_role` checks both organization membership and allowed role, and `private.can_access_maaref_conversation` checks conversation participation (with a separate platform-owner support path). This narrows the review, but does not replace per-RPC positive/negative tests. Each remaining exposed RPC must be checked for:
- explicit EXECUTE grants by role;
- authentication and tenant/organization ownership checks;
- fixed safe search_path and fully qualified object references;
- input validation and least-privilege behavior;
- positive and negative tests for anon, tenant A, tenant B, staff, and platform admin.

Do not bulk-revoke SECURITY DEFINER functions or drop indexes/policies based only on advisor warnings.

### 6. End-to-end product acceptance is still needed

Run separate test identities through:
- restaurant onboarding, branch creation, menu/category/item/add-on edits, public storefront and QR;
- customer food order, duplicate-submit/concurrency behavior, restaurant acceptance, courier assignment, delivery status and completion;
- booking availability, reservation, cancellation/refund or payment-free state transitions;
- owner dashboard, reseller/tenant isolation, audit trail, finance and support;
- all remaining sector templates to ensure the launch focus does not remove other Maaref activities.

Record evidence per journey: environment, test account role, exact action, expected result, observed result, and run/artifact reference.

## Safe next actions that do not require owner credentials

1. Expand isolated test coverage for real tenant-scoped RPCs and negative access cases, using only disposable local fixtures.
2. Review and repair CI-only bootstrap drift against original migration history; never substitute bootstrap stubs for production migration source.
3. Add static checks for JavaScript syntax, required app entrypoints/assets, and deployment branch guards.
4. Rework backup rehearsal only after verifying Supabase dump/restore semantics locally; keep it manual and never restore to production.
5. Produce a per-module acceptance matrix and preserve all sector code while prioritizing menu/restaurant/delivery for first commercial release.

## Latest development-branch changes

- Added `20261225193000_separate_notification_management_permission.sql`: recipient PII search and broadcast sending now require `notifications.manage`, distinct from `reports.read`; owner-managed staff assignment supports the new permission.
- Added `20261225193500_create_platform_admin_audit_log.sql`: records the existing production audit table definition in the canonical migration chain. The table columns, PK/FK, and owner-only SELECT policy were compared read-only with production metadata.
- Updated the backup workflow to include Auth records and Storage metadata in its restore rehearsal. It has not been executed because the required external storage credentials are not configured/verified.
- Read-only production migration inventory: 416 migrations are applied through `20261225181048`; the development branch had 419 canonical migrations at the time of that inventory. Four branch migrations are now pending production application: `20261225190000` (targeted restaurant notification deduplication), `20261225193000` (dedicated notification-management permission), and `20261225193500` (canonical platform-admin audit table).
- All changes remain on `reconcile/main-dev-safety-2026-12-24`. No production migration, merge to `main`, Pages deployment, Edge Function deployment, or Android release was performed.


### 7. Additional read-only SECURITY DEFINER catalog pass (2026-12-25)

A second production catalog query enumerated SECURITY DEFINER routines in `public` and `private` and checked function ACLs, schema USAGE, and per-function search_path settings:

- 330 routines in `public` and 76 in `private` were found.
- All 406 have a function-level `search_path` setting; none were missing that setting in this catalog scan.
- Exactly one public-schema routine is executable by `anon`: `commercial_public_tenant_storefront(text,text)`. Its public storefront purpose and tenant/license/domain checks were reviewed in the preceding pass.
- Eighteen `private` routines show inherited/explicit `anon EXECUTE` privilege in the function ACL check, but `anon` has no `USAGE` on schema `private`; these are not callable by anon through normal schema-qualified SQL/PostgREST access. This is a privilege-hygiene observation, not evidence of anonymous access.
- 303 public routines are executable by `authenticated`. A text-pattern heuristic marked a subset as lacking familiar auth/tenant guard tokens; this is not a vulnerability count because the check cannot understand helper calls, trigger execution context, or ownership logic. No bulk permission changes were made.

This remains a catalog-level triage, not a per-routine security audit. Next review should prioritize externally callable, state-changing RPCs and test tenant A/B, staff, owner, and anon behavior on disposable fixtures. The production database was queried read-only.


### 8. Supabase advisor refresh and RLS exposure verification (2026-12-25)

A fresh Supabase issue/advisor read completed for security, performance, and health. Health returned no findings. Current advisor findings include:

- 1 anonymous-executable SECURITY DEFINER routine: the intentional public storefront RPC `public.commercial_public_tenant_storefront(text,text)`.
- 303 authenticated-executable SECURITY DEFINER routines. This is an exposure inventory, not a count of vulnerabilities; the routines must be reviewed according to their intended caller and internal authorization checks. No blanket revoke was performed.
- Leaked-password protection is disabled. The current Supabase Free plan does not provide the Pro+ leaked-password protection setting; do not upgrade solely to clear this warning.
- `pg_net` remains installed in `public`; do not move it until extension dependencies and scheduled HTTP jobs are tested in an isolated environment.
- 24 multiple-permissive-policy findings, 170 unindexed foreign-key findings, and 114 unused-index findings. These are optimization/review candidates, not permission to merge policies or drop indexes automatically.
- 73 RLS-enabled tables without policies (26 commercial, 46 public, 1 private). A separate catalog privilege check confirmed zero of those tables have direct table grants to `anon` or `authenticated`. The `commercial` schema has no USAGE grant for either API role; the `private` schema has no USAGE for anon, and its no-policy table has no direct API grants. Therefore these advisor INFO findings do not currently demonstrate a direct PostgREST table exposure.

Remediation priority: retain the current deny-by-default boundaries; add regression tests for table grants/schema USAGE; review the 303 callable routines in smaller groups (admin, courier, restaurant/order, tenant/commercial); optimize foreign-key indexes based on workload and existing composite indexes; do not drop unused indexes until query/traffic evidence is available. No production schema, grants, or data were changed during this pass.


### 9. Focused review of owner-prefixed RPC authorization

A narrower scan of authenticated-executable public SECURITY DEFINER routines whose names begin `admin_` found three temporary-courier administration RPCs whose authorization is implemented as `auth.uid() IS NOT NULL` plus an exact owner-email comparison, rather than the shared `private.is_platform_admin()` helper:

- `admin_list_temp_courier_bookings()`
- `admin_list_temp_courier_incidents()`
- `admin_resolve_temp_courier_incident(uuid,text,text)`

The current checks are not anonymous access: they require a signed-in session and the configured owner email. However, hard-coding an email into three privileged RPCs is brittle during account-email changes and creates a separate authorization convention. Recommended follow-up: migrate these checks to the canonical platform-owner helper, add positive owner and negative non-owner tests for all three, then replay the full migration chain before any production approval. No function definition was changed in production or development during this catalog-only review.

## Release decision

**Not approved for full commercial launch yet.** The isolated Auth/RLS workflow is green, and the latest full replay run `51838197706` successfully replayed all 420 canonical migrations plus 14 test-only bootstraps, then passed both delegated notification-management and temporary-courier owner-guard regression tests. Earlier run `51835076349` also proved the positive path: an assigned notification manager searched a disposable fixture recipient and sent an in-app notification inside a transaction that rolled back. Backup recovery, production application of the four pending development migrations, the remaining RPC authorization review, operational notification setup, real-device Android/QR tests, and end-to-end acceptance remain open.


### 10. Temporary-courier admin RPC owner-guard reconciliation (2026-12-25)

Recovered the exact production definitions for:
- `admin_list_temp_courier_bookings()`
- `admin_list_temp_courier_incidents()`
- `admin_resolve_temp_courier_incident(uuid,text,text)`

The canonical source was the tracked snapshot migration `20261206140643_snapshot_missing_frontend_rpc_definitions.sql`; the live production definitions were also read-only compared against it. A development-only follow-up migration, `20261225200000_use_canonical_platform_admin_for_temp_courier_rpcs.sql`, preserves the function bodies and replaces only the hard-coded JWT email predicate with `private.is_platform_admin()`. All three use an empty fixed search_path and retain authenticated/service_role execution while denying anon and PUBLIC execution.

Added `supabase/tests/temp-courier-admin-owner-guard.sql` to assert all three functions are SECURITY DEFINER, use the canonical helper, have an empty fixed search_path, deny anon/PUBLIC, and grant authenticated/service_role. The full migration-chain workflow was updated to expect 420 canonical migrations plus 14 disposable test bootstraps (434 total) and to execute this regression test. The full replay and both regression tests were subsequently confirmed successful in workflow run `51838197706` (run number 41).

Production remains unchanged. The new migration is a fourth pending production migration; it has not been applied. No main merge or deployment was performed.


### 11. Final confirmation of 420-migration replay and owner guard (2026-12-25)

The updated full migration-chain workflow run **`51838197706` (run number 41)** completed successfully on the development branch:

- Started and stopped only the disposable local Supabase/PostgreSQL stack.
- Replayed all **420 canonical production migrations** successfully.
- Verified the expected **420 canonical migrations + 14 test-only bootstraps**.
- Passed the delegated notification-management permission boundary test.
- Passed the temporary-courier admin owner-guard test for the three reconciled RPCs.
- All workflow steps, including cleanup, completed with success.

This confirms migration replay and the two focused authorization regression tests in CI. It does not authorize or imply applying migrations to production, merging to `main`, deploying Edge Functions/Pages, or opening commercial registration. Production remains unchanged.


### 12. Commercial tenant/team isolation and full-chain confirmation (2026-12-25)

The corrected full migration-chain workflow run **`51840442998` (run number 48)** completed successfully on `reconcile/main-dev-safety-2026-12-24` at `20:03:40Z`:

- Started and stopped only the disposable local Supabase/PostgreSQL stack.
- Replayed all **420 canonical production migrations** successfully.
- Verified **420 canonical migrations + 14 test-only bootstraps**.
- Passed delegated notification-management permission boundary tests.
- Passed temporary-courier admin owner-guard tests.
- Passed RLS no-policy table-grant checks.
- Passed the commercial tenant/team isolation test, including cross-tenant dashboard/team denial, active-membership scoping, invitation acceptance by the intended invitee, and prevention of admin privilege escalation.
- Disposable stack cleanup completed successfully.

The previous tenant isolation test failure in run 47 was a test-role boundary issue: the postcondition inspection attempted to read the protected `commercial` schema while still using the `authenticated` role. The test now resets to the privileged test runner only for postcondition inspection and explicitly switches back to `authenticated` for the admin-escalation negative test. No schema grants were widened to make the test pass.

This is isolated CI evidence only. It does not establish production deployment, live tenant acceptance, Android/device behavior, backup restore readiness, or full commercial launch approval. Production remains unchanged; no merge to `main`, Pages deployment, Edge Function deployment, or production migration was performed.


### 13. Additional order, booking and browser acceptance checks (2026-12-25)

- Food-order atomic-v2 disposable PostgreSQL workflow run **51842187499** completed successfully. It covers catalog-derived pricing, restaurant authorization, direct-menu table access denial, anonymous order denial, transaction rollback, idempotent retries and concurrent duplicate submissions. This validates the proposal against disposable fixtures; the production checkout release flag remains intentionally disabled.
- Sports booking isolated PostgreSQL workflow run **51842318245** completed successfully. It compiles the booking engine, owner RPCs, availability/lock hardening, owner read scope, public privacy grants and notification outbox; regression tests cover provider setup, reservation idempotency, availability, confirmation removing the slot, cancellation reopening the slot, and a two-customer race with exactly one winner.
- Chromium entrypoint smoke coverage was expanded to desktop (1365×900) and mobile (390×844) for all eight primary entrypoints. It now records horizontal overflow, uncaught page errors, failed local requests and local HTTP 4xx/5xx asset responses.
- A focused browser regression now seeds a signed-in customer session and a disposable cart, then verifies that the restaurant checkout remains fail-closed while the atomic release flag is disabled: confirmation stays disabled, the order RPC is never called, and the cart remains in session storage.
- The validation workflow path filters now include nested static/browser tests and SQL proposal/test files so edits to those assets trigger CI. The expanded Chromium run **51842581589** completed successfully, including the signed-in checkout fail-closed scenario, zero order RPC calls and cart preservation. A subsequent run **51842585437** is re-running the same browser suite together with the final static assertions and remains in progress at the time of this update.
- These checks do not perform live order creation, production migration, main merge, Pages/Edge deployment, Android installation, camera QR scan, background push delivery or backup restore rehearsal. Production remains unchanged.


#### CI completion update

- Final expanded validation run **51842585437** completed successfully on the updated test/static-assertion revision. JavaScript syntax, all static UI/integration tests, desktop/mobile Chromium checks, local asset HTTP/error checks, checkout fail-closed browser regression, and required entrypoint checks all passed.
- Food-order atomic-v2 proposal checks run **51842585502** completed successfully after the new browser regression assertions were added.
- Owner console reconciliation safety run **51842585462** completed successfully on the same revision.
- These are development/CI results only; all production and physical-device release gates above remain open.


#### Public menu security regression completion

- Expanded Chromium run **51842950351** completed successfully. The hostile-data fixture verified that public menu brand, venue, item, description, category, options and add-ons are rendered as inert text; unsafe javascript-scheme image/logo URLs do not create image elements; invalid colors fall back to fixed safe colors; and no injected script executes.
- The first run exposed an incomplete test double: the shared notification client also reads the Supabase auth session. The browser fixture was corrected to stub `auth.getSession` and `auth.onAuthStateChange`; the product page itself rendered the hostile content safely in that first attempt, and the corrected complete run passed with no page errors.
- Food-order atomic-v2 regression run **51842892778** also completed successfully after the corrected static assertion.


#### Restaurant menu editor browser journey completion

- Chromium run **51843155558** completed successfully with an authenticated owner fixture. It opened the restaurant workspace, selected the menu tab, submitted a new item, and verified the insert was scoped to the selected restaurant organization.
- The editor correctly parsed Arabic-Indic digits and decimal separator in sizes (`٨٠٫٥` → `80.5`, `١٢٠` → `120`) and add-ons (`١٥` → `15`, `١٠` → `10`). No page errors occurred.
- Final validation run **51843159537** completed successfully with all static assertions and browser scenarios. Food-order atomic-v2 regression run **51843159508** and owner console safety run **51843159500** also completed successfully on the same revision.
- The menu editor test uses a disposable mocked client; it validates browser interaction and client-side payload construction, not persistence to the production database. Real tenant acceptance and production writes remain gated.

### 9. Fresh production advisor snapshot (2026-12-25, read-only)

The Supabase project `llkxjglbxxsrhagjfhqx` reported `ACTIVE_HEALTHY` (PostgreSQL 17.12). Security, performance, and health issue checks completed. Health returned no findings. The current advisor snapshot reports:

- Security warnings: 1 anon-executable SECURITY DEFINER RPC (the public storefront RPC), 303 authenticated-executable SECURITY DEFINER RPCs, leaked-password protection disabled, and `pg_net` installed in `public`.
- Security informational findings: 73 RLS-enabled tables without policies. This is not by itself proof of exposure; schema USAGE and table grants must be checked before classifying access.
- Performance warnings: 24 multiple-permissive-policy findings.
- Performance informational findings: 170 unindexed foreign keys, 114 unused indexes, and one table without a primary key.

No production changes were made in response to these findings. Do not bulk-revoke function grants, add/remove RLS policies, move extensions, or drop indexes from advisor counts alone. Prioritize a per-function review of externally callable state-changing RPCs, verify schema/table grants for the no-policy tables, and test tenant A/B, owner, staff, and anon boundaries on disposable identities. Enable leaked-password protection through the Auth configuration only after reviewing the account's signup/password policy and confirming the intended setting. Review the 24 policy overlaps for semantic differences before consolidating.

The QR print-invocation regression was added on the development branch in commit `ffa94c52d21b3991f06b64ce5516bb083c368999`; GitHub Actions run `51844206307` completed successfully. The browser log confirms `printInvoked: true`, the branded print preview, the published URL, the PNG filename, and zero page errors. This remains a mocked Chromium browser test, not a physical printer or phone-camera acceptance test.

### 10. RLS no-policy table grant cross-check (2026-12-25, read-only)

A direct catalog query cross-checked the advisor's no-policy warnings against schema USAGE and table privileges:

- `public`: 46 RLS-enabled tables without policies; neither `anon` nor `authenticated` had SELECT/INSERT/UPDATE/DELETE table privileges on any of those tables.
- `commercial`: 26 RLS-enabled tables without policies; the schema itself has no USAGE grant to `anon` or `authenticated`, and neither role had table privileges on those tables.
- `storage`: nine RLS-enabled tables without policies; six showed grants to API roles (four broad privileges on `buckets` and `buckets_analytics`, and SELECT on `buckets_vectors`, `s3_multipart_uploads`, `s3_multipart_uploads_parts`, and `vector_indexes`). These are Storage subsystem tables and need a targeted platform-schema/API exposure review; do not revoke or change them based on this catalog result alone.

This narrows the no-policy advisor concern for application schemas, but does not prove every view, RPC, Storage API path, or exposed-schema setting is safe. Production was read only; no grants, policies, or schema settings were changed.

### 11. Restaurant and tenant RPC targeted production review (2026-12-25, read-only)

A targeted read-only catalog/source-definition review covered the RPC names currently called by `restaurant.html`:

- Tenant dashboard, tenant membership listing, branch dashboard/create, branding update, and publication routines are SECURITY DEFINER with an empty search_path and explicit active-membership/role/scope checks. Branding changes are owner-only; publication additionally requires owner permission, a slug or verified domain, and an eligible license/entitlement.
- Restaurant order listing, dashboard metrics, pickup-location read/write, order-stage transitions, and delivery-status reads are guarded by restaurant membership/role checks and organization scoping. The delivery-status read is scoped to the restaurant's own food order.
- The public storefront is the sole anon-executable SECURITY DEFINER RPC; it requires exactly one slug or host and returns only listed restaurants with available menu items for an enabled public tenant. Custom-domain lookup requires verified-host status.
- The UI-called routines `list_restaurant_delivery_partners`, `save_restaurant_delivery_partner`, and `remove_restaurant_delivery_partner` currently have no EXECUTE privilege for `authenticated`. This may be intentional but means those partner-management actions cannot work for normal signed-in users until the intended permission model is confirmed. Do not grant execution merely to silence the warning; confirm the owner/manager workflow and add role-bound tests first.
- The atomic food-order create path remains fail-closed in the customer checkout; the production order-create release flag is disabled. The public wrapper for restaurant delivery-request creation delegates to a private SECURITY DEFINER implementation with restaurant role checks and ready-order scoping.

This was a bounded review of the restaurant/tenant RPC set, not a complete audit of all 303 authenticated-executable SECURITY DEFINER routines. No production grants or function definitions were changed.

### 12. Restaurant delivery partner RPC permission mismatch (2026-12-25)

The production catalog showed that these three SECURITY DEFINER routines had ACLs limited to `postgres` and `service_role`, with no EXECUTE for `authenticated`:

- `list_restaurant_delivery_partners(uuid)`
- `save_restaurant_delivery_partner(uuid, uuid, integer, boolean)`
- `remove_restaurant_delivery_partner(uuid, uuid)`

This contradicts the original canonical migration `20261201195401_restaurant_delivery_partners.sql`, which explicitly grants all three to `authenticated`. The UI calls all three directly from the signed-in restaurant workspace. Their definitions retain `SECURITY DEFINER`, empty `search_path`, and organization-role checks; the save routine also verifies restaurant and listed delivery-company account types.

A development-only migration `20261225210000_restore_restaurant_delivery_partner_manager_rpc_grants.sql` now restores the original permission contract: revoke from `PUBLIC` and `anon`, grant to `authenticated`. A disposable SQL regression checks the three grants, anon denial, SECURITY DEFINER, empty search_path, and role guard. It is wired into the full migration-chain workflow, updated to 421 canonical migrations plus 14 disposable bootstraps. GitHub Actions run `51845018849` had reached disposable Supabase startup at the time of this update; the replay and new assertion are not yet counted as passing. No production grants were changed.


### 13. Restaurant delivery partner and dispatch regression follow-up (2026-12-25)

- The full disposable migration-chain workflow **51845018849** completed successfully: 421 canonical migrations plus 14 test-only bootstraps, including the authenticated/anon ACL assertions for the three restaurant delivery partner RPCs. This confirms the development migration replay; it does not apply the grant repair to production.
- Restaurant partner-management Chromium journey **51846193985** completed successfully after correcting the test to open the Orders tab before interacting with its controls. The mocked owner journey loaded partners, saved a partner with priority 3 and active status, verified the restaurant organization scope, then removed the partner. No production data was changed.
- Added `supabase/tests/restaurant-delivery-dispatch-contract-static.test.mjs` to guard source-level contracts for pickup/drop-off coverage routing, partner-first dispatch, ready-order gating, courier eligibility and concurrency limits, rejection fallback, and restaurant-facing handoff privacy.
- The first run **51846530293** failed because one assertion named the wrong local PL/pgSQL variable; it was a test assertion mismatch, not a runtime SQL failure. The assertion was corrected to the actual `v_parent_stage` variable.
- Follow-up validation **51846570331** completed successfully: JavaScript syntax, repository static UI/integration tests (including the new dispatch contract test), isolated Chromium entrypoint smoke tests, and required entrypoint checks all passed.
- The new dispatch contract test is static/source-level. A complete disposable-database E2E test that seeds restaurant + partner companies + courier identities and exercises pending/accept/reject/expiry/fallback/concurrent dispatch remains open. Physical phone-camera QR, printer, background notification, and Android app acceptance also remain open. Production checkout stays disabled/fail-closed, and no production database, main branch, or deployment was changed.


### 14. Support, bookings, backup, monitoring, and release preparation (2026-12-25)

- Added supabase/tests/support-ticket-assignment-audit-regression.sql and wired it into .github/workflows/full-production-migration-chain.yml. The disposable scenario covers requester case creation/listing, public/internal message separation, staff claim and transfer, assignment-history audit rows, resolved-case reply denial, direct-table privilege denial, and owner-only platform audit-log access. The workflow dispatch for this new test has not yet completed; do not count the new test as passing until a fresh successful run is recorded.
- Existing sports booking isolated PostgreSQL workflow run 51842318245 passed provider/resource setup, availability, reservation idempotency, cancellation/confirmation availability, owner/customer tenant isolation, notification outbox behavior, and a two-customer same-slot race. This is a proposal-only isolated test. A read-only production catalog check confirms public.booking_reservations and public.booking_create_reservation(...) are absent in production; booking is not yet integrated as a live production capability.
- Existing food-order atomic-v2 proposal workflow run 51843159508 passed disposable pricing, authorization, rollback, anon-denial, RLS, and concurrency checks. The production checkout remains disabled/fail-closed.
- Backup/restore static safety workflow run 51835415927 passed. The external encrypted backup and restore rehearsal remains unexecuted and requires six GitHub Actions secrets plus a private S3-compatible bucket. The current procedure does not include binary Storage object contents, Edge Function runtime/secrets, Vault secrets, project Auth/SMTP configuration, custom-domain configuration, or cron reactivation.
- Added docs/PRODUCTION_RELEASE_RECOVERY_RUNBOOK_2026-12-25.md with release gates, backup/restore scope, monitoring signals, rollback decision paths, and explicit approval boundaries.
- Read-only production monitoring check: project status ACTIVE_HEALTHY; seven pg_cron jobs are active. In the sampled 24-hour window, no cron run was marked failed; six jobs had all sampled runs succeeded, and the free-courier dispatch job had 5,740 successes among 5,741 recorded runs with no failed run. The notification dispatcher Edge Function is ACTIVE and its sampled cron-triggered HTTP requests returned 200. This does not prove push delivery to real devices.
- The sampled PostgreSQL error events (12) were attributed to mgmt-api metadata/introspection requests and included catalog-query errors; they are not evidence by themselves of customer-facing application failures. Continue to distinguish management-plane errors from application and Edge Function errors.
- Latest Supabase issue scan still reports warnings: one intentionally public storefront SECURITY DEFINER RPC, 303 authenticated-executable SECURITY DEFINER RPCs requiring targeted authorization review, leaked-password protection disabled, pg_net in public, and 24 multiple-permissive-policy findings. Informational findings include 73 RLS-enabled tables without policies, 170 unindexed foreign keys, 114 unused indexes, and one table without a primary key. These findings are not proof that every item is exploitable; no bulk revoke or index/policy changes were made. A separate catalog query found zero SECURITY DEFINER routines in public/private without a function-level search_path setting.
- Production currently has 416 recorded migrations through 20261225181048; the development branch contains later canonical migrations. No production migration was applied.
- Deployment review: root CNAME is absent on the development branch and the Pages workflow removes CNAME from its artifact. The Pages workflow publishes from main; the Edge Function workflow requires explicit deployment confirmation or its guarded trigger. No DNS, SSL, Pages, or Edge Function changes were made. Domain ownership, DNS target, certificate state, and secret presence remain unverified.
- The newly added support regression and workflow edits are committed only on reconcile/main-dev-safety-2026-12-24. Their CI result is pending. No production database write, migration, main merge, Pages deployment, Edge Function deployment, or Android release occurred.


## Production read-only verification update — 2026-12-26

A fresh read-only catalog query against project `llkxjglbxxsrhagjfhqx` confirmed:
- Project is `ACTIVE_HEALTHY` on PostgreSQL 17.12.
- The atomic proposal RPC `public.create_food_order_atomic_v2(...)` is absent from production. The successful atomic-v2 CI tests therefore do not establish production checkout availability; keep the new atomic checkout path disabled until the proposal is reviewed, deployed under approval, and tested with real tenant identities.
- The sports booking table `public.booking_reservations` and RPC `public.booking_create_reservation(...)` are absent from production. Booking is not a live production capability despite isolated proposal test success.
- Restaurant delivery request creation, partner response, route details, and partner dispatch tables/functions are present. The catalog also contains the legacy trigger function `private.create_delivery_request_for_food_order()`, which currently returns NEW without side effects; it is not the atomic order creator.
- The public catalog shows the delivery creation RPC authenticated-only and the partner response RPC security-definer. The private dispatch helper is not directly executable by anon/authenticated. A complete live dispatch journey still has not been proven.

No production data or schema was changed. These findings are release blockers, not instructions to apply migrations automatically.


### CI evidence added 2026-12-26

- Delivery handoff/partner-dispatch static contract expansion and full JavaScript + Chromium entrypoint suite: run `51855475628`, completed successfully. The run validates source contracts and browser entrypoints; it is not a database-backed courier delivery acceptance test.
- Encrypted backup/restore static safety assertions and full JavaScript + Chromium entrypoint suite: run `51855410581`, completed successfully. This does not execute the external encrypted backup/restore rehearsal.
- Backup-only static workflow: run `51855410482`, completed successfully.


### Read-only production ACL recheck — restaurant delivery (2026-12-26)

A fresh catalog query checked EXECUTE privileges for anon, authenticated, and service_role on the restaurant delivery routines. Results:

- `public.create_restaurant_food_order_delivery_request(...)`: authenticated=true, anon=false. The public wrapper is SECURITY INVOKER; it delegates to the private SECURITY DEFINER routine, which enforces signed-in restaurant owner/admin/manager membership and an accepted order for that restaurant.
- `public.respond_external_delivery_request(...)`: authenticated=true, anon=false. Its SECURITY DEFINER body checks the caller's owner/admin/manager role in the delivery-company organization and requires an unexpired quote for acceptance.
- `private.dispatch_ready_restaurant_food_order(uuid)`: anon=false, authenticated=false, service_role=false; it is an internal helper, not a client RPC.
- `public.admin_dispatch_restaurant_food_courier(uuid)`: authenticated=true, anon=false; the function body requires platform permission `delivery.manage`.
- **Production blocker reconfirmed:** `list_restaurant_delivery_partners(uuid)`, `save_restaurant_delivery_partner(uuid,uuid,integer,boolean)`, and `remove_restaurant_delivery_partner(uuid,uuid)` all return authenticated=false and anon=false (service_role=true). The development-only grant repair migration and passing disposable tests do not repair the live production ACL. Restaurant owners therefore cannot rely on these three RPCs in production until the migration is approved and applied.

No production DDL, grants, or data were changed. Full database-backed dispatch lifecycle testing (company pending/accept/reject, valid quote, courier fallback, expiry, and concurrency) remains open; existing evidence is static plus mocked-browser only. Keep production checkout disabled/fail-closed.


### Restaurant partner response expiry and status RPC review — 2026-12-26

A read-only production catalog review confirmed that `public.restaurant_external_delivery_dispatch` has no partner response deadline/expiry column. Its fields include status, responded_at, created_at, and updated_at only. The active `maaref-expired-delivery-dispatch` cron job runs `public.process_expired_delivery_dispatches()` every 15 seconds, but the canonical worker implementation inspected in the development migration processes the legacy `delivery_courier_assignments` / `delivery_dispatch_attempts` 45-second courier offers and the legacy 30-minute accepted-company reassignment flow; it does not expire pending rows in `restaurant_external_delivery_dispatch`. A current production function-definition read attempt was unavailable, so the exact live worker body was not independently re-read in this pass. Treat partner-company pending offers as potentially unbounded until a response SLA and expiry/fallback implementation are added and tested.

The following production RPCs were also checked: `get_restaurant_food_order_delivery_status(uuid)`, `list_external_delivery_partner_requests(uuid)`, `list_restaurant_external_delivery_status(uuid)`, `respond_external_delivery_request(uuid,uuid,boolean,text)`, and `admin_dispatch_restaurant_food_courier(uuid)`. All are SECURITY DEFINER, have an empty search_path, allow authenticated execution, and deny anon execution. This confirms their ACL shape only; tenant-role guards and full behavior still require regression tests.

No production data, schema, grants, cron jobs, or function definitions were changed. A partner-response timeout must not be invented silently: align its duration with the intended commercial SLA before adding the timer and automatic fallback.


A read-only aggregate against the live production dispatch table found exactly one `pending` partner-dispatch row, created at `2026-12-14 22:38:52+00`, and it is older than 30 minutes. No row IDs, customer details, or addresses were retrieved for this check, and no status was changed. This is direct evidence that a pending partner request can remain unresolved; it must be reviewed through an approved operational workflow after the response SLA/fallback behavior is defined.


### Exact live delivery worker/body verification — 2026-12-26

A subsequent read-only query successfully retrieved the live production definitions of `public.process_expired_delivery_dispatches()`, `public.respond_external_delivery_request(...)`, and `public.get_restaurant_food_order_delivery_status(uuid)`:

- The live expiry worker explicitly processes (1) legacy company-courier 45-second offers, (2) accepted company offers that have not assigned a courier within 30 minutes, and (3) open delivery requests at the 90-minute customer deadline. It contains no query or update against `public.restaurant_external_delivery_dispatch` to expire a pending partner-company offer.
- The live partner response RPC first validates delivery-company manager membership and locks the delivery request/partner row. A rejection marks that partner rejected and re-enters the ordered dispatch helper. Acceptance requires a currently unexpired company route quote, creates an accepted offer, and cancels competing pending partner rows. The live function also invokes the free-courier-first helper before accepting a company offer; this is an important distinction from earlier migration snapshots.
- The live restaurant status RPC verifies restaurant owner/admin/manager membership, returns partner names/status and courier assignment state, and does not return customer dropoff address, phone, or contact name.
- These live definitions confirm the partner pending-expiry gap rather than merely leaving it uncertain. The current pending row noted above may remain stuck until an authorized company responds or an approved operational intervention occurs.

No production data, schema, grants, cron jobs, or function definitions were changed. Do not conflate the 30-minute accepted-company courier-assignment timeout or 90-minute customer request deadline with a partner company's initial response SLA. A separate explicit SLA is still required before implementing pending-partner expiry and fallback.


### Partner dispatch priority and live RPC ACL follow-up — 2026-12-26

A further read-only review of the live production helper and partner response routine found a second dispatch-control gap:

- `enqueue_restaurant_delivery_companies_for_route()` creates pending dispatch rows for up to 20 covered companies in one pass. The live `respond_external_delivery_request(...)` routine locks the request and the caller's own partner row and validates company membership, but it does not check whether a lower `partner_priority` company is still pending before allowing this company to accept. The current behavior is therefore concurrent partner offers, not a strictly sequential priority queue.
- On rejection, the routine calls `private.dispatch_ready_restaurant_food_order(uuid)`. The live helper attempts the free Maaref courier lane; it does not itself select and release the next pending company by priority. The comment claiming that the next eligible partner keeps priority is not implemented by that helper.
- The helper cancels pending partner rows when it offers the task to a free courier, and restores a narrowly matching cancelled row to pending when no free courier is available. This is not an expiry mechanism and does not guarantee partner priority.
- The live ACL check shows `save_delivery_route_quote(...)` is SECURITY DEFINER, has an empty search_path, and is not executable by anon/authenticated (service_role only). The client cannot invoke it directly; the trusted backend/service path must be verified as the intended quote writer.
- The restaurant delivery status/list and partner response RPCs remain authenticated-only at the ACL layer; their tenant guards must still be covered by database-backed tests.

No production schema, function, ACL, cron, or data was changed. The partner response SLA and whether partner offers are intended to be sequential or concurrent are separate product decisions. Do not implement a queue/expiry change until both semantics are agreed and regression-tested.


#### Clarification — partner priority enforcement boundary

A deeper read of the live list/status RPCs refines the finding above:

- `list_external_delivery_partner_requests(uuid)` does enforce a priority queue for the company UI: it suppresses a company's pending request while an earlier covered pending company exists.
- `list_restaurant_external_delivery_status(uuid)` reports later pending companies as `waiting_turn`.
- However, `respond_external_delivery_request(...)` does not repeat that lower-priority-pending check before accepting a caller's pending row. The queue is therefore enforced by the listing layer, but not authoritatively by the state-changing response RPC. A direct authenticated call by a later company that already has a pending row may bypass the intended order.
- The correct remediation is to add the priority/coverage predicate inside the response transaction itself, lock the relevant queue rows in a consistent order, and test simultaneous responses. This remains a development-only proposal until isolated concurrency tests pass and production deployment is separately approved.

This clarification supersedes any broad reading that the UI list itself lacks priority ordering. No production changes were made.
