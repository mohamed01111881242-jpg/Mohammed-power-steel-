# Maaref On-Demand Delivery Marketplace — Commercial Product Specification

Status: approved product direction; specification only.
Target branch: feature/maaref-commercial-platform
Database status: no migration applied. No deployment or merge to main is authorized by this document.

## Product identity and separation

Create an independently licensed commercial product, provisionally identified as `on_demand_delivery`, under the Maaref commercial catalog. It is inspired by the broad on-demand courier marketplace model (such as the customer-request/courier-offer pattern discussed with the owner), but must use Maaref's own identity, UX, code, and operating rules. Do not copy another company's trademarks, visual assets, proprietary text, or branding.

This product is separate from:
- Maaref's own internal restaurant, courier, bus, and marketplace operations.
- The unified commercial booking product (`booking_management`).
- Qafla's separate CRM/conversation product and data boundary.

A licensed business tenant operates its own marketplace instance/brand, users, merchants, service zones, couriers, orders, support, and reports. No tenant may see another tenant's data. Maaref platform owner controls licensing, plan limits, reseller grants, and global oversight.

## Product modes

The owner can license one or more operating modes:
1. Store delivery: customers order from participating stores/restaurants and the merchant prepares the order.
2. Buy-anything / assisted purchase: customer describes or selects an item from a store; courier or store confirms availability and final price under configured rules.
3. Point-to-point delivery: customer requests pickup from one address and delivery to another, including parcel/document workflows where permitted.
4. Courier offers: eligible couriers receive a request and submit an offer/quote or accept a platform-calculated price, according to tenant policy.
5. Merchant dispatch: a merchant creates a delivery request for its own order and assigns it to eligible couriers.

Modes are independently gated by license entitlements. A tenant can start with one mode and add others later.

## Applications and portals

### Customer app / PWA
- Register/sign in and manage profile and saved addresses.
- Discover nearby enabled stores and service categories.
- Browse store catalogs where available; otherwise create a buy-anything request with item description, quantity, photo/reference, budget hint and preferred store.
- Create point-to-point pickup and drop-off requests using map pin plus readable address/building/street details.
- Review item, delivery, service and optional waiting fees before confirmation; show estimates as estimates.
- See courier offers where enabled, compare price and estimated arrival, choose one, or use automatic assignment if enabled.
- Track order state and courier location after assignment, subject to consent and privacy rules.
- Chat/call through authorized masked or in-app channels where configured; contact support and report an issue.
- View order history, receipts/price breakdown, cancellation terms and refunds status.

### Courier app (Android/PWA shell with mobile-first behavior)
- Courier onboarding, identity/vehicle/document review, availability toggle and service-zone selection.
- Receive nearby eligible requests with a clear accept/reject or offer action and a configurable response deadline.
- Show pickup and drop-off details at the appropriate stage; exact customer contact and sensitive address details are revealed only after authorization and assignment.
- Submit a price/ETA offer when offer mode is enabled; revise or withdraw only while policy permits.
- Navigate to pickup and destination; send location updates only while on an active job and while permission is granted.
- Use explicit lifecycle actions: accepted, heading to pickup, arrived, picked up, heading to drop-off, arrived, delivered, failed/return requested.
- Proof of pickup/delivery can be PIN, photo, signature, or merchant confirmation, controlled by tenant policy.
- Earnings, completed jobs, issue reporting, support and emergency/help action.
- Missed-offer timeout and availability behavior must be explicit; no silent acceptance.

### Merchant / store portal
- Merchant onboarding and approval, branches, coverage, operating hours and service status.
- Catalog, categories, products, options, stock/availability and prices where catalog mode is licensed.
- Receive and confirm orders; mark preparing, ready for pickup, handed to courier, completed/cancelled.
- Create a delivery request for an external order; see assigned courier and delivery status.
- Configure prep time, packaging notes, pickup instructions and branch-level service areas.
- Merchant staff roles and branch-scoped permissions; sales/order reports and support.

### Tenant operations and dispatch portal
- Live orders queue as the primary work surface, with clear SLA/age indicators and filters.
- Map view for pickup, drop-off, courier positions and active routes; show readable addresses, building numbers and street names where available.
- Dispatch modes: courier offers, manual dispatcher assignment, automatic eligible-courier selection, and merchant-preferred assignment, all controlled by tenant configuration.
- Configure service zones, distance/radius, operating hours, vehicle/courier eligibility, pricing rules, response windows and capacity.
- Handle cancellations, reassignment, failed delivery, disputes, refunds and incident escalation with audit history.
- Monitor courier online status and active workload without exposing unnecessary personal details.
- Operational reports: order volume, acceptance rate, offer response, pickup/delivery duration, cancellation, completion, service-zone demand and merchant performance.

### Support and platform owner
- Tenant support agents see only assigned tenant/cases and the minimum order/customer details required.
- Tenant supervisors can intervene within their tenant's configured scope; high-impact actions require reason and audit.
- Maaref platform owner has global commercial oversight, license controls, reseller controls and platform health view, but routine tenant order data access should be purpose-limited and audited.
- Emergency escalation path and customer/courier safety incident workflow.

## Core order lifecycle

Suggested states (tenant may configure allowed transitions, but cannot bypass server-side validation):
- draft
- quoted / awaiting customer confirmation
- searching_for_courier
- courier_offers_received
- courier_assigned
- merchant_confirmed (store orders)
- preparing (store orders)
- ready_for_pickup
- courier_to_pickup
- courier_arrived_pickup
- picked_up
- courier_to_dropoff
- courier_arrived_dropoff
- delivered
- failed_delivery
- cancellation_requested
- cancelled
- dispute / support_review
- refunded (financial outcome, not a substitute for operational history)

Keep separate state machines for merchant preparation, courier assignment, and financial settlement where needed. Preserve complete append-only event history.

## Courier offer and dispatch rules

- An offer is sent only to eligible couriers based on zone, availability, vehicle/capability, workload, and tenant policy.
- Offer window is configurable per tenant; the initial design reference is 45 seconds, not a universal hard-coded constant.
- Courier must explicitly accept, reject, or submit an offer; timeout is recorded as expired and never interpreted as acceptance.
- If a courier's offer is rejected by the customer, the same courier may submit another offer only if tenant policy permits; prior offers remain in history.
- If a courier is rejected or withdraws, the request may be offered to other couriers. Customer is asked whether to continue searching when no offer remains, rather than silently ending the request.
- Prevent multiple couriers from claiming the same job using transactional locking/atomic assignment.
- Once assigned, stop competing offers unless a controlled reassignment flow is started.
- For merchant delivery, merchant handoff confirmation and courier pickup confirmation must be separately recorded.
- Never reveal a customer's full private details to every courier who receives an unaccepted offer.

## Pricing and payments

- Support configurable delivery fee models: fixed, distance bands, zone, time/surge, waiting, return, bulky-item and merchant-specific rates.
- Separate item subtotal, delivery fee, service fee, waiting/extra fee, discount, tax (if applicable), deposit/preauthorization (if supported), collected amount, courier earning, merchant payable and platform commission.
- Show a transparent price breakdown before customer confirmation; distinguish estimate from final confirmed price.
- Support cash/offline settlement recording and optional licensed payment integrations; no payment gateway is assumed to exist.
- Preserve immutable price, commission, tax, and policy snapshots per order.
- Refunds, cash reconciliation, courier payout and merchant settlement require separate auditable states.
- No automatic charge, payout, or commission settlement without an explicitly enabled and tested integration.

## Maps, tracking and privacy

- Use map pin plus human-readable address fields for pickup/drop-off; avoid requiring customers to type latitude/longitude.
- Capture building number, street, landmark, floor/unit and delivery instructions as optional structured details.
- Show live courier location only during an active assigned order and only with permission.
- Use location sampling/rate limits appropriate to active delivery; stop collection when the job ends.
- Do not expose courier live location to unrelated tenants, customers, merchants, or support agents.
- Preserve a minimal route/event history for disputes according to retention policy; define deletion/retention controls.
- Handle GPS unavailable, stale location, permission revoked and network loss gracefully.

## Roles and scopes

- Tenant owner: tenant configuration, licenses visibility, all tenant operations, team and financial settings.
- Tenant administrator: operational configuration and staff, excluding ownership transfer/platform billing unless granted.
- Dispatcher: live order queue, offers, assignment, reassignment and exception handling within assigned zones.
- Merchant owner/manager: own merchant and branches only.
- Merchant staff: assigned branch orders and catalog tasks only.
- Courier: own profile, offers, assigned jobs, own earnings and support.
- Support agent: assigned cases and limited order actions; no unrestricted tenant-wide export or financial configuration.
- Finance: order financial snapshots, cash reconciliation, commissions and settlements; no unnecessary customer/courier private notes.
- Analyst/viewer: read-only reports within assigned tenant/branch/zone.
- Platform owner/reseller: commercial and delegated scopes only; reseller visibility limited to its downstream tenants.

All permissions must be enforced server-side, scoped by tenant and optionally branch/zone/merchant/courier, and audited. UI hiding is not security.

## Suggested owner-controlled license entitlements

- `delivery.modes.store.enabled`
- `delivery.modes.buy_anything.enabled`
- `delivery.modes.point_to_point.enabled`
- `delivery.courier_offers.enabled`
- `delivery.auto_dispatch.enabled`
- `delivery.merchants.max`
- `delivery.branches.max`
- `delivery.couriers.max`
- `delivery.monthly_orders.max`
- `delivery.service_zones.max`
- `delivery.staff.max`
- `delivery.live_tracking.enabled`
- `delivery.in_app_chat.enabled`
- `delivery.proof_of_delivery.enabled`
- `delivery.cash_reconciliation.enabled`
- `delivery.advanced_pricing.enabled`
- `delivery.white_label.enabled`
- `delivery.custom_domain.enabled`
- `delivery.advanced_reports.enabled`

The owner defines plans, prices, trial periods, quotas, availability, reseller grants and discounts. These are suggested entitlement keys, not live database fields or published prices.

## Tenant onboarding

1. Platform owner or authorized reseller creates a tenant and grants the delivery product/plan.
2. Tenant owner completes brand, contact, service-zone and policy setup.
3. Tenant selects licensed modes (store delivery, buy-anything, point-to-point, courier offers).
4. Tenant onboards merchants and branches, if relevant.
5. Tenant invites couriers and configures review/approval requirements.
6. Tenant configures pricing, offer window, dispatch policy, proof of delivery and support escalation.
7. Run a test order in a sandbox with customer, merchant, courier and dispatcher roles.
8. Activate production only after isolation, authorization, concurrency, location privacy and financial reconciliation tests pass.

## Release phases

1. Catalog and demo UX: product card, license configuration, tenant onboarding and non-production sample screens.
2. Role and entitlement matrix: owner, reseller, tenant, merchant, courier, dispatcher, support and finance.
3. Data/security design review: tenants, merchants, branches, courier profiles, service zones, orders, offers, assignments, tracking events, chat, pricing snapshots, settlements and audit.
4. Isolated database implementation and RLS/RPC/concurrency tests. Requires separate explicit approval before migrations.
5. Customer, courier, merchant and dispatch experiences.
6. Maps, active-job tracking, support and notification reliability.
7. Pricing, cash reconciliation, settlement and optional payment integrations.
8. Pilot with limited zones and invited merchants/couriers; regression-test Maaref core and booking product.
9. Release approval, production deployment and rollback plan.

## Acceptance criteria

- Tenant A cannot read, alter, export or infer tenant B's merchants, couriers, customers, orders, offers, chat, locations or financial records.
- Courier receives only eligible offers and sees sensitive details only after assignment and at the correct lifecycle stage.
- Two couriers cannot both win the same exclusive order under concurrent acceptance.
- Offer timeout never equals acceptance; expired/rejected/withdrawn offers remain auditable.
- Customer can reject an offer and continue searching without losing the order history.
- Customer sees clear price breakdown and confirms before a charge or final commitment.
- Live tracking stops when the order is no longer active.
- Merchant, courier, dispatcher and support permissions are isolated and tested.
- Cash, commissions, merchant payable and courier earnings reconcile from immutable order snapshots.
- Maaref internal courier/restaurant/bus flows and booking_management remain independent and pass regression tests.
- No production migration, deployment, or merge to main occurs without separate explicit approval.
