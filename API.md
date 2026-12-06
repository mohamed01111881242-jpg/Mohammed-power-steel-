# API and database notes

## Bus routes: outbound and return pairs

Migrations:
- `20261206111051_bus_route_outbound_return_pairing.sql`
- `20261206111249_snapshot_bus_trip_direction_label.sql`

### `public.bus_routes` additions
- `route_group_name text`: shared public/admin grouping name for the two directions of a route.
- `direction text`: `outbound` or `return`; defaults to `outbound` for existing rows.
- `paired_route_id uuid`: optional self-reference to the opposite-direction route.

### RPC
`public.bus_admin_set_route_direction(p_route_id uuid, p_route_group_name text, p_direction text, p_paired_route_id uuid default null) returns boolean`

- Requires `transport.manage`.
- Saves the route group and direction.
- If a paired route is supplied, verifies it is a different route, in the same service area and route group, and in the opposite direction; then writes the reciprocal pair reference.
- Does not create stops, fare rules, or prices. Those remain separately configured by the administrator.

### Admin workflow
1. Create the outbound route using its own fare rule and route name.
2. Create the return route using its own fare rule and route name.
3. Give both routes the same route group name.
4. Set one direction to `outbound` and the other to `return`.
5. Pair the second route with the first; the database writes the reciprocal link.
6. Configure each direction's stops and segment fares independently. Return stops must be entered in reverse travel order.

### Planned Obour route groups (not activated automatically)
- New Obour: Youth Point → Obour 2 → Obour 3 → New Obour, District 16; add individual boarding/alighting stops inside each broad area.
- Old Obour: Youth Point → District 1; additional separate route groups can connect District 1 → District 2 and onward. Each has its own return direction.
- These are route planning instructions only. Exact stop names, map coordinates, fare rules, and segment prices must be supplied and approved in the admin panel before a route is activated.

## Existing route booking APIs
New trips snapshot the route group and direction into `bus_trips.route_label` (e.g. `مجموعة الخط · ذهاب · اسم المسار`) so customers can distinguish outbound and return trips. The route stop, segment fare, capacity and waitlist RPCs are defined in the corresponding timestamped SQL migrations under `supabase/migrations/`. This file should be updated whenever a public RPC or database contract changes.

## Bus route stop areas (admin UI)

- A route stop's existing `district_name` field is used as its major-area/group label (for example, `العبور 2` or `العبور 3`); no new database table or migration is required.
- In `bus-routes-admin.html`, administrators select an existing area for the current route or add a new area name, then save each detailed stop with its own exact name, order, stop type, coordinates, and expected minutes.
- The stop list is displayed grouped by major area while preserving the route-wide stop order. Fare selectors show both the area and stop name to reduce selection mistakes.
- A newly typed area is only persisted when its first stop is saved. Areas with no saved stops are not database records.
- Routes remain inactive until their stops, directional segment fares, and activation checks are completed. Do not prepopulate approximate stops, coordinates, or prices.

## Bus route activation and safe editing

Migration: `20261206113000_bus_route_activation_readiness.sql`

### Activation contract: `public.bus_admin_set_route_active(p_route_id uuid,p_is_active boolean)`

When activating, the database requires:
- A non-empty route group and a currently active fare rule.
- At least two active stops; the first permits boarding and the last permits alighting.
- Non-decreasing `expected_minutes_from_start` values in stop order.
- A positive segment fare for every valid downstream boarding-to-alighting stop pair.
- If an opposite-direction route is linked, the pairing must be reciprocal, in the same service area and route group, and use the opposite direction.

Activation/deactivation is written to `platform_admin_audit_log`. Deactivation is blocked while the route has open/full trips.

### Safe editing
- `bus_admin_save_route_stop`, `bus_admin_save_segment_fare`, and `bus_admin_delete_route_stop` reject changes while the route is active. Admin must deactivate it first, make changes, then pass activation checks again.
- New routes are saved inactive. The route-save RPC never changes activation state (even if a caller passes `p_is_active`); only `bus_admin_set_route_active` can activate/deactivate a route. Existing routes retain their current active state when metadata is saved.
- The UI runs a readiness preview, but the database RPC is authoritative and repeats the checks.

- `bus_admin_save_route` blocks name/description edits on active routes; `bus_admin_set_route_direction` blocks group/direction/pair changes while the route (or an affected active paired route) is active. The admin form also locks these controls until deactivation.

## Bus user-interface visibility

- The driver route selector only lists fare rules that are linked to a route with `bus_routes.is_active = true`, matching the service area and vehicle type. An active fare rule alone is not sufficient to show a route or start a trip.
- The driver start-trip RPC independently verifies the driver's approval, active fare rule, matching service area/vehicle type, active route, and at least two active route stops. The UI filter is a usability layer; the RPC remains authoritative.
- The customer trip list is populated from open/full trips that have not closed boarding. Trips are created by `bus_start_trip` only after the active-route checks pass. The UI always lets customers inspect a trip and choose either booking or waitlist; it does not decide eligibility from the trip-wide `available_seats` value. Booking/waitlist is evaluated for the exact selected stop segment, and the server rejects waitlist enrollment when enough seats are already available for that segment. Booking is revalidated server-side against route stops, stop order, segment availability, and an approved segment fare.
- When a confirmed booking is cancelled or a passenger is marked `no_show` before boarding closes, the database rechecks waiting requests in queue order and automatically promotes eligible requests for the newly available segment capacity, then notifies the customer. Closing boarding stops further waitlist promotion.
- The bus admin dashboard links directly to the separate route/stops approval screen. Customer route labels snapshot the route group and direction (`ذهاب` / `عودة`) when the driver opens a trip.

## Negotiated final agreement API

### `public.propose_negotiated_agreement(p_session_id uuid, p_final_terms jsonb) returns uuid`
- Requires an authenticated owner, admin, or manager of the provider organization in the negotiation session.
- Rejects users who represent both parties, closed sessions, invalid prices, or missing scope/payment/warranty terms.
- Creates the single final agreement for the session, or revises an unapproved/rejected proposal while clearing any prior approvals.
- Does not allow replacing terms after either party has approved; a partially approved agreement must be accepted by the other party or handled separately.
- Sets the session to `awaiting_customer_approval` and returns the agreement UUID.
- Execution is granted to `authenticated` and `service_role`, not `anon`/PUBLIC.

### `public.approve_negotiated_agreement(p_agreement_id uuid) returns text`
- Requires an authenticated owner, admin, or manager on exactly one side of the agreement.
- The agreement becomes `agreed` only after both customer and provider approvals; otherwise returns `awaiting_other_party`.
