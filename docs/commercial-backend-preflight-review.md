# Commercial Backend Preflight Review — Pilot Gate

**Review date:** 20 December 2026  
**Branch reviewed:** `feature/maaref-commercial-platform`  
**Review type:** static migration/code review plus previously recorded Supabase diagnostic snapshot. This is not a live penetration test and does not prove the current deployed database matches this branch.  
**Change boundary:** documentation only. No migration was applied; no Supabase schema, RLS, grants, RPC, Firebase, secrets, or production data were changed.

## Executive decision

**NO-GO for real company onboarding or customer traffic.** The feature branch contains a substantial commercial schema and RPC foundation, but the pilot cannot be approved until the deployed migration state is reconciled with this branch, authorization paths are tested using real authenticated accounts, and the open items below are closed.

## What the code already establishes

1. `20261217200000_commercial_tenant_memberships.sql` creates tenant memberships with owner/admin/member roles and invited/active/suspended/revoked states, enables RLS, and revokes direct API table access from anon/authenticated.
2. `20261217210000_commercial_owner_control_rpcs.sql` creates owner-only reseller, tenant, and license operations. These SECURITY DEFINER functions use an empty search_path, check `private.is_platform_admin()`, and grant execute to authenticated only.
3. `20261217330000_commercial_owner_access_policies.sql` introduces a default-deny capability policy model and owner-checked policy management.
4. `20261217340000_commercial_tenant_team_permissions.sql` scopes team operations to an active membership, active tenant, owner/admin role, and the `tenant.manage_members` capability; it protects owner membership and prevents admins from appointing other admins.
5. `20261217400100_commercial_public_tenant_storefront.sql` separates a public storefront endpoint from owner publication controls and checks publication, listing, and license/entitlement conditions.

These are useful controls in source code. They are not evidence that the migrations have been applied or that the deployed grants and policies are correct.

## Findings requiring closure

### P0 — Deployed migration parity is unproven

The previously recorded live diagnostic snapshot showed the Supabase project healthy, 26 commercial tables with RLS enabled, no direct commercial-schema policies in the inspected policy view, and zero commercial tenants and memberships. That snapshot did not prove that all feature-branch migrations had been applied.

**Required action:** capture the deployed migration ledger and compare it against the exact ordered feature-branch migration set. Do not apply missing migrations as a batch until the order, dependencies, grants, and rollback plan are reviewed.

### P0 — Tenant creation and activation need a verified end-to-end path

The owner creation RPC inserts the new tenant with status `pending` while inserting its owner membership as `active`. Several tenant-facing RPCs additionally require the tenant itself to be `active`. This may be an intentional approval gate, but the pilot must prove the authorized review/activation path and ensure pending tenants cannot operate prematurely.

**Required tests:**
- Newly created tenant is pending and cannot access operational tenant actions.
- Only the authorized platform owner workflow can approve/activate it.
- Activation does not silently widen any member role or tenant capability.
- Suspended/terminated tenants lose access immediately on the server.

### P0 — Tenant isolation must be demonstrated with two tenants

RLS enabled is not equivalent to correct isolation. Direct commercial table access is intentionally revoked in the membership foundation, while privileged SECURITY DEFINER RPCs form the access boundary.

**Required action:** test every exposed RPC as anonymous, Tenant A owner, Tenant A admin, Tenant A member, Tenant B owner, revoked member, and platform support staff. Attempt cross-tenant IDs in both read and write arguments. Verify no data or side effects leak.

### P1 — SECURITY DEFINER inventory and grants need a single auditable register

The reviewed functions generally use an empty search_path and explicit role checks, but the whole public/private function surface has not yet been inventoried in this review.

**Required action:** produce a database-side inventory of every SECURITY DEFINER function, owner, search_path, execute grants (PUBLIC/anon/authenticated/service_role), caller identity checks, and tenant-scope checks. Any function without a documented reason and tested authorization must remain inaccessible.

### P1 — Membership invitation lifecycle requires adversarial tests

The team RPCs enforce important role rules and audit changes. Still, tests must cover:
- Re-inviting revoked/suspended/invited users.
- Concurrent duplicate invitations.
- Owner protection and prevention of owner demotion/removal.
- Admin attempting to modify another admin.
- Invitation acceptance by a different authenticated user.
- Membership revocation while a session is active.
- Tenant suspension between invitation creation and acceptance.

### P1 — Reseller dashboard wrappers require scope verification

The owner-access migration wraps reseller dashboards and conditionally removes data sections based on capability flags. Verify the underlying unfiltered functions cannot be called directly by anon/authenticated, and verify that wrapper results are scoped to the caller's own reseller even when a user owns more than one reseller record.

### P1 — Public storefront must be tested for intentional disclosure only

The storefront is deliberately executable by anon/authenticated. Verify returned fields are strictly public, host verification cannot be bypassed, unpublished/suspended/unlicensed tenants return no storefront, and no internal contacts, membership, support, finance, or operational records are exposed.

### P1 — Notification administration grants remain a separate security gate

A previous review identified notification administration RPCs with anonymous execute grants and a broad `reports.read` permission covering recipient lookup and sending. This must be rechecked against the deployed database and current migration head. Split read-history, recipient-search, and send permissions; revoke PUBLIC/anon execution for administrative functions; retain only the narrowly required authenticated grants. Do not change the intentionally public storefront grant.

## Required pilot test matrix

| Area | Positive test | Negative test |
|---|---|---|
| Platform owner | Create/approve pilot tenant | Ordinary tenant user invokes owner RPC |
| Owner membership | Owner sees own tenant team | Owner A reads Tenant B team |
| Staff | Member reads permitted workspace | Member invites/promotes another member |
| Revocation | Revoked user loses access | Existing session reuses old tenant ID |
| Reseller | Reseller sees only authorized companies | Reseller guesses another reseller/tenant ID |
| Licensing | Active entitlement enables feature | Expired/unlicensed entitlement calls API |
| Storefront | Published licensed menu is visible | Unpublished or unlicensed tenant is queried |
| Notifications | Authorized send reaches intended tenant | Anonymous or cross-tenant send attempt |
| Audit | Sensitive changes create audit events | Ordinary user modifies/deletes audit history |

## Release gates

- [ ] Deployed migration ledger matches the reviewed release commit.
- [ ] Every SECURITY DEFINER function has a reviewed grant and authorization record.
- [ ] No anonymous access to private commercial or administrative operations.
- [ ] Tenant A/B direct API read/write isolation tests pass.
- [ ] Pending, suspended, revoked, and expired states are tested.
- [ ] Owner approval/activation workflow is proven.
- [ ] Notification recipient and send permissions are separated and verified.
- [ ] Public storefront disclosure test passes.
- [ ] Audit trail and incident rollback plan are verified.
- [ ] Physical-device APK and FCM tests pass independently.

**Do not mark a gate complete because a migration file exists, a GitHub workflow passes, or a preview page loads.** Each gate needs runtime evidence from the deployed environment.
