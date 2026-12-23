# Menu tenant and branch access-control implementation plan
Date: 2026-12-23
Branch: feature/maaref-commercial-platform

## Verified current contracts

- Tenant membership roles currently exposed by the tenant team RPCs are owner, admin and member.
- Tenant team RPCs already support listing members, inviting an admin/member, accepting an invitation, and updating member role/status. These are tenant-wide membership operations guarded by tenant.manage_members.
- Tenant branch creation and branch dashboard are guarded by tenant.manage_restaurants and tenant.manage_branches; branch count is checked against branches.max.
- Creating a branch creates a separate restaurant organization, gives the creator an organization membership, copies the brand menu and weekly hours, and intentionally does not copy pickup GPS.
- The restaurant workspace loads restaurant organizations from the signed-in user's direct public.memberships rows. Menu rows are filtered by organization_id. Current UI treats owner/admin/manager as operational editors and other membership roles as read-only.
- Therefore, tenant membership alone does not grant branch menu/order access. This is a valuable isolation boundary and must not be bypassed by frontend code.

## Do not misrepresent the current role model

The existing owner/admin/member tenant roles are not yet the requested fine-grained branch roles. The following roles are a target design, not active permissions:
- Tenant owner: tenant-wide business authority; branch access only through explicit owner authority.
- Tenant administrator: delegated tenant-level operations, without ownership/billing transfer.
- Branch manager: only assigned branch, menu, hours, pickup and orders.
- Catalog editor: only assigned branch menu items, prices, availability and modifiers.
- Order operator: assigned branch order queue and allowed status transitions.
- Analyst: read-only reports for assigned branch(es).

## Required authorization shape

- Keep tenant membership separate from restaurant organization membership.
- Add an explicit tenant-member-to-branch assignment and scoped capability grants only after the authoritative migration history can be replayed in an isolated database.
- Enforce each operation server-side (RPC/RLS), checking active tenant membership, branch-to-tenant relationship, explicit branch assignment, capability grant, and active add-on entitlement when the capability is optional.
- Deny by default. Never trust organization_id, role, branch_id or capability values supplied by the browser.
- Prevent tenant admins from changing owners, granting themselves owner privileges, or exceeding capabilities delegated by the tenant owner.
- Record grants, revocations, invitations, branch assignments and sensitive changes in the existing audit pattern.
- Keep branch menu data, prices, hours, pickup location and orders branch-local.

## Test matrix required before activation

For every operation (read menu, edit menu, change price, change availability, view orders, update order, view reports, edit hours, edit pickup, manage team):
1. Tenant owner with an explicit assignment: allowed only within assigned scope.
2. Tenant owner without a branch assignment: verify the agreed owner policy; do not infer access from the UI.
3. Tenant admin with delegated capability: allowed only for delegated branches and capabilities.
4. Tenant admin without delegation: denied.
5. Branch manager assigned to Branch A: allowed in A, denied in B.
6. Catalog editor assigned to A: menu edits allowed; orders, reports and branch settings denied.
7. Order operator assigned to A: allowed order actions; catalog and settings denied.
8. Analyst assigned to A: read-only reports; every write denied.
9. Suspended/revoked member: all protected calls denied.
10. User from another tenant: all cross-tenant and cross-branch reads/writes denied.
11. Missing/expired add-on entitlement: optional capability denied server-side.
12. Direct RPC calls bypassing the UI: same denials must hold.

## Safe next implementation gate

Do not add branch-scoped role UI or pretend the current tenant team RPCs implement these roles. First restore a reproducible, isolated migration replay and PostgreSQL/RLS test environment, then implement the branch-assignment and capability RPCs, then wire the UI. No production DDL/DML is authorized by this document.
