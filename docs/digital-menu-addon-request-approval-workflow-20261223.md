# Digital Menu Add-on Request and Approval Workflow
Date: 2026-12-23
Branch: feature/maaref-commercial-platform
Status: implementation contract only — no database changes applied

## Verified current platform primitives

A read-only schema metadata inspection confirms that the `commercial` schema currently contains:
- `products`: owner-controlled product catalog records.
- `product_plans`: product plans, currency, price, billing period and terms snapshot.
- `plan_entitlements`: entitlement keys and JSON values attached to plans.
- `business_tenants`: direct/reseller tenant identity and mapped Maaref organization.
- `tenant_licenses`: tenant/product/plan license lifecycle and commercial snapshots.
- `license_entitlements`: entitlement values copied to a tenant license.
- `audit_log`: owner action audit records.

The existing `commercial_owner_*` RPC family supports owner-controlled product, plan, plan-entitlement, reseller, license and finance administration.

The inspected table inventory does not contain a dedicated tenant add-on request/review record or request lifecycle RPC. Existing product and license tables are not a substitute for a request queue: creating a product, plan, or license directly from a restaurant session would bypass the required approval decision.

## Product representation

Represent each optional digital-menu capability as an owner-controlled `commercial.products` record with `product_kind = 'module'`. Keep the stable code separate from its Arabic display name. Example codes:
- `menu_extra_branches`
- `menu_team_roles`
- `menu_advanced_qr`
- `menu_loyalty`
- `menu_promotions`
- `menu_marketplace`
- `menu_delivery`
- `menu_reports`
- `menu_ai_assistant`
- `menu_group_orders`
- `menu_custom_domain`

Use product plans and plan entitlements for owner-controlled commercial terms and capability limits. Do not put prices, trial durations, or quota values in restaurant-side JavaScript. A free trial or complimentary grant is still an explicit owner decision and must create an auditable license/entitlement state with an end date or an explicitly documented no-charge term.

## Required request record

Add a dedicated request entity only after authoritative migration sources are restored and replay passes in an isolated PostgreSQL environment. Minimum fields:
- immutable request ID and unique idempotency key;
- tenant ID, mapped organization ID, product ID and requested plan ID (nullable when asking for a quote);
- requester user ID, request note and requested configuration;
- status, submitted timestamp and last status timestamp;
- reviewer user ID, decision timestamp, decision note and reason code;
- optional approved plan, trial start/end, complimentary flag and commercial terms snapshot;
- linked license ID after activation;
- created/updated timestamps and optimistic version.

The tenant and organization must be derived and verified server-side from the authenticated membership. Never trust tenant IDs supplied by the browser without checking the caller's active tenant membership and owner-level request capability.

## State machine

`draft -> submitted -> under_review -> approved | rejected | needs_information`

After approval:
- `approved -> trial_active` for a time-bounded trial;
- `approved -> active` only after the owner-selected commercial terms and valid license are recorded;
- `approved -> complimentary_active` only when the owner explicitly grants it;
- `trial_active -> active` only after a separate owner-authorized conversion;
- active states may move to `cancel_requested`, `suspended`, or `expired` under explicit policy;
- rejected requests may be resubmitted as a new request while retaining the previous decision history.

Do not make `approved` synonymous with `active`. A request approval alone must not unlock the feature until the corresponding license entitlement is valid. Rejection, expiry, suspension or cancellation must not delete menu, customer, order or reporting data.

## Server-side operations required

1. `commercial_tenant_list_addon_catalog`: return only products marked available to the tenant's plan/market, with owner-authored display copy and non-sensitive terms.
2. `commercial_tenant_submit_addon_request`: verify tenant membership, request permission, product lifecycle and idempotency key; insert request and audit event atomically.
3. `commercial_owner_list_addon_requests`: owner-only queue with filters and pagination.
4. `commercial_owner_review_addon_request`: owner-only decision with reason, approved plan, trial/complimentary terms and limits; reject invalid state transitions.
5. `commercial_owner_activate_addon_request`: atomically create/attach license and copy entitlements from the approved plan, then mark request activated and write audit event.
6. `commercial_tenant_list_addon_requests`: return only the caller's tenant requests and decisions.
7. `commercial_tenant_request_addon_cancellation`: request cancellation; it must not directly delete or silently revoke the license.

Function names above are proposed contract names, not claims that these RPCs currently exist.

## Authorization and data isolation

- Restaurant users can view only their own tenant's catalog eligibility and request history.
- Only tenant owner or explicitly delegated tenant administrator can submit/cancel requests.
- Only platform owner roles can set price, trial duration, complimentary terms, entitlement limits, approve, reject, suspend or activate.
- Resellers may submit on behalf of a tenant only if a separate explicit capability is granted; they cannot approve or alter Maaref pricing.
- Support staff may view and assist only within their scoped support permissions; no implicit entitlement activation.
- All state transitions, term changes and entitlement writes must be audited.
- RLS and RPC authorization must both enforce these rules. Hiding controls in the browser is not security.
- Use server-side row locking or optimistic version checks to prevent double review/activation.
- Enforce unique active entitlement policy per tenant/product, with explicit upgrade/downgrade behavior.

## Required tests before enabling UI actions

1. Anonymous user cannot read tenant requests or invoke owner review operations.
2. Restaurant member without request capability cannot submit.
3. Tenant A cannot read, alter or cancel Tenant B's request.
4. Reseller cannot approve, set platform price, or bypass owner review.
5. Owner can list and review requests; non-owner cannot.
6. Duplicate submit with the same idempotency key returns the same request ID.
7. Concurrent owner review attempts cannot create duplicate licenses.
8. Approved request without an active license does not unlock the feature.
9. Trial expiry removes capability but preserves data.
10. Complimentary grant is explicit, bounded or documented, and audited.
11. Rejection and needs-information transitions preserve history.
12. Expired/cancelled license does not erase data and cannot be reactivated by a browser-side write.
13. Entitlement quota is enforced in server RPCs and RLS-sensitive operations.
14. Direct REST/RPC calls cannot bypass the UI's role restrictions.

## Current implementation gate

- Existing owner product catalog, plans and plan-entitlement primitives can be reused after validation.
- The request queue and approval lifecycle are missing from the inspected schema inventory.
- Migration replay is not yet reproducible; do not create/apply speculative SQL or snapshots.
- Do not add restaurant-side submit buttons until the request RPC and owner review RPC exist and pass isolated tests.
- Do not create products, plans, prices, licenses or trial grants in production as part of this documentation step.
- Do not merge to `main`; keep all work on the development branch.
