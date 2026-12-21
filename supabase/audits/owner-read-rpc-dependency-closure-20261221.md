# Owner read RPC dependency-closure audit

Date: 2026-12-21  
Branch: `feature/maaref-commercial-platform`  
Scope: source-file inspection only. No SQL was executed, no database was started, and no production project was contacted or modified.

## Result

The five owner read RPCs have identifiable source migrations in the development branch. Their commercial-table dependencies are also represented by checked-in migrations. The read-only owner slice is therefore more complete than the overall 256-file historical migration replay baseline.

This does **not** make the slice independently replayable yet. Every RPC depends on `private.is_platform_admin()`, whose checked-in definition is in the legacy subscription-policy migration and whose table prerequisite is `public.platform_admins` from `supabase/subscriptions.sql`. The local baseline also needs the legacy `supabase/schema.sql` bootstrap and the required Supabase auth schema/functions. The repository's documented historical migration gaps and duplicate version prefixes remain separate replay blockers.

## RPC-to-source dependency map

| Owner read RPC | Function source | Commercial relations referenced | Relation source |
|---|---|---|---|
| `commercial_owner_dashboard()` | `20261217240000_commercial_portal_rpcs.sql` | `resellers`, `reseller_product_grants`, `products`, `business_tenants`, `product_plans` | `20261217180000_commercial_catalog_licensing_foundation.sql` |
| `commercial_owner_admin_directory()` | `20261217280000_commercial_owner_admin_directory.sql` | `tenant_licenses`, `products`, `product_plans`, `business_tenants`, `resellers` | `20261217180000_commercial_catalog_licensing_foundation.sql` |
| `commercial_owner_access_targets()` | `20261217330000_commercial_owner_access_policies.sql` | `resellers`, `business_tenants`, `owner_access_policies` | Foundation migration for first two; access-policy migration creates `owner_access_policies` |
| `commercial_owner_financial_dashboard()` | `20261217270000_commercial_finance_history_and_dashboards.sql` | `invoices`, `business_tenants`, `collection_reports`, `settlement_records`, `financial_ledger` | `20261217260000_commercial_financial_ledger_and_settlements.sql` creates financial relations; foundation creates tenants |
| `commercial_owner_support_dashboard()` | `20261218100000_commercial_company_support_desk.sql` | `support_staff`, `support_cases`, `business_tenants`, `resellers` | Support desk migration creates support relations; foundation creates tenants/resellers |

All five function bodies call `private.is_platform_admin()` and raise SQLSTATE `42501` when the caller is not a platform owner. The read functions are declared as SECURITY DEFINER with an empty search_path in the inspected source. This is source-level confirmation only; it is not a runtime authorization test.

## Shared authorization/bootstrap closure

1. `supabase/subscriptions.sql` creates `public.platform_admins` and the legacy `public.is_platform_admin()` function.
2. `20261127173046_subscription_policy_and_private_rls_helpers.sql` creates `private.is_platform_admin()`, which reads `public.platform_admins`; the migration revokes the legacy public helper and drops `public.is_platform_admin()`.
3. `supabase/schema.sql` is the documented legacy application bootstrap and must be applied before the timestamped migrations according to the repository setup notes.
4. Supabase's `auth.users`, `auth.uid()`, and JWT/session behavior must be provided by the isolated Supabase stack for a meaningful owner/non-owner/anonymous test.

The owner read slice therefore cannot be tested correctly by replaying only the commercial migration files and mocking the authorization helper. Doing so would bypass the exact gate the tests are intended to validate.

## Replay and safety implications

- The commercial DDL sources for the five RPC dependency sets were found in the development branch; no missing commercial table source was identified in this focused pass.
- The wider repository still has historical baseline gaps and duplicate migration-version prefixes documented by the existing replay preflight. This audit does not clear those blockers.
- The support dashboard is not equivalent to all support functionality; later support migrations modify staff scoping, privacy, and other support RPCs. Keep the full support migration chain in any eventual replay.
- The finance dashboard reads complete aggregate arrays. It must remain on-demand and must not be polled or persisted in browser storage.
- Do not manufacture a minimal schema, seed owner rows into production, or apply a partial migration set to production.
- Do not wire the HTML owner preview to live RPCs until the local/free isolated stack can replay the authoritative baseline and test anonymous, authenticated non-owner, and synthetic platform-owner identities.
- The existing Node adapter CI validates mocked client behavior only; it does not validate SQL definitions, JWT roles, RLS, or live RPC authorization.

## Next safe gate

Recover and validate the authoritative legacy bootstrap/replay order in the disposable local/free environment, without editing existing migrations. Once the complete baseline starts cleanly, create synthetic auth identities and a synthetic platform-admin record locally, then execute the five read RPCs under anon, non-owner, and owner contexts. Only after those negative and positive authorization cases pass should the frontend adapter be connected to the owner preview.


## Cross-check against the repository replay preflight

The migration directory currently contains 256 SQL files. The required `20261127_directory_and_profiles.sql` bootstrap file is present, but its presence alone does not clear the preflight.

The directory currently contains these duplicate 14-digit version groups:

- `20261206023000`: `courier_delivery_ratings.sql` and `notify_admins_on_courier_support_replies.sql`.
- `20261206030000`: `courier_demand_insights.sql` and `courier_support_chat_reliability_and_notifications.sql`.

The existing fail-closed preflight also requires authoritative CREATE TABLE sources for ten live platform courier relations. The prior source reconciliation found no authoritative CREATE TABLE source for those ten relations in the checked-in bootstrap/migration set. The affected relations are:

- `platform_courier_profiles`
- `platform_courier_presence`
- `platform_courier_response_metrics`
- `platform_courier_operating_hours`
- `platform_courier_leave_requests`
- `platform_courier_wallet_ledger`
- `platform_courier_payout_requests`
- `platform_delivery_assignments`
- `platform_delivery_dispatch_attempts`
- `platform_delivery_events`

The repository setup guide also records 34 historical migrations as previously applied, while warning that the complete source history is not present/verified in the current Git tree. This is why the migration replay gate remains blocked even though the owner-read commercial relation sources were found.

No preflight script was executed in this pass: GitHub source inspection is not a local runtime, and no database replay was attempted.


## Five-step historical source recovery pass

### Step 1 — Branch inventory

Inspected the repository's available Maaref, release, integration, QA, admin-workspace, and courier-architecture branches. Relevant historical heads included:

- `architecture/courier-admin-organization` — `f0612412957e85625044522b25e19224f47986f3`
- `integration/maaref-release` — `ccd2212905d72fe74475eeb411c7b591d3ddd19b`
- `qa/maaref-release-validation` — `dbff828a98fe84d0547f741abd366cfc88ecdda6`
- `release/maaref-launch-2026-12-19` — `16084de55c2e9139c2c68247c0297b07dcb6899b`
- `feature/maaref-admin-workspaces` — `4209da8ab1559476178233c9abeb2189bbc82146`
- `feature/maaref-commercial-platform` — current development branch

The courier-architecture branch has 221 SQL files in its Supabase tree. The release/integration/QA branches contain earlier or narrower snapshots. None of the inspected tree inventories exposed a migration named as the missing platform-courier schema source.

### Step 2 — Original courier DDL recovered

The courier-architecture branch contains authoritative original DDL for the organization-based courier flow:

- `20261201210000_delivery_courier_dispatch.sql`: `delivery_courier_presence`, `delivery_courier_assignments`, `delivery_assignment_events`.
- `20261201220000_courier_dispatch_accountability.sql`: `delivery_dispatch_attempts`, `courier_reliability_events`, and delivery-company ledger.
- `20261201240000_courier_leave_wallet_incentives.sql`: `courier_leave_requests`, `courier_wallet_ledger`, `courier_payout_requests`.
- `20261201250000_courier_hours_compensation_settlement.sql`: `courier_operating_hours` and related compensation/settlement relations.

These are real checked-in source files, not inferred schema. They describe the older company/organization courier workflow.

### Step 3 — Platform-specific migration chain checked

The later platform-specific migrations reference the missing `public.platform_*` relations, but the inspected files alter policies, grants, or functions rather than creating the tables. Examples:

- `20261213114210_secure_platform_courier_profile_self_read_invoker.sql` changes policies and column grants on `platform_courier_profiles` and `platform_courier_presence`.
- `20261213114800_make_my_platform_courier_hours_invoker.sql` changes policy/grants on `platform_courier_operating_hours`.
- `20261213115200_make_platform_courier_leave_requests_invoker.sql` changes policy/grants on `platform_courier_leave_requests`.
- `20261213115800_make_my_platform_courier_payouts_invoker.sql` changes policy/grants on `platform_courier_payout_requests`.
- `20261213120000_make_my_platform_courier_wallet_entries_invoker.sql` changes policy/grants on `platform_courier_wallet_ledger`.
- `20261213190000_fix_platform_courier_dispatch_acceptance_sequence.sql` references `platform_delivery_assignments`, `platform_delivery_dispatch_attempts`, and `platform_delivery_events` as existing relations.

### Step 4 — Similar-name comparison and substitution decision

| Missing platform relation | Older checked-in relation | Assessment |
|---|---|---|
| `platform_courier_profiles` | No direct profile-table equivalent found | Not recoverable by rename |
| `platform_courier_presence` | `delivery_courier_presence` | Partial concept only; older row key is organization + user and includes company-courier location |
| `platform_courier_response_metrics` | `courier_reliability_events` | Event history is not proof of the platform metrics schema |
| `platform_courier_operating_hours` | `courier_operating_hours` | Similar purpose, but older rows are organization-membership scoped |
| `platform_courier_leave_requests` | `courier_leave_requests` | Similar purpose, but older table is organization-scoped and has its own workflow constraints |
| `platform_courier_wallet_ledger` | `courier_wallet_ledger` | Similar purpose, but older ledger includes organization and company compensation semantics |
| `platform_courier_payout_requests` | `courier_payout_requests` | Similar purpose, but older payout records are organization-scoped |
| `platform_delivery_assignments` | `delivery_courier_assignments` | Different dispatch lane; older assignment requires a provider organization |
| `platform_delivery_dispatch_attempts` | `delivery_dispatch_attempts` | Older attempts reference the organization assignment and provider organization |
| `platform_delivery_events` | `delivery_assignment_events` | Older event rows reference the organization assignment and use a different event payload shape |

Decision: **do not rename, copy, or replay these older table definitions as platform-table replacements**. Doing so would silently change foreign keys, ownership boundaries, row keys, dispatch semantics, and RLS assumptions. The ten platform relations remain unresolved until their exact original DDL is recovered.

### Step 5 — Pull-request/history cross-check and safe disposition

Reviewed the available courier-related PR history (#21, #22, #23). Their recorded changes concern frontend background polling and notification behavior/device activation; the PR descriptions and changed-file lists do not provide the missing platform-courier table creation DDL. They do not authorize or justify schema reconstruction.

No migration was edited, renamed, deleted, reordered, or applied. No branch was merged. No database was contacted. The safe next action is to recover the exact original platform schema migration from repository history or a verified source artifact; if that source cannot be recovered, request an explicit schema-design decision before authoring a new, separately reviewed baseline. The older company-courier tables are retained unchanged.


## Additional Git-history trace (follow-up)

A repository commit-history search was performed for the original free-courier rollout and platform-courier identifiers.

### Earliest functional history found

- Commit `d68e8bcd1768a81c476a374c594d334d972c1a34` ("Add Maaref free courier registration and task workspace") adds the free-courier registration/workspace UI in `courier.html`; it does not add SQL DDL.
- Commit `6111037175b2fc37268a1784f82e9624ab74db3c` adds admin calls to `admin_list_platform_couriers()`; its change is in `admin.html`, not a table migration.
- Commit `d3c6ad005adda81dc8f6f29733f4155f6153f87f` adds `20261204061504_admin_courier_management_controls.sql`. The SQL defines admin functions and selects from `platform_courier_profiles` and `platform_courier_presence`; it does not create either relation.
- Migration `20261204062815_optimize_participant_rls_auth_checks.sql` explicitly notes that some courier tables are introduced by later migrations and guards policy creation with `to_regclass`. It does not create the platform courier relations.
- Migration `20261204114500_admin_courier_control_center_tracking.sql` creates `admin_courier_location_history` and a shared trigger function, but not the platform courier source tables.
- Migration `20261205220000_fix_shared_courier_location_history_trigger.sql` explicitly refers to `platform_courier_presence` as an already existing table and fixes trigger handling for its different row shape. It does not create that table.
- Migration `20261206001459_courier_registration_codes_weekly_start_location_and_attendance.sql` creates registration-code and attendance-support relations, but not the ten missing platform profile/presence/leave/wallet/dispatch relations.

### Exact conclusion from history

The commit-history queries surfaced multiple later consumers and hardening migrations, but no commit whose changed-file patch contains the original CREATE TABLE definitions for the ten `platform_*` relations. The earliest free-courier feature commit found in this pass is UI-only. The history evidence therefore strengthens the conclusion that the authoritative platform-courier schema source is absent from the currently reachable checked-in source history examined here; it does not prove that no backup, deleted remote ref, fork, or external artifact exists.

### Next safe recovery avenues

1. Search repository tags and any additional refs not yet indexed by branch search.
2. Inspect any verified database schema export or migration backup supplied by the project owner, if one exists.
3. If no authoritative source is recoverable, prepare a separate schema-design proposal for explicit review. Do not insert a guessed migration into the historical replay chain.


## Release-tag and cross-branch snapshot sweep (next recovery pass)

### Release tags

The repository exposes six releases/tags:
- `maaref-courier-commercial-preview` and `maaref-commercial-role-apks-preview` both point to commit `39f57ec8f4e448d221795fb758e935149adcac57`.
- `maaref-android-v1.0.368` points to `68fa541fa76d6e09841a8f5d3ab51e7ec9f6bbf1`.
- `maaref-android-v1.0.365` points to `551633d4005ae3fc9f556b4efcdbbae35a1d9256`.
- `maaref-android-v1.0.361` and `maaref-android-v1.0.360` both point to `a7e0ae62d71811198410ec2641babfb4e750714a`.

The recursive Git trees for all four distinct release commits were inspected. They contain the later platform-courier policy/hardening migrations and the shared location-history trigger fix, but no separate migration path that creates the ten missing platform courier/dispatch relations. In particular, the 20 December courier APK preview release does not contain a recovered schema migration.

### Branch-head sweep

The repository branch endpoint returned 43 branch heads. A first pass inspected 24 branch trees, including the courier architecture branch, integration/QA/release branches, owner/admin workspaces, role workspaces, and several feature/fix branches. Across the inspected trees, no alternate migration filename was found that appears to be the original DDL for the ten missing relations. Several branches simply carry the same later hardening migrations; the older courier architecture branch contains the organization-scoped delivery-courier tables already documented above.

This pass is a branch-head snapshot check, not a complete traversal of every commit reachable from all 43 branch heads. It narrows the likely recovery locations but does not justify claiming that every branch or historical commit was exhaustively searched.

### Updated recovery decision

- No authoritative CREATE TABLE source has been recovered from the four distinct release snapshots or the 24 inspected branch heads.
- Do not substitute the older organization-scoped courier schema: its ownership, foreign keys, and dispatch semantics differ.
- Continue with the remaining branch heads / relevant historical commit trees, then inspect verified external backups if available.
- If those avenues are exhausted, prepare a new schema proposal as a separately reviewed design, not as a pretend historical migration.
