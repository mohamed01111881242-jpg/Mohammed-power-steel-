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
