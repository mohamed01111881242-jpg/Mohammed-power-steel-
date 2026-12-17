# Commercial authorization model

Status: design and schema foundation only. This document does not claim that commercial tenant access is live.

## Identity boundaries

- Platform owner: the existing `private.is_platform_admin()` helper is the only current platform-owner identity check observed in production. It requires both the expected JWT email claim and a matching row in `public.platform_admins`.
- Reseller: `commercial.resellers.owner_user_id` identifies the reseller operator. Authorization must additionally require reseller status `active`, an effective contract window, and a valid product grant for the requested product.
- Business tenant: `commercial.tenant_memberships` maps authenticated users to a commercial tenant with `owner`, `admin`, or `member` role and an explicit membership status. Only `active` memberships may authorize tenant operations.
- Existing `public.organizations` and `public.memberships` remain the operational marketplace model. They are not substituted for commercial tenants. A nullable `mapped_organization_id` is only an explicit integration mapping.

## Existing helper review (production, read-only)

- `private.is_platform_admin()`: SECURITY DEFINER, STABLE, empty search_path. It checks the JWT email against the configured owner email and verifies `auth.uid()` exists in `public.platform_admins`.
- `private.is_org_member(uuid)`: SECURITY DEFINER, STABLE, empty search_path. It checks the current user in `public.memberships`.
- `private.has_org_role(uuid,text[])`: SECURITY DEFINER, STABLE, empty search_path. It checks the current user's `member_role` against the supplied roles in `public.memberships`.
- These helpers authorize operational organizations only; none grants commercial reseller or tenant membership.

## Authorization matrix (target behavior)

| Actor | Allowed scope | Must never access |
|---|---|---|
| Platform owner | All commercial products, plans, grants, resellers, tenants, licenses, settlements and audit history | Nothing outside explicit platform policy |
| Reseller owner | Own reseller record, own grants, and tenants assigned to that reseller; only products within effective grants | Other resellers, direct tenants, platform-wide catalog mutations, owner-only controls |
| Tenant owner | Own tenant, active licenses, tenant members and permitted module settings | Other tenants, reseller contract/grants, platform pricing and internal audit |
| Tenant admin | Operational tenant settings and member administration within delegated limits | Ownership transfer, license/plan changes unless explicitly delegated, other tenants |
| Tenant member | Only features and records granted to their tenant role | Membership administration, licensing, reseller and platform controls |
| Suspended/revoked user | No commercial tenant access | All tenant data and actions |

## Non-negotiable server-side rules

1. Every authorization decision is made in Postgres/RPC/RLS; hiding UI controls is not security.
2. Reseller access is scoped by `owner_user_id`, active reseller status, contract dates, and effective product grants. A tenant's `reseller_id` must match that reseller.
3. Direct tenants have no reseller. Reseller-created tenants must have a reseller. The tenant source check constraint enforces this shape.
4. An effective grant must exist for the product and be within its validity window. Tenant count, discount, customer-price, and product limits are checked transactionally on the server.
5. Only one active tenant owner is allowed by the membership partial unique index. Ownership transfer must be an atomic owner-to-owner operation and write audit events.
6. License entitlements are derived from the selected product plan plus explicitly authorized overrides. A reseller cannot grant entitlements beyond its grant or plan.
7. Collection mode is snapshotted on each license/contract. Changing a reseller's current collection mode affects future licenses only; it never rewrites historical invoices or ledger entries.
8. Customer-reported collection is not proof of payment. Settlement confirmation is a separate owner-controlled, auditable action.
9. Audit history is append-only. Tenant membership and commercial changes must emit actor, action, entity, timestamp and safe metadata.
10. No commercial table is exposed directly until authorization tests cover both allowed and denied paths.

## Implementation sequence

1. Create commercial catalog, reseller, tenant, license and membership schema with RLS enabled and no client grants.
2. Implement owner-only RPCs for reseller onboarding, grants, tenant creation, licensing, collection-mode snapshots and settlement.
3. Implement tenant-scoped RPCs for membership and tenant operations, using `auth.uid()` and active membership checks.
4. Implement reseller-scoped RPCs that derive reseller identity from the authenticated user; never accept a caller-supplied reseller ID as authority.
5. Add explicit grants to narrowly scoped RPCs only. Keep base tables inaccessible to client roles unless a reviewed read policy is essential.
6. Test owner, reseller A, reseller B, direct tenant A, tenant B, tenant admin, member, invited, suspended, revoked and unauthenticated contexts.
7. Verify cross-tenant reads/writes fail, reseller grant escalation fails, tenant-count and discount limits cannot be bypassed, and audit rows cannot be modified.
8. Only after staging tests and review may a separately approved migration target production.

## Current limitations

- The current commercial schema and this membership migration exist only on `feature/maaref-commercial-platform`.
- The membership table migration has not been applied to Supabase.
- No commercial authorization RPCs or client access policies have been enabled.
- No RLS integration tests have run. The production helper review above was read-only.
