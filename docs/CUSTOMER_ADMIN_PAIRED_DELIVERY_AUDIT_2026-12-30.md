# Customer + Admin paired delivery audit — 2026-12-30

## Scope and safety
This batch pairs the Maaref customer storefront with the platform admin workspace. It is an evidence inventory, not a claim that the complete platform is production-ready. No production data, Supabase schema, RLS policy, secrets, or deployment aliases were changed. PR #97 remains a draft and is not merged.

## Confirmed customer entry points
- `index.html` routes customers to `app.html` and `customer.html`; provider and courier entry points remain separate.
- `customer.html` is the active large customer storefront and contains its own inline initialization and data workflows.
- `customer-workspace.js` is present in the repository but is not included by `customer.html`. Its expected DOM hooks (for example `customerWorkspace`, `customerRequests`, and `refreshCustomerWorkspace`) are absent from the active page. Do not attach this legacy script until its markup, authentication lifecycle, and duplicate request/offer flows are reconciled.
- Customer authentication, marketplace discovery, offers, negotiations, request publishing, restaurant menus/cart, and delivery route/location controls are implemented in the active page's inline code and linked scripts.

## Customer data/action evidence
Observed customer data sources include:
- Tables: `profiles`, `marketplace_products`, `marketplace_promotions`, `platform_ad_campaigns`, `organizations`, `memberships`, `service_requests`, `offers`, `provider_reviews`, `negotiation_sessions`, `negotiation_messages`, `deal_agreements`, `restaurant_menu_items`, and `restaurant_order_items`.
- RPCs: `respond_to_offer`, `approve_negotiated_agreement`, `get_maaref_dashboard_report`, `list_customer_food_order_progress`, `list_customer_food_order_delivery_progress`, `customer_cancel_service_request`, `customer_update_service_request`, `save_food_order_handoff`, `save_delivery_handoff`, and `save_customer_parcel_route`.
- The active request form verifies the current auth session before publishing and presents a visible error if the session cannot be verified.
- The customer request list reads only the current customer's organization and creator ID, and displays request state plus restaurant/delivery progress where the RPCs are available.
- Offer acceptance/rejection and negotiated agreement approval call server RPCs; the customer UI does not treat a local button state as final approval.

## Admin data/action evidence
The current `admin.html` includes server-backed workspaces for:
- Organization, request, offer, and negotiation review.
- Platform staff via `admin_list_platform_staff` and `admin_set_platform_staff`.
- Audit log, notifications, support queue, courier operations, delivery pricing, and financial workspaces.
- Live operations/SLA monitoring and the persisted alert-sound preference.

PR #97 also adds a separate `admin-control-center-preview.html`. Its PR description explicitly classifies its sample data and controls as local/demo simulation, not production-connected actions. It is a design/interaction preview, not a replacement for the server-backed `admin.html` workspaces. Do not label its simulated actions as live administration.

## Paired customer-to-admin workflow to verify
1. Customer signs in and publishes a request.
2. Admin sees only the appropriate public/open request in the operational queue, with tenant and requester identity protected by server policies.
3. Provider offer appears to the correct customer; customer accepts/rejects through `respond_to_offer`.
4. Negotiation messages respect audience visibility; final agreement requires the two party approvals.
5. Admin can inspect the same request/session and intervene only with the appropriate staff permission.
6. Customer sees persisted timeline/status updates and only the location/contact details intended for that role.
7. Completion, review moderation, support case, and notification outcomes are reflected consistently in both workspaces.

## Confirmed blockers / caution
- `customer-workspace.js` is orphaned and must not be loaded into the active customer page without reconciliation.
- The separate `restaurant-checkout.html` static regression test currently asserts `ATOMIC_FOOD_ORDER_RELEASE_ENABLED=false` and requires checkout to fail closed until explicit rollout approval. This is an intentional safety gate, not a working production checkout.
- Static source inspection cannot prove RLS, RPC grants, cross-tenant isolation, real-time delivery, or browser behavior. Those require isolated-account integration tests and real device/browser checks.
- The current preview deployment for PR #97 corresponds to commit `8af42a5d330435122067eaf9a9482ed2bb697b96`; subsequent customer cache-key change is a newer commit and needs its own preview confirmation before testing.

## Change in this batch
- Updated the active customer page's notification script cache key to `20261230-sla-audio-unlock-1`, matching the current notification script revision. This prevents the customer page from continuing to request the older cache-key URL.

## Next paired implementation batches
1. Create a traceable request/action registry mapping customer buttons to admin actions, RPCs, roles, and RLS evidence.
2. Reconcile request timeline states and notification delivery across customer, provider, support, and admin views.
3. Verify staff role/permission enforcement on server RPCs; hiding controls in HTML is not authorization.
4. Keep restaurant checkout fail-closed until atomic checkout, idempotency, RLS, concurrency, and replay tests pass in isolation.
5. Run customer and admin browser checks on mobile and desktop against the newest preview, then report each action as wired, partial, UI-only, or blocked.

## Status
Customer cache-key alignment: committed.
Admin preview: deployed for the previous PR #97 head; newer commit deployment still pending confirmation.
Customer-to-admin end-to-end test: not yet run.
Production readiness: not established.

## Second paired batch — regression guard
- Added `supabase/tests/customer-admin-paired-flow-static.test.mjs` to protect the cross-interface contracts:
  - Customer request history is filtered by both organization and creator.
  - Customer offers and negotiation sessions are scoped to the customer organization.
  - Customer negotiation messages are filtered by audience.
  - Customer/provider offer decisions share `respond_to_offer`.
  - Both parties use the agreement approval RPC.
  - Staff list/edit, support queue, and audit log remain server-backed.
  - Customer and admin load the same notification bundle revision.
  - Restaurant checkout remains fail-closed.
- Ran equivalent source assertions against the current branch files in this session: 15/15 checks passed. This is a source-level check, not execution of the Node test file or an end-to-end browser test.
- The static test is committed for later execution in a repository test environment.

## Third paired batch — delegated staff permission mismatch
- Found a concrete mismatch: the admin page offered transport, city, courier, safety, delivery, finance, subscriptions, and auditor presets, while the original `admin_set_platform_staff` allowlist and table constraint did not accept several of those values.
- More importantly, the inspected courier, city, and safety administrative RPCs still check `private.is_platform_admin()`, not delegated staff permissions. Showing those roles as usable would overstate actual access.
- The unified support RPCs do enforce `support.read` and `support.manage`; a new migration `20261230140000_enable_delegated_support_staff_permissions.sql` adds only those two codes to the staff constraint and owner-only grant RPC.
- The migration has been committed to this PR branch but has NOT been applied to the connected database. Therefore the admin UI now fails closed: all staff permission checkboxes and presets remain disabled until the migration is applied and verified. Existing saved permissions remain visible; preset application does not clear disabled legacy values.
- The remaining module permissions are explicitly described as owner-only until the relevant RPCs enforce delegated permissions. No broad grant was made.

## Latest source-level verification
- Rechecked 20 paired-flow and permission-gating assertions against the branch files: 20/20 passed.
- This is static source verification only. The Node test file has been added to the repository but has not been executed in CI; no workflow run was returned.
- Database migration application, staff-account behavior, browser interaction, and customer-to-admin end-to-end tests remain pending.

## Fourth paired batch — shared request timeline
- Customer request cards now read persisted `service_request_timeline` events scoped to the customer's own request IDs and display up to five recent milestones per request.
- The customer timeline uses an allowlisted event-label map and does not render raw `event_details`, actor identifiers, GPS, drop-off addresses, or private delivery fields.
- The owner admin page now has a separate request timeline monitor showing the latest 100 events, request title, organization name, city, and event time. It intentionally omits delivery addresses and customer location details.
- The admin refresh-all action includes the timeline monitor; a dedicated refresh button is also available.
- Both views rely on the existing timeline table's RLS policy. This has not yet been verified against live database policies or two isolated accounts.
