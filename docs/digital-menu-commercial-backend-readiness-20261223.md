# Digital Menu Commercial Backend Readiness — 2026-12-23

Branch: `feature/maaref-commercial-platform`
Scope: read-only production metadata/function-definition inspection plus source review.
Safety: no production rows were read; no production writes, DDL, migrations, or RPC mutations were performed.

## Verified backend foundation

The live `commercial` schema contains the core product/licensing tables:
- `products`
- `product_plans`
- `plan_entitlements`
- `business_tenants`
- `tenant_licenses`
- `license_entitlements`
- reseller grants and tenant/branch/branding/support structures.

All inspected commercial tables have RLS enabled. The administrative RPCs inspected are SECURITY DEFINER and internally require `private.is_platform_admin()`. The owner dashboard RPC is exposed as `public.commercial_owner_dashboard()`.

Live product catalog currently has five products. `digital_menu` is `in_development`; no product is currently `available`. Live counts for product plans, plan entitlements, business tenants and tenant licenses are all zero. Therefore there is no existing plan or tenant license to present as commercially active.

## Exact RPC contract confirmed from live definitions

- `public.commercial_owner_create_product_plan(p_product_id uuid, p_code text, p_name text, p_currency text, p_price numeric, p_billing_period text, p_is_active boolean default true) returns uuid`
  - Requires platform-owner permission.
  - Product must exist and not be retired.
  - Price must be non-negative; currency is a three-letter uppercase code.
  - Billing period: monthly, quarterly, yearly, one_time, custom.
  - This RPC can create a plan while product is in development; that does not make the product licensable.

- `public.commercial_owner_set_plan_entitlement(p_plan_id uuid, p_entitlement_key text, p_entitlement_value jsonb) returns void`
  - Requires platform-owner permission.
  - Upserts a plan entitlement.
  - Count keys currently validated as whole numbers 0..10000: restaurants.max, delivery_companies.max, branches.max, staff.max.
  - Other keys accept JSON values subject to the key syntax check. Their semantic enforcement must be verified in each consuming server-side capability.

- `public.commercial_owner_set_product_lifecycle(p_product_id uuid, p_lifecycle_status text) returns void`
  - Requires platform-owner permission.
  - Allowed lifecycle values: planned, in_development, pilot, available, retired.
  - Do not move digital_menu to pilot/available until release gates are passed.

- `public.commercial_owner_issue_license(p_tenant_id uuid, p_product_id uuid, p_plan_id uuid, p_purchased_price numeric, p_status text default 'pending', p_starts_at timestamptz default null, p_ends_at timestamptz default null, p_grace_ends_at timestamptz default null) returns uuid`
  - Requires platform-owner permission.
  - Requires an active plan whose product lifecycle is pilot or available.
  - For reseller tenants, requires active reseller contract and an effective product grant.
  - Copies current plan entitlements into `license_entitlements` at issuance time.
  - Initial status is restricted to pending, trialing, active.
  - The definition inspected does not itself require `business_tenants.status = 'active'`; this should be treated as a backend hardening/test item before real license issuance.
  - The current issue function snapshots source type, collection mode, product and plan IDs, but does not snapshot the full plan terms/price into contract_snapshot. Confirm intended contract/audit requirements before using it commercially.

## Frontend reality

- `digital-menu-manager.html` is connected to Supabase Auth and the existing tenant dashboard, branding, publication, branch dashboard/create and storefront RPCs. It is not yet a complete commercial licensing workflow.
- `commercial-product-studio.html` is explicitly a local preview using localStorage. It does not call Supabase RPCs and cannot create a real plan, entitlement or license.
- `commercial-owner-command-center-preview.html` reads the live owner dashboard RPC, but its license registry remains localStorage and does not call `commercial_owner_issue_license`.
- Do not present local preview controls as completed backend actions.

## Safe implementation order

1. Keep `digital_menu` in `in_development` until release gates are met.
2. Implement a real owner catalog/plan read view using the owner dashboard result; clearly separate read-only display from mutation controls.
3. Build plan/entitlement mutation UI only against the verified RPC signatures, with owner authorization, validation, audit visibility, and explicit confirmation. Do not execute mutations as part of development verification.
4. Before enabling license issuance, resolve/test the active-tenant precondition and the contract snapshot requirements. Add isolated tests for direct and reseller issuance, expired grants, inactive tenants, mismatched product/plan, inactive plan, and lifecycle gating.
5. Implement tenant license read/status display from a dedicated authorized RPC; never use browser localStorage as the source of truth.
6. Design optional add-on request/review/entitlement backend separately. No dedicated add-on request lifecycle tables/RPCs were found in the inspected commercial schema.
7. Keep branch assignment/capability enforcement, atomic food checkout/idempotency, public storefront policy and real-device QR tests as independent launch gates.

## Current decision

The commercial backend is not missing wholesale: its product/plan/license foundation exists. The gap is operational readiness and integration: catalog data is empty, digital_menu is still in development, the current studio/license registry is local-only, and the add-on request lifecycle does not yet exist. No production changes were made.

## Implementation update — read-only owner catalog

Commit: `f6f12540a509c440b9737dee7c90fa607480d777`

The owner command center now renders the actual `commercial_owner_dashboard` product payload in the Products and Licenses page after successful platform-owner authentication:
- product name, code, type and lifecycle;
- plans belonging to each product, including configured price/currency, billing period and active state;
- an on-demand read-only view of plan entitlements through `commercial_owner_plan_entitlements(p_plan_id)`.

The view uses DOM text nodes/textContent for database values, not HTML injection. It does not call plan creation, entitlement mutation, lifecycle mutation or license issuance RPCs. It does not write to production. The local-only license registry remains explicitly local and is not presented as a real license ledger.

Static regression checks now assert that the catalog view is connected to the live dashboard payload, that entitlement inspection uses the read-only RPC, and that no commercial write RPC is wired into this phase. The preservation workflow also checks JavaScript module syntax.

## Remaining gate before write controls

Do not add plan creation controls until Maaref owner confirms the actual package structure, price, billing period, trial/complimentary policy and exact limits. Keep price and limits owner-configurable; do not invent or hard-code commercial values. After approval, implement authenticated owner-only mutations with explicit confirmation and audit visibility, then verify the functions in an isolated database before any production use.


## Production migration provenance and hardening update

Read-only inspection of supabase_migrations.schema_migrations found 415 applied production migration versions, earliest 20261127172531 and latest 20261219195128. No versions in the branch commercial foundation/tenant/branch range 20261217180000–20261217410000 and no 20261223 migrations are recorded as applied. The live commercial schema nevertheless exists, so the current live commercial objects cannot be assumed to have been created by the branch migration chain. Full details: docs/commercial-production-migration-history-audit-20261223.md.

Two branch-only corrective migrations have now been prepared:
- 20261223130000_reassert_tenant_branch_dual_permissions.sql re-applies the exact canonical branch RPC definitions from 20261217400000, including both tenant.manage_restaurants and tenant.manage_branches.
- 20261223140000_harden_commercial_license_issuance.sql locks the tenant and plan rows, restricts pending tenants to pending licenses, rejects suspended/closed tenants, snapshots plan terms and commercial price details, and writes a detailed license-issued audit event.

A new structural SQL test checks both permission gates and license-issuance safeguards. A focused disposable Supabase workflow is being validated. Its first attempt stopped safely because the baseline did not yet create the private schema; the revised workflow now applies the exact historical private-helper migration before the commercial slice. Until that workflow passes, these corrective migrations remain proposals and are not production-ready. No production changes were made.

The repository-wide migration replay remains blocked independently by historical source gaps, duplicate migration versions, a non-versioned file and missing original CREATE TABLE sources for 12 courier/delivery relations. Do not bypass the preflight, rename historical versions, or mark migrations applied to force replay.
