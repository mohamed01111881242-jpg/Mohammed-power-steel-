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

- The existing `district_name` field stores the major-area/group label (for example, `العبور 2` or `العبور 3`); no extra table or schema migration is needed.
- Administrators can select a saved area or add a new area name, then save detailed stops with their own order, type, coordinates, and expected minutes.
- The admin list groups stops by area while preserving route order; fare selectors show both area and stop name.
- A newly typed area is persisted only when its first stop is saved. No sample coordinates or fares are inserted.

## Bus route activation and safe editing

Migration: `20261206113000_bus_route_activation_readiness.sql`

- Saving a route always leaves a new route inactive; only `bus_admin_set_route_active(p_route_id, p_is_active)` can activate or deactivate it.
- Activation requires an active fare rule, route group and direction, at least two active stops, valid boarding/alighting endpoints, non-decreasing stop times, and positive fares for every valid downstream stop pair.
- Any linked outbound/return pair must be reciprocal and match service area, group, and opposite direction. An active paired route cannot be silently relinked or have its group/direction changed.
- Stops, segment fares, and route identity cannot be edited while active or while open/full trips exist. Activation and deactivation are written to the admin audit log.
- Frontend readiness is advisory; database RPC checks remain authoritative. Apply the migration only to the correct Maaref Supabase project after schema review.
