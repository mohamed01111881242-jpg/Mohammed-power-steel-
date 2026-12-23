# Sports GPS — Two-Facility Acceptance Test

**Status:** test specification only; no live tenant, facility, user, location permission, or device has been created or exercised.
**Target branch:** `feature/maaref-commercial-platform`
**Purpose:** prove that two facilities in the same branch retain independent verified GPS points and that the player app opens directions to the exact selected facility.

## 1. Synthetic fixtures

Use only these artificial coordinates in a disposable test environment. They are test values, not real venue addresses.

| Fixture | Facility | Latitude | Longitude | Initial status |
|---|---|---:|---:|---|
| FAC-A | Synthetic Seven-a-side Pitch Site | 30.000000 | 31.000000 | pending_verification |
| FAC-B | Synthetic Five-a-side Pitch Site | 30.100000 | 31.200000 | pending_verification |

Create two synthetic resources, one under each facility. Keep both facilities under the same synthetic tenant and branch to prove facility-level location separation rather than relying on branch separation.

Synthetic actors:
- Tenant owner: may view both facilities and verify/correct their locations.
- Branch manager: may manage the pin and verify only within the assigned branch when granted the relevant permissions.
- Reception: may view verified facility locations but cannot verify or change them without explicit permission.
- Player A and Player B: may view public-to-customer facility details and request directions; they must not read staff GPS metadata or edit facility coordinates.
- Unrelated tenant user: must receive no facility data.

## 2. Required state transitions

1. Create FAC-A and FAC-B with coordinate pairs and `pending_verification`.
2. Confirm neither facility displays an active Directions action before verification.
3. Verify FAC-A only. FAC-A becomes navigation-ready; FAC-B remains pending and has no Directions action.
4. Verify FAC-B. Both become navigation-ready with distinct points.
5. Change FAC-A's point to a third synthetic value (30.010000, 31.020000) through the authorized correction workflow. The operation must increment `location_version`, preserve an audit event with old/new point, actor, source, reason and timestamp, and leave FAC-B unchanged.
6. Confirm stale cached FAC-A map data refreshes after the version changes; FAC-B cache remains valid.
7. Mark FAC-B `needs_correction`. Its Directions action is hidden/disabled with an explanatory state; FAC-A remains navigable.

## 3. Exact destination assertions

The app must construct the destination from the selected facility's verified coordinates, in latitude-then-longitude order.

| Selected facility | Expected destination query |
|---|---|
| FAC-A initial | `destination=30.000000,31.000000` |
| FAC-B initial | `destination=30.100000,31.200000` |
| FAC-A after correction | `destination=30.010000,31.020000` |

Expected URL template:
```
https://www.google.com/maps/dir/?api=1&destination={latitude},{longitude}&destination_place_id={optional_place_id}
```
The implementation may omit `destination_place_id`; it must never replace or reorder the coordinate pair. Encode the facility label separately. Do not insert a fabricated place ID.

## 4. Data validation and authorization cases

- Reject latitude outside [-90, 90] and longitude outside [-180, 180].
- Reject a one-sided coordinate pair (latitude without longitude or vice versa).
- Reject NaN/infinity before serialization; database numeric columns must never receive non-finite values.
- Reject `verified` unless both coordinates, verifier identity and verification timestamp are present and server-controlled.
- A staff member without `sports.location.manage` cannot submit a pin update.
- A staff member with manage but without `sports.location.verify` may submit a pending correction but cannot publish it as verified.
- A user from another tenant or branch cannot view protected facility records or change coordinates.
- A player cannot mutate location fields or verifier metadata.
- A failed correction leaves the previous verified point and version unchanged.
- Two concurrent corrections use optimistic version checking; one stale update must fail rather than overwrite the newer point.

## 5. Android device acceptance matrix

Run on a real Android phone for both facility app and player app. Record device model, Android version, app version/build, test date, and pass/fail evidence.

| Scenario | Expected result |
|---|---|
| Facility staff grants foreground precise location | Current device point is offered as a draft pin with accuracy estimate; it is not auto-verified |
| Facility staff grants approximate location | Show approximate accuracy and require manual pin confirmation |
| Facility staff denies location permission | Manual map pin remains usable; no crash |
| Device GPS unavailable / airplane mode | Existing saved point remains visible; new capture explains unavailable GPS |
| Player has Google Maps installed | Directions opens Maps with exact facility destination |
| Player does not have Google Maps installed | Browser or supported map fallback opens with exact destination |
| Player denies location permission | Directions still opens; origin can be selected manually |
| App returns from Maps | Booking/facility screen remains intact |
| Facility location is unverified | No active Directions CTA; show pending/correction message |

## 6. Evidence required to mark PASS

For each case retain:
- Test case ID and pass/fail.
- Synthetic facility ID (never a real customer ID).
- Expected and actual latitude/longitude.
- Expected and actual destination URL after decoding.
- Screenshot of facility pin preview and player map destination, with personal location obscured.
- App/device build identifiers.
- Relevant safe audit event fields for location corrections.

A screenshot of a map preview alone is not enough: verify the actual deep-link destination coordinates.

## 7. Release gates

- **Schema gate:** reviewed migration in disposable database; coordinate constraints and status checks pass.
- **RPC gate:** authorized location update/verify RPCs enforce tenant, branch, role and permission checks; no direct APK table writes.
- **App gate:** both APK roles tested on a real Android device, including permission-denied and Maps-not-installed paths.
- **Isolation gate:** FAC-A correction never changes FAC-B; unrelated tenant/player cannot mutate either location.
- **Approval gate:** no migration is applied and no live tenant/facility is provisioned until the concrete migration and test plan receive explicit approval.

## 8. Current limitations

This specification does not claim that the Android apps currently implement the workflow, that Google Maps deep links have been exercised, or that any database/RPC behavior has passed runtime tests. It defines the evidence needed before those claims can be made.
