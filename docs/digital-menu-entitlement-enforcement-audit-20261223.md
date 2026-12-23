# Digital Menu Entitlement Enforcement Audit
Date: 2026-12-23
Branch: feature/maaref-commercial-platform

## Scope and safety
This audit inspected production PostgreSQL catalog metadata and function definitions only. It did not read tenant, license, customer, restaurant, or order rows. No production DDL/DML, migration, or configuration change was performed.

## Verified server-side enforcement

| Capability | Entitlement / control | Verified enforcement | Current status |
|---|---|---|---|
| Public menu publication | `restaurants.max > 0`, eligible `digital_menu` or `maaref_core` license, owner membership, platform scope permission, listed restaurant with available item | `commercial_tenant_set_publication` validates before publishing; `commercial_public_tenant_storefront` independently checks active tenant, public flag, eligible product lifecycle/license window/status and positive restaurant entitlement | Enforced |
| Restaurant operating-unit creation | `restaurants.max` + `tenant.manage_restaurants` | Tenant operating-unit creation RPC validates license window, product code/lifecycle, capability, quota and serializes tenant creation | Enforced |
| Delivery-company operating-unit creation | `delivery_companies.max` + `tenant.manage_delivery` | Tenant operating-unit creation RPC validates license window, `private_delivery_ops` product, capability, quota and serializes tenant creation | Enforced, separate product |
| Branch creation | `branches.max` + `tenant.manage_restaurants` | `commercial_tenant_create_branch` validates active owner/admin membership, tenant scope, linked brand restaurant, eligible license window and branch quota; tenant row lock serializes quota checks. However, the live function omits `tenant.manage_branches`, although the committed migration and structural/runtime tests require BOTH `tenant.manage_restaurants` and `tenant.manage_branches` | **Production drift / release blocker** |
| Branch quota display | `branches.max` | Branch dashboard calculates limit and usage from active license entitlements and active branch records | Read-only display backed by server calculation |
| Tenant dashboard access | `tenant.view_dashboard` | `commercial_tenant_dashboard` checks authenticated active owner/admin membership and platform scope | Enforced |
| Plan entitlement inspection | owner-only | `commercial_owner_plan_entitlements` checks `private.is_platform_admin()` and plan existence | Enforced, read-only |
| Custom domain | verified DNS status | Branding update marks a changed domain pending; publication/storefront accept only verified custom domain when used as host | Verification required; no automatic activation |

## Production migration provenance update

A separate read-only inspection of supabase_migrations.schema_migrations found 415 applied production versions, latest 20261219195128, with no recorded versions for the commercial migration range 20261217180000–20261217410000 and no 20261223 migrations. The commercial schema exists in production but is not represented by the branch's commercial migration versions in the production ledger. This means the live schema is not a clean application of the branch migration chain. See docs/commercial-production-migration-history-audit-20261223.md. Do not assume that a branch migration has been applied merely because the corresponding object exists in production.

The two new branch-only migrations reassert the canonical dual branch permission checks and harden license issuance with tenant-state validation and a versioned terms snapshot. They are not deployed. A focused disposable Supabase workflow is being used to validate the commercial migration slice independently; it does not replace the blocked full historical replay.

## Important boundaries and gaps

1. `plan_entitlements` and `license_entitlements` store generic JSON values. The key format is validated, and count keys `restaurants.max`, `delivery_companies.max`, `branches.max`, and `staff.max` are constrained to whole numbers from 0 through 10000 by the owner setter. This does not mean every feature key is enforced by a consumer.
2. The inspected consumer functions currently enforce the base menu/publication, restaurant and branch quotas, and separate delivery-company entitlement. No server-side consumer was verified for:
   - `menu.qr_advanced`
   - `menu.loyalty`
   - `menu.promotions`
   - `menu.marketplace`
   - `tenant.view_reports`
   - `menu.ai_assistant`
   - `menu.group_orders`
   - `menu.custom_domain` as an independent paid feature
   - staff count/role assignment via `staff.max`
3. Do not render these as enabled or add write controls until each capability has an authenticated server-side enforcement point and isolated negative tests.
4. **Branch permission drift:** the committed migration `20261217400000_commercial_tenant_restaurant_branches.sql` and `supabase/tests/commercial-tenant-restaurant-branch-checks.sql` require both `tenant.manage_restaurants` and `tenant.manage_branches`. The live production definitions of `commercial_tenant_create_branch` and `commercial_tenant_branch_dashboard` inspected in this audit check only `tenant.manage_restaurants`. The disposable runtime test also explicitly covers the paired-permission rule. Treat this as a production-vs-source mismatch and a release blocker; do not repair it with a browser-side check or a speculative production patch. First reconcile authoritative migration history, reproduce in isolated PostgreSQL, then apply a reviewed migration only after explicit approval.
5. Basic QR is a client-side encoding of the already-published URL. It is not evidence of advanced QR entitlement, table-specific tracking, scan analytics, or print-kit features.
6. `commercial_owner_issue_license` copies plan entitlements into a license, but the inspected function does not require `business_tenants.status='active'`. It also records a minimal contract snapshot (source, collection mode, product and plan IDs), not a full immutable price/terms snapshot. Keep issuance controls disabled until these preconditions and audit requirements are resolved and tested in an isolated database.
7. The add-on request/review/approval/entitlement lifecycle remains absent from the inspected schema. It needs its own audited backend contract before tenant-facing request or owner approval UI is connected.
8. Product lifecycle remains owner-controlled. `digital_menu` must remain `in_development` until release gates are passed; creating plans or entitlements does not make it licensable.

## Release matrix (no invented prices or limits)

| Capability | Base product | Optional add-on | Source of truth |
|---|---|---|---|
| Brand identity, public slug, public menu, basic QR | Candidate base | No | Existing tenant branding/publication RPCs and base license |
| Menu items, categories, prices, availability, hours, pickup | Existing restaurant workspace | No | Restaurant membership/RLS and restaurant APIs |
| Additional branches | No assumed included quota | Yes | `branches.max` + branch capability; currently server-enforced |
| Staff and granular roles | Not yet released | Yes | `staff.max` plus branch assignments/capability grants; not yet implemented end-to-end |
| Advanced QR / table QR / scan analytics | No | Yes | `menu.qr_advanced`; not yet enforced |
| Loyalty / points / rewards | No | Yes | `menu.loyalty`; not yet enforced |
| Offers / coupons | No | Yes | `menu.promotions`; not yet enforced |
| Maaref marketplace discovery | No | Yes | `menu.marketplace`; not yet enforced |
| Integrated delivery | Separate product/permission | Yes / separately licensed | `private_delivery_ops`, `delivery_companies.max`, `tenant.manage_delivery`; server checks exist for delivery operations |
| Reports / insights | No | Yes | `tenant.view_reports`; not yet verified as a menu capability |
| AI assistant | No | Yes | `menu.ai_assistant`; not yet enforced |
| Group ordering | No | Yes | `menu.group_orders`; not yet enforced |
| Custom domain | Free Maaref slug remains default | Yes if commercial policy approves | Verified DNS is enforced; independent entitlement is not yet enforced |

All prices, trial terms, complimentary grants, billing periods, and numeric limits remain platform-owner decisions. This document does not establish any price or entitlement value.

## Next safe implementation gates

1. Resolve the branch permission drift first, then run the existing isolated branch permission runtime test and structural SQL check. Add isolated database tests for existing base menu and branch gates: no license, pending/expired/suspended license, lifecycle not pilot/available, missing capability, zero quota, quota exhausted, cross-tenant brand, non-owner/admin, and concurrent branch creation.
2. Harden license issuance with active-tenant validation and a reviewed immutable contract snapshot in a new authoritative migration after migration replay is trustworthy.
3. Implement the add-on catalog/request/review/entitlement schema and RPCs with audit records, owner-only decisions, tenant-owner requests, expiry/grace semantics, and no data deletion on expiry.
4. Implement each add-on consumer check in the server operation that uses the feature. UI flags alone are insufficient.
5. Only then add owner write controls and tenant add-on request UI, tested against an isolated PostgreSQL database.
6. Continue the existing QR real-device scan test and full logged-out public storefront checks.

## Current outcome
The base product is not entirely unprotected: public publication, base menu license, restaurant/branch quotas and delivery-company licensing have server-side checks. Advanced menu add-ons, staff role assignments, add-on lifecycle and license issuance hardening remain release blockers. No production changes were made.


## 2026-12-23 hardening follow-up

Two additive migrations were prepared on the development branch only:

- `20261223130000_reassert_tenant_branch_dual_permissions.sql`: reasserts the exact canonical branch creation/dashboard function definitions from `20261217400000_commercial_tenant_restaurant_branches.sql`, preserving both `tenant.manage_restaurants` and `tenant.manage_branches`, and explicitly limits RPC execution to authenticated users.
- `20261223140000_harden_commercial_license_issuance.sql`: locks the tenant and plan during issuance; rejects inactive/suspended tenants; allows pending tenants to receive only pending licenses; snapshots plan list price, purchased price, currency, billing period, reseller/collection context and dates; verifies reseller contract and a non-revoked effective product grant; copies plan entitlements; and writes an audit record.

The focused disposable Supabase workflow now loads the documented prerequisite sources for `private` helpers, organization listing fields and restaurant delivery coverage, then applies the commercial migration slice. On 2026-12-23, workflow run `51323097627` completed successfully: migration loading, structural checks and the real local branch permission matrix all passed. The test confirms that restaurant-only and branch-only grants are each denied, while both grants pass through to tenant/brand isolation checks. The database was disposable and local; no production data or schema was changed.

The broad historical replay preflight remains intentionally blocked by duplicate migration versions, a non-versioned migration file, incomplete historical source history and missing original CREATE TABLE sources for platform courier/delivery relations. This focused success does not override that broader replay block and does not authorize applying the new migrations to production.


## Owner command-center browser integration follow-up

Workflow run `51323525431` passed using Chromium against a disposable local Supabase stack. It verified:

- all five owner read panels (dashboard, directory, access targets, finance and support);
- company setup wizard restores its saved final-review draft when reopened, and can return to the first step;
- the seven-step company setup, activity-specific modules, task-specific owner forms and shared stepper;
- actual owner-only product lifecycle and plan creation writes, with audit events, in the isolated database;
- direct tenant creation, owner membership activation, separate account/contact email fields, tenant activation and capability policy writes;
- non-owner denial for owner reads and writes with SQLSTATE `42501`, and no unauthorized state changes.

This is an isolated browser integration result, not a production write or production readiness sign-off. The disposable Auth cleanup returned a non-blocking HTTP 500 warning for one test user; the entire local Supabase stack was stopped afterward. Cleanup should be tightened in a follow-up, but no customer or production records were involved.


## Additional commercial edge cases found in read-only function review

- The owner-only `commercial_owner_issue_license` path now checks for an effective, non-revoked reseller product grant, but unlike `commercial_reseller_create_tenant_with_license`, it does not count existing reseller/product tenants against `max_business_tenants`. This means an owner-issued license for an already-created reseller tenant can bypass the reseller's grant quota. Decide whether owner override is intentionally allowed; if so it must be an explicit override input, audited with actor/reason, otherwise enforce the same serialized quota check.
- The one-argument overload `commercial_owner_revoke_reseller_product_grant(uuid)` updates `revoked_at` but not `revoked_by`, while the live table has a paired-value check requiring both fields to be null or both non-null. The reason-bearing overload correctly writes both and audits the revocation. Remove or harden the legacy overload after confirming no caller depends on it.
- These are separate commercial-control hardening items, not changes to restaurant menu rendering. They were identified from read-only live function definitions and constraints; no production changes were made.
