# Sports Facility Pilot — Backend Readiness Review

**Review date:** 2026-12-20  
**Environment reviewed:** Supabase project `llkxjglbxxsrhagjfhqx` (read-only inspection)  
**Code branch:** `feature/maaref-commercial-platform`  
**Decision:** **NO-GO for creating or activating the sports tenant yet.** The current tenant primitives are partly reusable, but the product catalog and branch provisioning path are not sports-ready.

## 1. What is present

- The authenticated platform-owner account matches one row in `public.platform_admins`.
- `commercial.business_tenants` and `commercial.tenant_memberships` are empty at review time.
- The `commercial` schema has 26 tables and RLS is enabled on all 26.
- There are no direct RLS policies in schema `commercial`; access is expected to flow through carefully permission-checked RPCs.
- `public.commercial_owner_create_direct_tenant_for_email` validates the platform-owner gate, resolves an already-registered owner email, creates a tenant in `pending` state, and creates an active owner membership.
- `public.commercial_owner_issue_license` creates a license and copies the plan entitlements, but requires an existing plan and a product whose lifecycle is `pilot` or `available`.
- `public.commercial_owner_set_tenant_status` can move a pending tenant to active after setup/review.

## 2. Blocking gaps for a sports pilot

### Product and plan catalog

The current commercial product catalog contains only:
- `digital_menu` — `in_development`
- `maaref_ambassador` — `planned`
- `maaref_core` — `in_development`
- `private_delivery_ops` — `planned`
- `qafla_integration` — `planned`

There is no dedicated booking/sports product, and the reviewed products have no product plans. Therefore a sports booking license cannot currently be issued through the existing license RPC.

### Branch provisioning is restaurant-specific

The existing `public.commercial_tenant_create_branch`:
- requires `tenant.manage_restaurants`;
- requires an active linked organization with `unit_type='restaurant'` and `account_type='restaurant'`;
- checks `branches.max` only against `maaref_core` or `digital_menu` licenses;
- creates a restaurant organization and copies restaurant menu and operating-hours records.

It must **not** be reused for a football facility. A sports-specific or generic typed-branch provisioning path is required, with facility resources (seven-a-side and five-a-side pitches) represented in a sports domain model rather than restaurant tables.

### Activation and access policy

A new tenant is created as `pending`. The tenant dashboard requires an active tenant and an active owner/admin membership, plus explicit `tenant.view_dashboard` access. Branch creation additionally requires a suitable capability and an eligible license entitlement. The setup sequence must not activate a tenant before the product, license, entitlement, brand/branch model, and access policy are consistent.

## 3. Security findings to address before live use

- Supabase security checks report 4 `SECURITY DEFINER` functions executable by `anon`. One is the public tenant storefront RPC, which may be intentionally public; three notification/admin RPCs require a focused review. Do not bulk-revoke without checking intended public behavior and exact grants.
- Supabase security checks report 303 `SECURITY DEFINER` functions executable by `authenticated`. This is a broad audit item: each function needs an intended caller and in-body authorization review; the count alone does not prove every function is exploitable.
- Leaked-password protection is disabled in Auth and should be reviewed before inviting real company owners.
- Keep the public tenant storefront disabled for this pilot until public-field exposure and tenant isolation have been reviewed.
- Keep notifications in a test channel; do not send real FCM pushes until device-token ownership, tenant targeting, and account-switch/logout behavior pass.

## 4. Required implementation sequence

1. Add a dedicated commercial product code for the shared booking engine / sports template, with lifecycle `pilot`.
2. Add a controlled pilot plan and entitlement set (at minimum branch quota, staff quota, and sports-booking capability keys). Keep price at zero only if the owner explicitly chooses a free internal pilot; do not infer commercial pricing.
3. Implement a sports-compatible branch/facility provisioning flow. Do not route sports facilities through restaurant branch RPCs.
4. Define resource, schedule, closure, price, booking, status-history, and audit models with tenant and branch scope.
5. Add server-side RPC authorization and concurrency-safe overlap prevention; client-side preview logic is not a substitute.
6. Configure tenant access capabilities and entitlements, then create the tenant in pending state, attach the owner, issue the pilot license, create the branch and two facilities, and only then consider activation.
7. Run negative tests for cross-tenant/cross-branch reads and writes, role escalation, expired license, disabled entitlement, duplicate booking, overlapping booking, and concurrent slot claims.
8. Keep public booking disabled until the security and isolation tests pass.

## 5. Explicit change boundary

This review made **no** Supabase writes. No tenant, membership, product, plan, license, branch, organization, entitlement, policy, grant, RPC, migration, secret, or Firebase setting was created or changed. The review is a readiness record only.

A persistent tenant creation or any database/configuration change still requires a separate, explicit approval for the exact operation and values.
