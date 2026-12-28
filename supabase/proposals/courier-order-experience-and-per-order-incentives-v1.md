# Courier order experience and per-order incentive policy — v1
Date: 2026-12-28
Status: owner-approved product specification; proposal only; no production changes.

## Owner-approved visual reference
The owner approved the supplied three-screen Maaref courier image as the visual reference:
1. New offer: map/route, offer countdown, accept and decline.
2. Order journey: order number, stage progress, restaurant details, navigation.
3. Customer handoff: customer delivery code and a separate collection-record action when required.

The three screens must be integrated with the existing courier app and its existing company-courier and independent-courier workflows. Do not replace or bypass the existing assignment, payment, handoff, proof, or privacy checks.

## Courier-facing order summary — strict display allowlist
The order summary visible to the courier may show only:
- Total order amount.
- Courier net earnings for this order.
- Delivery distance in kilometers.

Do not show per-unit product fees, platform fees, administration share, company shares, creditor balances, or internal accounting breakdowns in the courier order summary. Product fees remain calculated and recorded by the platform backend; hiding them is a presentation rule, not an accounting exemption.

Net earnings must be calculated from the correct courier source and applicable approved policy. Direct Maaref couriers and independent/platform couriers must not be calculated using the delivery-company 85/10/5 contract split. Do not display a guessed or client-authored amount. If the authoritative net amount is not available for an offered/in-progress order, show a clear pending-calculation state rather than a fabricated value.

## Per-completed-order incentive — separate from tier campaigns
The owner requests an administration-controlled incentive initially discussed as 4 EGP per completed eligible order. This is distinct from the existing four-tier campaign/reward system based on response speed, delivery performance, attendance, and completed volume.

Administration must be able to:
- Create a per-order incentive at any time.
- Set its amount (4 EGP is the current proposed/default amount, not a hard-coded immutable value).
- Target all eligible Maaref couriers, one or more existing courier groups, or a defined geographic area.
- Set start/end timestamps and activate, pause, or end the incentive.
- See the targeting scope and eligibility before activation.
- Apply policy changes prospectively; each eligible delivery must snapshot the incentive policy/version that applied to it.
- Prevent duplicate awards on retries and award only after server-confirmed successful delivery.
- Keep direct Maaref couriers and independent couriers in scope; do not target delivery-company couriers unless the owner explicitly requests that later.

An incentive award is a separate earnings ledger entry linked to the delivery and incentive policy. It must not be mixed with restaurant principal, custody debt, remittance debt, or product-unit fees. Existing tier-campaign approval and award flows remain separate.

## Existing backend facts verified read-only
- `list_my_delivery_tasks()` currently returns assignment id, delivery request id, title/details/city, assignment status, offered time, provider organization id, and provider name. It does not return authoritative order total, route distance, or per-order net earnings.
- `list_my_platform_delivery_tasks()` returns assignment id, delivery request id, title/details/city, priority, assignment status, offered time, offer expiry, and attempt number. It does not return authoritative order total, route distance, or per-order net earnings.
- `get_my_courier_earnings_by_order()` reports ledger-backed earnings for completed orders; it is not a source for a guaranteed offer-time estimate.
- Existing courier map routing returns authorized route endpoints, not a server-priced kilometer amount.
- Existing admin group management is represented by `admin_list_courier_zone_groups()` and the `courier_zone_groups` / `courier_zone_group_members` structures. Group membership, assigned supervisors, and admin-defined shift start assignments must remain unchanged.
- Existing company incentive campaigns are a different workflow and are not the per-order incentive requested here.

## Required implementation gates
1. Inspect the original checkout/order-total snapshot source and the current direct/free courier fee calculation before adding any order total or net amount to courier task RPCs.
2. Inspect authoritative distance/pricing data and confirm the 7 EGP/km rule for direct Maaref and independent couriers is applied from trusted server-side route data, not a browser-only OSRM estimate.
3. Inspect existing owner/admin authorization patterns and the exact group/area targeting representation before creating admin policy RPCs.
4. Add a versioned incentive policy and immutable per-delivery snapshot; no retroactive changes.
5. Award the incentive once, only on server-accepted delivery completion, with idempotency and compensating reversal handling.
6. Add isolated PostgreSQL regression tests for all/group/area targeting, policy changes, expiry/pause, duplicate completion, cancelled/failed delivery, and direct/independent courier separation.
7. Add courier UI tests asserting the strict three-field display allowlist and no unit-fee leakage.
8. Keep all schema work proposal-only until original migrations and isolated PostgreSQL tests are complete.

## Safety boundary
No production DDL/data writes, no production migrations, no change to the existing delivery-company 85/10/5 contract, no changes to courier group membership/supervisor/shift start assignments, no merge to main, and no deployment without explicit owner approval.


## Additional authorization and targeting audit (read-only)
- Platform courier-group administration uses `admin_check_platform_permission('couriers.read')` for listing and `admin_check_platform_permission('couriers.manage')` for group creation.
- Existing groups distinguish `courier_source='platform'` from `courier_source='company'`; a platform group has no organization id, while a company group is tied to a delivery-company organization.
- Geographic group areas are stored in `courier_operating_zones` and include `group_id`, polygon coordinates, active state, and display metadata. The existing group/zone membership model can therefore support scoped targeting without editing group membership or shift assignments.
- Existing group management function `admin_save_courier_zone_group` validates platform couriers against `platform_courier_profiles` and company couriers against company staff membership. A new Maaref-only per-order incentive must explicitly restrict its eligible courier source to the platform/direct Maaref cohort and must not include company groups.
- Existing company incentive campaign RPC `create_courier_incentive_campaign` is owner/admin/manager scoped to one company and is a target-completed-deliveries reward campaign. It is not reusable as the platform-wide per-order incentive without changing its meaning and scope.
- Existing four-tier platform reward campaigns are a separate administrative process and must remain untouched by the new per-order incentive feature.


## Route and price snapshot audit (read-only)
The existing `delivery_route_details` table contains:
- `road_distance_meters` and `road_duration_seconds`
- `quoted_delivery_fee_egp`, `pricing_rule_id`, `quote_created_at`, and `quote_expires_at`
- pickup/drop-off route coordinates and provider metadata

This is a better source for the courier's displayed distance and quoted delivery amount than recalculating price from a browser map. The next implementation must verify when this row is created/refreshed, whether it is guaranteed to exist before an offer, and whether its quote is the accepted immutable quote for both direct and independent courier paths. If missing or expired, fail closed and do not invent a net amount.

The new courier task summary should be sourced by a permission-checked server RPC that joins the assigned task to the immutable order total snapshot, the accepted route quote/distance, the applicable direct/platform compensation policy, and the applicable per-order incentive snapshot. The existing task-list RPCs should not be overloaded with client-calculated amounts.


## Owner-approved clarification — incentive controls and four-tier progress UI
The owner clarified and approved the following:
1. The per-order restaurant/courier incentive is NOT a fixed 4 EGP. The amount is fully configurable by platform administration; 4 EGP was only an example/previous discussion value. Admin can create, edit for future eligibility, activate, pause, or end it, and target all eligible Maaref direct/independent couriers, selected platform courier groups, or selected geographic operating zones. Effective dates and policy version are required. Do not include delivery-company couriers unless separately authorized.
2. The four-tier performance reward program is a separate system from the per-order incentive. A progress strip must be visible on every new order offer/card and in the courier's current shift/rewards view. It shows:
   - current campaign and current tier;
   - achieved progress toward each tier;
   - next tier target and remaining qualifying deliveries / other unmet conditions;
   - the reward amount configured for each tier, if the campaign permits showing it;
   - campaign time remaining and eligibility status.
3. Progress is computed from server-confirmed campaign metrics, not client estimates. The strip updates after each qualifying completed order and any validated attendance/response/delivery-speed metric.
4. On reaching a tier, the system sends an immediate in-app/push notification with a motivational message, e.g. "وصلت للفئة الثانية" and "باقي لك طلبان للفئة الثالثة". Notifications must be idempotent per courier + campaign + tier and must not claim an award before all tier conditions are met.
5. Tier reward credit is created only after the server validates all campaign conditions and the existing approval/funding rules. The per-order incentive and tier reward remain separate earning entries and separate policy records; neither may be duplicated or silently netted against the other.
6. Administration controls each tier's target thresholds, qualifying criteria (completed order count, response speed, delivery speed, attendance/shift conditions), reward amount, audience/group/area, campaign dates, budget, activation/pause, and audit history. Existing four-tier campaign mechanics remain distinct; do not repurpose company-scoped campaigns.
7. Existing admin-defined group membership, assigned supervisors, shift start points/radius/time, and effective dates must remain unchanged. Group/area targeting references existing entities only.
8. The courier order summary still displays exactly three values: total order amount, courier net earnings, and road distance. The tier-progress strip is a separate motivation component and must not expose unit fees, company/platform shares, or internal accounting breakdowns.


## Owner-approved scheduled incentives, advance notifications, and temporary peak shifts
The owner adds a distinct campaign scheduling and temporary-shift capability:

### Scheduled campaign preparation and advance notice
- Platform administration can prepare an incentive/reward campaign targeting one group, two groups, or any number of selected existing Maaref courier groups. The campaign may also use the existing eligible geographic targeting where applicable.
- Admin sets the campaign start and end date/time, reward/incentive rules, audience, and activation state before it begins.
- As soon as the campaign is scheduled/activated, the system sends an immediate advance notification to every targeted courier, including couriers who have not started their shift yet and couriers whose shift has already ended. The notification tells them what incentive/reward is coming and when it starts.
- Delivery must not depend on the courier currently being on shift or having the app open. Use the existing push/in-app notification infrastructure, persist notification records for later viewing, and retry transient delivery failures safely.
- Schedule a second start-time notification when the campaign actually begins if configured. Notifications are idempotent per courier + campaign + notification type/version and must not be duplicated by retries or edits.
- Editing a campaign after notification dispatch must create an auditable new version and send a clear update/cancellation notice to affected couriers when material details change. Past earned rewards remain unchanged.

### Optional temporary shift for non-peak scheduled couriers
- Administration may enable a temporary-shift offer for selected groups/couriers whose normal assigned shift is outside the peak window, when additional coverage is needed.
- The courier receives the offer in advance and can voluntarily start/accept a temporary shift during the admin-defined temporary window. Do not silently change their normal shift or force them online.
- The temporary shift has its own explicit start/end window and status, and must be linked to the courier's existing group and assigned supervisor/operating scope.
- Preserve the existing regular shift start point, radius, start time, effective dates, group membership, and assigned supervisor. A temporary shift is an additional, auditable exception; it must not overwrite or mutate the normal assignment.
- When the temporary shift is actually started and validated, the system activates a separate temporary-shift incentive of **5 EGP per successfully completed eligible order** during that temporary shift, if administration enabled that incentive for the campaign.
- The 5 EGP is not earned merely by receiving the notification, accepting an invitation, or starting the temporary shift; it is earned only for server-confirmed completed eligible orders within the temporary-shift interval. No award for orders outside the interval or duplicate completion retries.
- Admin controls whether the temporary shift is offered, eligible groups/couriers, offer/start/end windows, capacity if needed, and whether the 5 EGP per-order incentive is enabled. The currently specified incentive amount is 5 EGP; changes must be versioned and apply prospectively.
- Temporary-shift incentive is a separate earning entry and campaign type, distinct from (a) configurable per-order incentive, (b) four-tier performance rewards, and (c) any existing company compensation contract.
- Prevent overlapping temporary-shift sessions or duplicate incentive awards. Validate that the courier is eligible and within the assigned operational scope; use the existing supervisor assignment for any required approval.
- Show the courier a clear pre-start notice, countdown/start window, active temporary-shift status, eligible-order count, and accrued temporary-shift incentive. Do not expose unit fees or internal platform/company accounting shares.

### Tests and safety requirements
- Advance notification reaches targeted couriers whether off-shift, not yet started, or shift-ended; notification is persisted and safely retried.
- Multiple selected groups receive one notification per eligible courier, even if a courier appears through overlapping targeting.
- Campaign edits, pauses, cancellations, and start-time transitions generate the correct versioned notices without retroactive earnings changes.
- Temporary shift is voluntary, time-bounded, scoped to the existing group/supervisor, and does not alter regular shift assignments.
- The 5 EGP temporary-shift incentive is awarded only for successfully completed eligible orders within the active temporary session, exactly once.
- No overlap/duplicate session or reward; cancellation, failed delivery, and out-of-window completion produce no award.
- All implementation and tests remain isolated until verified. No production writes, no main merge, and no deployment without explicit owner approval.
