# Digital Menu Management Center and Optional Add-ons
Date: 2026-12-23
Branch: feature/maaref-commercial-platform

## Product decision

The digital menu is a standalone Maaref product with a useful base experience. Advanced capabilities are optional add-ons. A restaurant must never be charged or silently enrolled merely because an add-on exists in the platform catalog.

Lifecycle:
1. Available in Maaref catalog.
2. Restaurant requests the add-on.
3. Maaref owner reviews the request and chooses approve, reject, trial, complimentary, or paid terms.
4. Only after approval and an active entitlement/license does the capability become enabled for that tenant.
5. Tenant owner can see status, limits, renewal/expiry, and request cancellation.
6. Disabling an add-on must preserve its data; it only blocks the related capability after any agreed grace period.

## Base digital-menu experience

- Restaurant identity: brand name, HTTPS logo, primary/accent colors.
- Public slug, publication status and storefront preview.
- Basic QR generation, PNG download and print, only for a published public URL.
- Branch directory subject to the active license and branch quota.
- Existing restaurant workspace remains the editor for menu items, categories (currently stored in the menu item's category field), availability, price options, add-ons, hours, pickup location and orders.
- The tenant center links each branch to its own restaurant workspace. It must not bypass the branch's existing organization membership/RLS.

## Optional add-on catalog (owner controlled)

| Add-on | What it enables | Suggested control/entitlement |
|---|---|---|
| Extra branches | More restaurant branches and branch-specific menus | branches.max |
| Team and granular roles | Assign staff access to catalog, orders, reports or branches | staff.max; per-capability access |
| Advanced QR & print kit | Table/branch-specific QR, branded print layouts and scans | menu.qr_advanced |
| Customer loyalty | Points, stamps, rewards and visit milestones | menu.loyalty |
| Offers and coupons | Promo codes, time-limited offers and campaigns | menu.promotions |
| Maaref marketplace discovery | Publish the restaurant in Maaref discovery and acquire new customers | menu.marketplace |
| Integrated delivery | Dispatch and track eligible delivery orders | tenant.manage_delivery; delivery.max |
| Reports and insights | Sales, popular items, repeat visits and branch comparisons | tenant.view_reports |
| AI menu/sales assistant | Menu import suggestions, pricing and sales prompts; owner approval required | menu.ai_assistant |
| Group ordering | Shared office/group order links and grouped handoff | menu.group_orders |
| Custom domain | Restaurant's own domain after DNS verification | menu.custom_domain |

The catalog, display name, description, availability, terms, trial, price and entitlement limits are controlled by Maaref. Do not hard-code prices into the tenant-facing UI.

## Required data model before activating add-on requests

This is a design contract, not an applied migration:
- add-on catalog: stable code, display name, description, lifecycle state, optional pricing reference, trial policy, allowed plans.
- tenant add-on request: tenant, add-on code, requester, requested date, message, status, decision actor/date and audit trail.
- tenant add-on entitlement: tenant, add-on code, state, start/end, limits/configuration, source request/license.
- enforce all activation and quota checks server-side; the browser is presentation only.
- all owner decisions and tenant requests must be audited.
- never delete add-on data when an entitlement expires; preserve read/export access according to the product policy.

## Permissions model

- Platform owner: create/edit catalog, set availability/terms/pricing reference, approve/reject requests, activate/deactivate entitlements and set limits.
- Tenant owner: manage brand/publication, request add-ons, view license status, manage members where granted.
- Tenant admin: only capabilities delegated by Maaref owner and tenant owner; cannot change ownership, billing terms or publication authority.
- Branch manager: only assigned branch catalog and operational data.
- Catalog editor: menu items, prices, availability only.
- Order operator: order queue and status only.
- Analyst: read-only reports.
- Every UI restriction must be enforced again by a server-side RPC/RLS policy. Hiding a button is not authorization.

## Publication and branch workflow

1. Create or link the tenant's restaurant operating unit.
2. Create branch organizations under the tenant; each branch gets its own menu, hours and pickup location.
3. Review the branch, menu items, prices, availability and service coverage.
4. Maaref owner/platform workflow approves listing where required.
5. Tenant owner saves branding and slug.
6. Preview public storefront.
7. Publish through the existing guarded publication RPC.
8. Generate QR only from the confirmed public URL; scan-test it before printing.

## Current implementation status

- The tenant center already uses existing dashboard, branding, branch dashboard/create, publication and public storefront RPCs.
- Basic QR PNG download and print controls have now been added to `digital-menu-manager.html`. QR is only enabled when a slug exists and publication is active. The QR library is loaded from the free jsDelivr CDN; a CDN failure leaves the public URL available and shows an explanatory message.
- Public storefront preview opens the existing `storefront.html`.
- Branch-specific menu editing continues in `restaurant.html`, which uses existing organization membership/RLS.
- No new database objects, migrations, production writes, deployments to main, or paid services were used for this change.

## Release blockers / safe next work

1. Add a server-side tenant-to-branch authorization contract so tenant staff roles can manage only explicitly assigned branches; current menu CRUD RLS is based on direct organization membership.
2. Add an audited Maaref-controlled add-on catalog/request/approval/entitlement backend. The migration history currently has unresolved replay blockers; do not create or apply a speculative migration until authoritative migration sources and isolated PostgreSQL replay are restored.
3. Add server-side atomic checkout with authoritative item/option/add-on prices and idempotency. Current browser checkout is not release-safe.
4. Add a formal branch listing/approval action. Branch creation currently creates branches unlisted; do not imply branch approval is complete.
5. Test tenant owner, tenant admin, branch manager, catalog editor, order operator and analyst separately, including denied actions and cross-tenant/cross-branch access.
6. Verify QR with a real phone camera and test public storefront from a logged-out browser before commercial launch.

## Safety constraints

- Development branch only.
- No production DDL/DML, no migration execution, no main merge.
- No paid service or paid resource creation.
- Do not declare the menu commercially ready until the release blockers and real-device/customer-flow tests pass.


## Add-on lifecycle contract — implementation-ready design, not yet applied

Keep request workflow separate from entitlement enforcement. A request being approved must not by itself unlock a feature.

### Request states
- submitted: tenant owner sent a request.
- in_review: Maaref owner/support reviewer is evaluating it.
- approved: commercial decision recorded, but entitlement is not yet active.
- rejected: decision recorded with reason; tenant may submit a new request later.
- withdrawn: tenant owner withdrew before a final decision.
- cancellation_requested: tenant owner asked to stop an existing entitlement; service remains available until the approved end/grace date.

### Entitlement states
- scheduled, trialing, active, grace, suspended, expired, revoked.
- A server-side capability check must verify tenant active state, entitlement state/window, product lifecycle, feature key and quota before every protected operation.
- Approval may create a scheduled/trialing/active entitlement only through a separate owner-authorized transaction that records the approved terms and effective dates.
- Trial, complimentary, paid, waived and reseller-collected terms are explicit owner decisions; never infer them from a button or default price.
- Expiry or cancellation blocks new feature operations after the effective grace period but never deletes menu, loyalty, report or other tenant data.

### Proposed RPC boundary
- commercial_tenant_request_addon: active tenant owner submits a catalog item; validates add-on availability and prevents duplicate open requests.
- commercial_tenant_addon_dashboard: returns only the caller's tenant requests and entitlements.
- commercial_owner_review_addon_request: platform owner moves a request to in_review/approved/rejected and records reason, reviewer and decision timestamp.
- commercial_owner_activate_addon_entitlement: platform owner issues the entitlement with approved price/period/limits/terms snapshot; must be idempotent.
- commercial_tenant_request_addon_cancellation: active tenant owner requests cancellation; does not immediately revoke access.
- commercial_owner_finalize_addon_cancellation: owner confirms the effective end date and final state.

All owner RPCs require private.is_platform_admin(), SECURITY DEFINER with empty search_path, explicit grants to authenticated only, and audit events. Tenant RPCs require active owner membership, active tenant, tenant-scoped data access and server-side anti-duplicate/idempotency checks. No client can write entitlement rows directly.

### Minimum audit fields
Actor, tenant, add-on code, request ID, prior/new state, reason, price/currency, billing period, trial/complimentary decision, limits/configuration, effective start/end/grace dates, source plan/license, reviewer and timestamp. Store a versioned immutable terms snapshot on the issued entitlement.

### Required isolated tests
Cross-tenant request denial; non-owner tenant member denial; unavailable add-on denial; duplicate open request idempotency; reviewer-only decision; rejected request cannot activate; approved request without entitlement remains locked; active entitlement unlocks only its exact capability; expired/suspended/revoked entitlement blocks protected writes; grace boundary behavior; quota boundary and concurrent use; cancellation preserves access until its effective date; data remains after expiry; reseller contract/grant expiry blocks activation.

Do not build tenant-facing or owner write controls until these tests pass on a disposable database. This contract does not claim the add-on backend exists.
