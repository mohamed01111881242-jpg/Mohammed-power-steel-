# Courier order display and per-order incentive — implementation gates
Date: 2026-12-28
Branch: feat/automatic-egypt-city-boundaries-2026-12-28
Status: read-only audit and implementation contract; no production changes.

## Owner-approved UI
Use the approved three-screen reference:
- New offer: map, distance, accept/decline and offer countdown.
- Order journey: progress steps, restaurant, navigation.
- Handoff: customer code and, when the selected policy requires it, record collection for supervisor approval.

The courier order summary has exactly three financial/route values:
1. Total order amount.
2. Courier net earnings for this order.
3. Road distance in km.

Never expose unit fees, platform/admin shares, company shares, or internal accounting breakdowns to the courier.

## Confirmed current frontend gaps
The current `courier.html` has separate renderers:
- Company/direct assignment list: `loadTasks()` → `list_my_delivery_tasks()`.
- Independent/platform list: `loadFreeCourierTasks()` → `list_my_platform_delivery_tasks()`.

Both existing task-list RPCs currently omit order total, accepted road distance, and a server-calculated net earnings amount. The current task cards therefore cannot safely display the requested three values. The UI must not calculate them from browser data or invent a fallback.

## Confirmed read-only backend findings
- `list_my_delivery_tasks()` returns assignment/request metadata and provider identity only.
- `list_my_platform_delivery_tasks()` returns assignment/request metadata, priority, and dispatch attempt timing only.
- `get_my_courier_earnings_by_order()` is based on ledger entries for recorded earnings. It is a historical earnings summary, not an authoritative quote for a newly offered/in-progress order.
- `delivery_route_details` contains `road_distance_meters`, `quoted_delivery_fee_egp`, `pricing_rule_id`, quote timestamps, and route provider. The task RPC must use the valid accepted quote for the delivery, not a browser map estimate.
- `restaurant_order_items` stores item quantities and line totals, but does not establish the final customer checkout total by itself. Do not sum item lines and present that as total due without recovering the authoritative checkout snapshot and extras/fees/discount/tax treatment.
- Existing `courier_zone_groups`, `courier_zone_group_members`, and `courier_operating_zones` provide the current group and polygon-area structures. Preserve memberships, assigned supervisors, and shift start assignments.
- Existing `courier_incentive_campaigns` / `create_courier_incentive_campaign` is a company-scoped completed-volume campaign, not the requested platform per-order incentive. Do not repurpose it.
- `platform_courier_wallet_ledger` and `courier_wallet_ledger` are distinct earnings ledgers for platform/independent and company couriers. The new per-order award must be written only to the correct existing earnings ledger, with unique idempotency tied to policy + delivery. Do not use earnings ledgers for custody or remittance debt.

## Pricing conflict that must be resolved before enabling offer-time net earnings
The owner's previously stated rule for direct Maaref and independent couriers is 7 EGP per road kilometer, less 15% administration share, plus a separately controlled per-completed-order incentive. However, a read-only inspection of currently active `delivery_pricing_rules` found active in-city rules at 8 EGP/km and active intercity rules at 12 EGP/km, with base/minimum fees. The active rule table therefore does not currently match the 7 EGP/km rule discussed with the owner.

Do not silently overwrite pricing rules or show an incorrect net amount. Before enabling the UI amount, reconcile whether the 7 EGP/km rule supersedes the current in-city/intercity pricing rules for the direct Maaref and independent cohorts, and define how base/minimum fees interact. This is a configuration/business-rule conflict, not a UI choice.

## Required trusted task-summary RPC contract
Implement separate permission-checked server-side task summary fields, or a shared server-side function used by both existing task list functions, that returns only:
- `order_total_egp`: immutable checkout total snapshot, not item-line sum.
- `road_distance_km`: accepted `delivery_route_details.road_distance_meters / 1000`, with quote validity enforced.
- `courier_net_earnings_egp`: server-calculated according to the courier's source and effective owner-approved compensation policy, including only a valid incentive snapshot when eligible.

The server must verify the authenticated courier owns the active assignment and must not expose customer address/contact before the existing restaurant payment confirmation and handoff gates. Keep the existing `get_delivery_handoff` privacy gate and customer proof flow unchanged.

If any authoritative source is missing, expired, or ambiguous, return an explicit unavailable/pending state and no numeric guess.

## Per-order incentive policy contract
This is separate from the existing four-tier reward/campaign program:
- Default proposed amount: 4 EGP per successfully completed eligible order, editable by platform administration.
- Audience: all eligible direct Maaref/platform couriers, selected platform courier group(s), or one/more active polygon operating zones.
- Delivery-company couriers are excluded.
- Admin permission: platform courier-management permission; company roles must not create or edit platform-wide policies.
- Policy lifecycle: draft → active → paused/ended; amount, target, effective start/end and creator are versioned.
- Every eligible delivery snapshots the active policy/version at the correct eligibility point. Future edits do not alter old deliveries.
- Award only after server-confirmed successful completion; unique delivery+policy key prevents duplicate credit.
- Award is separate from custody/remittance balances and separate from four-tier campaigns.
- Cancellation, refund, and correction use compensating ledger entries; never update/delete posted ledger history.
- When no campaign matches, no incentive award is created.

## UI wiring after backend contract exists
- Add the same compact three-tile summary to both task-card renderers.
- Only show the three allowed values; no unit-fee line or hidden accounting detail.
- The accepted design's three-stage navigation is layered onto existing task statuses and RPC actions; do not bypass existing accept, pickup, restaurant payment, collection approval, delivery code, photo/signature/GPS proof, or dispatch timeout logic.
- Add an admin-only section in the existing platform courier administration area, not in the courier app, with amount, all/group/area target, start/end, activate/pause, preview eligible count, and audit history.
- UI controls must call authorized RPCs; no client-side inserts into policy or ledger tables.

## Tests required in isolated PostgreSQL before migrations are promoted
1. Direct Maaref and independent courier source separation.
2. Delivery-company exclusion from platform per-order incentives.
3. All-courier, selected-group, and polygon-zone targeting.
4. Overlapping group/zone targets produce one award per eligible delivery, not multiple awards.
5. Policy edit/pause/expiry affects future eligibility only; prior snapshots remain unchanged.
6. Duplicate delivery-completion retries do not duplicate awards.
7. Failed/cancelled/unverified delivery produces no award.
8. Reversal/correction is append-only and idempotent.
9. Missing/expired route quote or checkout snapshot returns unavailable, not a fabricated number.
10. Courier UI contains only total, net earnings, and distance; no unit-fee or admin/company-share leakage.
11. Existing shift start points, group membership, supervisor assignment, and four-tier campaigns remain unchanged.
12. Existing restaurant payment and customer handoff privacy tests remain green.

## Safety boundary
This work is proposal-only until the original migration/source chain for checkout totals, delivery pricing, and courier ledgers is recovered and the complete implementation passes disposable PostgreSQL tests. No production DDL/data writes, no production migrations, no main merge, no deployment, and no change to group/shift/supervisor assignments.


## Original migration-source references recovered
- `supabase/migrations/20261202010000_delivery_routes_and_km_pricing.sql` creates `delivery_route_details` and `delivery_pricing_rules`, and defines the route/pricing foundation. It also restricts route changes after courier assignment.
- `supabase/migrations/20261202030000_delivery_pricing_management.sql` exposes the active pricing rules to platform admins/company managers. Company rules may override global rules; global rules are also considered.
- The read-only active-rule audit returned:
  - in-city: base 25 EGP, 8 EGP/km, minimum 25 EGP;
  - intercity: base 20 EGP, 12 EGP/km, minimum 100 EGP;
  - older active global rows also exist at 8 EGP/km in-city and 10 EGP/km intercity.
  The 7 EGP/km owner rule therefore needs an explicit effective pricing decision for direct Maaref and independent couriers. Do not assume it replaces company-specific pricing.
- `supabase/migrations/20261206033000_courier_per_order_earnings.sql` calculates historical net earnings from posted/approved ledger entries. It does not provide a prospective offer-time net quote.
- `supabase/migrations/20261213143635_restaurant_order_items_snapshots.sql` stores immutable item-level snapshots, but not the final checkout total snapshot needed for the courier display.
- `supabase/migrations/20261228250000_courier_reward_four_tiers.sql` implements the four-tier performance reward scoring. Keep it separate from the proposed per-order incentive.

## Explicit non-implementation decision
No changes were made to `delivery_pricing_rules`, no 7 EGP/km pricing rule was inserted, and no courier earnings calculation was changed. The live rule table is not modified by this proposal. First recover the authoritative direct/independent quote path and settle the 7-vs-8/12 pricing scope; then implement the offer summary using the accepted quote and the correct 15% administration calculation for the eligible courier sources.
