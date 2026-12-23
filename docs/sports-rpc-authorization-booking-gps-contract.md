# Sports Pilot — RPC Authorization, Booking Transactions & GPS Contract

**Status:** Proposed engineering contract — documentation only.  
**Target branch:** `feature/maaref-commercial-platform`  
**Scope:** Sports facility booking pilot; no database changes, migrations, RPC deployment, grants, policies, tenant provisioning, or production writes are authorized by this document.

## 1. Non-negotiable architecture rules

1. Every operation is tenant- and branch-scoped. A caller must never gain access by guessing a UUID.
2. Every protected RPC authenticates the caller from the server-side auth context; never accept a caller-supplied user ID as proof of identity.
3. Validate active tenant membership, active branch staff membership (where applicable), role, explicit permission, active product/license, and feature entitlement on every write and protected read.
4. A branch resource belongs to exactly one branch and tenant. Enforce ownership through composite foreign keys and repeat it in transaction predicates.
5. Booking writes, status events, payment ledger entries, and audit events are atomic.
6. All timestamps are server-generated. Client timestamps are informational only.
7. Do not expose public booking or payment collection in the pilot. Manual payment recording is an internal operational record, not proof of bank settlement.
8. No real minors in pilot data. Synthetic test accounts only.
9. GPS coordinates are part of the canonical facility profile and are the destination used by player navigation.
10. Keep the booking engine reusable: facility/resource concepts are sports template data, not hard-coded assumptions in the generic commercial tenant layer.

## 2. GPS and facility-location contract

### 2.1 Canonical data

The branch/facility profile must store a verified map point:
- `latitude`: decimal degrees, required for a facility to be marked navigation-ready; range -90..90.
- `longitude`: decimal degrees, required for a facility to be marked navigation-ready; range -180..180.
- `location_status`: `missing | pending_verification | verified | needs_correction`.
- `location_verified_at`, `location_verified_by`: server-managed verification audit fields.
- `location_source`: controlled value such as `map_pin | device_gps | admin_correction`; do not treat a typed street address as coordinate verification.
- `address_text`, `landmark_text`, `city/area`: human-readable fallback and display context; never replace the coordinates as the navigation destination.
- Optional `location_accuracy_m`: reported device accuracy in metres when captured from device GPS. Reject non-finite or negative values; display low-confidence capture for staff confirmation.

The coordinates should be stored on the canonical facility/branch location record selected by the schema review. Do not create competing independent location fields on every resource. If one branch has multiple physically separate facilities, each facility must own its own map point.

### 2.2 Staff setup and verification

- During facility setup, authorized staff can place/move a pin on a map or capture the device's current GPS location. Save the point initially as `pending_verification`; capturing a device fix does not automatically verify the public destination.
- Show the pin on a map preview with the address/landmark text before saving.
- Require explicit confirmation before setting `location_status = verified`.
- Only a branch manager or tenant administrator/owner with `sports.location.verify` may verify or approve a correction. Staff who only have `sports.location.manage` may submit a new pin as pending verification but cannot publish it as verified. The server stamps verifier identity/time; the client cannot submit trusted verification fields.
- Record old and new coordinates, actor, timestamp, source, and reason in the audit trail. Do not silently overwrite a verified location.
- If coordinates are absent or invalid, the facility can remain in setup but must not be advertised as navigation-ready.
- If coordinates are changed, increment `location_version`, invalidate stale cached map links and publish the new verified point only after confirmation. Keep the old/new point, source, accuracy, actor, reason and timestamp in an append-only audit event.

### 2.3 Player experience

- Facility detail and booking confirmation show a map preview, facility name, address/landmark, and a clear **Directions / الاتجاهات** action.
- The action opens a platform map deep link using the exact verified latitude/longitude (for example, a Google Maps directions destination URI); it must not substitute the player's current location as the destination.
- The map application obtains the player's current location from the device only after OS permission is granted. The player can still open directions by choosing an origin manually if location permission is denied.
- Never collect or continuously track player location merely to show facility directions. No background player tracking is required for this feature.
- Do not expose staff personal GPS, private home locations, or raw device traces.
- Navigation link should include a human-readable facility label but coordinates remain authoritative.
- On Android, verify deep-link handling when Google Maps is installed and when it is not; provide a browser/map fallback. On iOS/web, use a compatible universal/web map URL.
- The app must not claim live ETA or turn-by-turn navigation itself; those are provided by the selected map application.


### 2.5 App integration contract (facility app and player app)

**Facility / venue app**
1. Setup screen requests foreground location permission only when the staff member chooses “Use my current location”; manual map-pin placement remains available.
2. Show the selected pin, coordinates (for staff review), accuracy estimate when available, address/landmark and a map preview before save.
3. Save through a future authenticated location RPC with `facility_id`, `latitude`, `longitude`, `location_source`, `location_accuracy_m`, and a client idempotency key. The server derives the actor from `auth.uid()` and checks tenant, branch, active staff membership and `sports.location.manage`.
4. New or changed points become `pending_verification`; a separately authorized verify action sets `verified` and server-managed verifier/time. No direct table writes from the APK.
5. Show clear states: Missing location, Awaiting verification, Verified, Needs correction. A manager can request correction with a reason; never silently overwrite the previous point.

**Player app**
1. Facility details, booking result and booking history resolve the facility's current verified point from an authorized read response.
2. Show a map preview and an “الاتجاهات” action only when both coordinates exist and `location_status = verified`.
3. Build a map directions destination from the exact stored pair (latitude first, longitude second), with a facility label. Example Android/web-compatible Google Maps URL shape: `https://www.google.com/maps/dir/?api=1&destination={latitude},{longitude}`; URL-encode the label. This is a template, not a hard-coded destination.
4. The map app obtains the player's origin under its own OS permission flow. Denial of player-location permission must not block opening directions; the player can choose an origin manually.
5. If location is missing/unverified, show the address/landmark and “الموقع قيد المراجعة” without a misleading directions button. Do not silently fall back to an approximate address.
6. Refresh cached facility coordinates when `location_version` changes. Existing bookings retain their facility ID; navigation uses that facility's currently verified location.

**Device and privacy boundaries**
- Foreground-only location capture for facility staff; no continuous/background tracking is needed.
- Player location is not uploaded to Maaref for this directions feature.
- Handle permission denied, approximate location, unavailable GPS, offline mode, Google Maps installed/uninstalled, and Android browser fallback.
- Real-device deep-link and map-destination verification is a release gate; a successful APK build alone is not proof.

### 2.4 GPS validation and test cases

- Valid coordinate boundary values are accepted; out-of-range, null (when navigation-ready), NaN, and infinity are rejected.
- Latitude/longitude order must be explicit and tested to prevent swapping.
- Test a known synthetic point against a map preview and verify the opened directions destination matches it exactly.
- Test inaccurate device GPS, permission denied, approximate location, offline setup, and manual pin correction.
- Test a facility moved after a player saved an old booking: booking references the facility, and its directions action uses the currently verified facility point while preserving the booking's original facility identity.
- If a facility is temporarily closed or location needs correction, show a warning and disable the directions CTA only when no verified point exists; do not invent a destination.

## 3. Roles and permission matrix

| Actor | Facility/resource configuration | Staff management | Booking create | Booking operational actions | Manual payment record | Reports |
|---|---|---|---|---|---|---|
| Tenant owner | All branches in own tenant | All branches in own tenant | As customer or authorized staff context | All branches in own tenant | Explicit finance permission | Tenant scope |
| Tenant administrator | Only granted branch scopes | Only granted staff scope; cannot elevate beyond own authority | As authorized | Granted branch scopes | Explicit finance permission | Granted scope |
| Branch manager | Assigned branch | Assigned branch, excluding owner/admin escalation | Yes | Confirm/reject/cancel/reschedule in branch | Only if separately granted | Assigned branch |
| Booking desk/reception | No pricing/role admin by default | No | Yes | Confirm/reject/cancel/reschedule per permission | No by default | Operational limited |
| Accountant read-only | No | No | No | No | No write; may view ledger if permitted | Financial read-only |
| Customer/player | No | No | Own booking only | Cancel/reschedule own booking subject to policy; no staff confirmation | No | Own booking history only |
| Unrelated tenant user | No | No | No | No | No | No |
| Anonymous | No protected operations | No | No public booking in pilot | No | No | No |

Permission names are illustrative contract identifiers and must be mapped to the platform's canonical permission catalog before implementation:
- `sports.facility.read`, `sports.facility.manage`, `sports.location.manage`, `sports.location.verify`
- `sports.resources.read`, `sports.resources.manage`
- `sports.hours.manage`, `sports.closures.manage`, `sports.pricing.manage`
- `sports.staff.read`, `sports.staff.invite`, `sports.staff.manage`
- `sports.bookings.create`, `sports.bookings.read`, `sports.bookings.manage`
- `sports.bookings.confirm`, `sports.bookings.reject`, `sports.bookings.cancel`, `sports.bookings.reschedule`
- `sports.payments.manual.record`, `sports.payments.read`
- `sports.reports.read`

No role name alone is sufficient: the permission and branch scope must also pass.

## 4. Common authorization sequence

Every protected RPC must perform checks in this order, inside the trusted server-side function:
1. Require authenticated `auth.uid()`; reject anonymous callers.
2. Resolve target tenant and branch from the requested record or explicit input; reject missing/ambiguous scope.
3. Confirm tenant is active and not suspended.
4. Confirm caller has an active membership in that exact tenant.
5. For staff actions, confirm active staff membership in that exact branch and that the linked organization/user identity matches the same authenticated user. A tenant membership is not proof of branch membership.
6. Confirm role is permitted for the requested action.
7. Confirm explicit permission and branch/resource scope.
8. Confirm product license is active and includes the booking product.
9. Confirm required feature entitlement is enabled and any quota/limit is not exceeded.
10. Validate the business state and inputs.
11. Perform the write under appropriate row locks and transaction constraints.
12. Write audit/status/ledger records atomically.
13. Return only fields authorized for the caller's scope.

Any failure must abort the transaction. Do not return sensitive existence details for records outside the caller's scope; use a consistent not-found/forbidden response policy.

## 5. Proposed RPC contracts

Names below are proposed. They are not deployed and must be reconciled with existing database naming conventions before implementation.

### 5.1 `sports_owner_provision_branch`

**Purpose:** Provision the pilot branch and its first facility/resource through an authorized platform-owner workflow.

**Inputs:** `tenant_id`, `branch_id` (existing canonical commercial branch), facility name, address/area/landmark, timezone, currency, latitude, longitude, location source, optional accuracy, initial facility/resource attributes.

**Authorization:** platform owner permission for tenant provisioning; target tenant must be active/eligible. This is not callable by an ordinary tenant owner unless a separate tenant-scoped branch-creation RPC is designed.

**Validation:** branch belongs to tenant; tenant has the sports booking product and pilot entitlement; timezone is valid IANA; currency is supported; coordinates are in range; facility/resource names non-empty; no duplicate canonical facility mapping.

**Transaction:** create sports branch profile, facility, and initial resource atomically; record location as pending verification unless the authorized actor explicitly verifies it under `sports.location.verify`; append audit events.

**Output:** created IDs, tenant/branch IDs, setup state, location verification state. Never return credentials or secrets.

### 5.2 `sports_branch_invite_staff`

**Inputs:** `tenant_id`, `branch_id`, invitee identity (verified user ID or normalized email through the approved invitation flow), role, permission set, optional expiry.

**Authorization:** active tenant owner/admin or branch manager with `sports.staff.invite`; inviter cannot grant a role/permission above their own authority.

**Validation:** tenant membership and branch organization linkage are consistent; invitee identity is resolved securely; no duplicate active invite; role is in allowlist; permissions are subset of grantable permissions; owner/admin roles cannot be assigned by branch manager.

**Transaction:** create invitation/pending membership using the platform's canonical invite model; audit inviter, target, role, scope, and expiry. Do not create an active membership until invitation acceptance is verified.

**Output:** invitation ID, masked target, role, status, expiry.

### 5.3 `sports_branch_update_staff`

**Inputs:** tenant, branch, staff membership ID, new allowed role/permissions/status.

**Authorization:** owner/admin or branch manager with `sports.staff.manage`; cannot modify tenant owner or elevate self.

**Validation:** target membership belongs to exact tenant and branch; protect last active branch manager where policy requires; prevent privilege escalation.

**Transaction:** update status/permissions and append audit record with before/after values. Revocation must take effect immediately for subsequent RPC calls.

**Output:** membership ID, effective status, permissions summary.

### 5.4 Resource configuration RPCs

#### `sports_resource_update_hours`
Inputs: tenant, branch, resource, weekday intervals, effective date range.
- Require `sports.hours.manage`.
- Validate resource scope, timezone, interval ordering, no overlaps, valid local wall-clock values, and explicit overnight-window semantics.
- Reject ambiguous or overlapping weekly hours.
- Replace only the specified effective configuration atomically; audit old/new schedule.

#### `sports_resource_create_time_block`
Inputs: tenant, branch, resource, start/end timestamps, reason, block type.
- Require `sports.closures.manage`.
- Lock resource row; validate positive duration, timezone interpretation, no conflicting active booking unless a separate controlled maintenance override/cancellation flow is used.
- Prevent booking creation inside the block.
- Audit creator, reason, and affected interval.

#### `sports_resource_upsert_price_rule`
Inputs: tenant, branch, resource, day/time/date range, price, currency, priority.
- Require `sports.pricing.manage`.
- Validate currency equals tenant/branch policy, price is non-negative, ranges valid, no ambiguous same-priority overlap.
- Resolve pricing deterministically on the server; client-supplied price is never authoritative.
- Audit every change and preserve historical booking price snapshots.

### 5.5 Booking lifecycle RPCs

#### `sports_booking_create`
Inputs: tenant, branch, resource, start/end, customer intent/idempotency key, optional team/notes permitted by policy.
- Customer: create only for self; staff: require branch scope and `sports.bookings.create`.
- Validate active entitlement, resource enabled, working hours, closures, lead-time/cutoff rules, duration, capacity, server-calculated price, and customer eligibility.
- Lock the resource row with `FOR UPDATE` before conflict check; re-check overlap inside the same transaction. Do not rely only on a prior client availability query.
- Enforce idempotency: same key + same normalized request fingerprint returns the original booking; same key + different fingerprint returns an idempotency conflict.
- Create booking, initial status event, and audit event atomically.
- Return booking summary, server-calculated price snapshot, status, and facility's verified map point if the caller is allowed to see it.

#### `sports_booking_confirm`
Inputs: tenant, branch, booking ID, expected version/status.
- Require `sports.bookings.confirm` and active branch staff.
- Lock booking row; require pending state; revalidate resource availability and entitlement.
- Confirm once only; append status event and audit atomically.
- Reject stale version/status with a conflict response.

#### `sports_booking_reject`
Inputs: tenant, branch, booking ID, reason code and optional safe note.
- Require `sports.bookings.reject`.
- Lock booking; only pending booking may be rejected; reason code allowlisted; event and audit atomic.

#### `sports_booking_cancel`
Inputs: tenant, branch, booking ID, actor reason, expected version.
- Customer may cancel only own booking within configured policy; staff requires `sports.bookings.cancel`.
- Lock booking; calculate cancellation eligibility on server; never infer refund or settlement from cancellation.
- Append status event and audit. Preserve any manual payment ledger entries.

#### `sports_booking_reschedule`
Inputs: tenant, branch, booking ID, new resource/time, idempotency key, expected version.
- Customer may reschedule own booking only within policy; staff requires `sports.bookings.reschedule`.
- Lock old and new resource rows in deterministic ID order to avoid deadlocks; lock booking; revalidate hours, closures, price, entitlement, and overlap.
- Move booking atomically; preserve old schedule in event/audit; create no partial state if target slot conflicts.
- Same idempotency key + same fingerprint returns prior result; mismatched fingerprint conflicts.

#### `sports_booking_record_manual_payment`
Inputs: tenant, branch, booking ID, amount, currency, method label, received-at note/reference, idempotency key.
- Require `sports.payments.manual.record`; accountant/reception only if explicitly granted.
- Lock booking; validate amount/currency and allowed booking state; reject duplicate idempotency key; append immutable ledger entry and audit event.
- Do not overwrite/delete prior entries; corrections use reversal/adjustment entries with reason and actor.
- Output clearly labels this as a manual record, not gateway-verified settlement.

### 5.6 Read/report RPCs

#### `sports_branch_dashboard`
Inputs: tenant, branch, date range, optional filters.
- Require `sports.bookings.read` and branch scope.
- Return operational counts and booking summaries only within the branch; mask customer contact details unless a separate permission permits disclosure.
- Include resource/facility verified GPS point for authorized staff and player-facing booking detail.

#### `sports_branch_reports`
Inputs: tenant, branch, date range, report type.
- Require `sports.reports.read`; financial fields additionally require `sports.payments.read`.
- Enforce bounded date range and branch scope; aggregate by default; avoid leaking other branches or tenants.
- Distinguish booked value, manually recorded receipts, cancellations, and outstanding amounts. Do not call manual receipts verified revenue.

## 6. Error contract

Use stable machine-readable codes (exact SQLSTATE mapping to be selected during implementation):
- `AUTH_REQUIRED`
- `TENANT_NOT_FOUND` / `BRANCH_NOT_FOUND`
- `TENANT_INACTIVE`
- `MEMBERSHIP_REQUIRED`
- `BRANCH_MEMBERSHIP_REQUIRED`
- `PERMISSION_DENIED`
- `LICENSE_INACTIVE`
- `ENTITLEMENT_DISABLED` / `ENTITLEMENT_LIMIT_REACHED`
- `INVALID_INPUT` / `INVALID_TIME_RANGE` / `INVALID_GPS_COORDINATES`
- `LOCATION_NOT_VERIFIED`
- `RESOURCE_UNAVAILABLE` / `BOOKING_OVERLAP`
- `INVALID_BOOKING_STATE` / `STALE_VERSION`
- `IDEMPOTENCY_CONFLICT`
- `PAYMENT_ENTRY_DUPLICATE`

Do not leak whether an unrelated tenant's booking/resource exists.

## 7. SECURITY DEFINER and grants requirements

For every future SECURITY DEFINER RPC:
- Set a minimal fixed `search_path` (prefer empty path and fully qualified object references).
- Derive identity from `auth.uid()`; never trust caller-supplied identity.
- Revoke execution from `PUBLIC` and `anon` by default; grant only to the required authenticated role, unless a separately reviewed public endpoint is intentionally designed.
- Keep the public tenant storefront separate; this contract does not change it.
- Validate all tenant/branch/resource relationships inside the function, not only in the UI.
- Avoid dynamic SQL; if unavoidable, quote identifiers and values safely.
- Keep authorization helpers private and test them against missing, inactive, cross-tenant, and cross-branch memberships.
- Do not treat RLS enabled as proof that access is correctly authorized. Review policies, grants, and RPC execution paths together.
- No grants, revokes, policies, or function changes are performed by this document.

## 8. Concurrency, integrity, and audit invariants

- Booking conflict checks must occur after locking the resource row and inside the same transaction as insert/update.
- Define overlap as half-open intervals `[start, end)`: adjacent bookings where one ends exactly when the next starts are allowed.
- All timestamps are stored consistently (UTC instants) and displayed in the branch IANA timezone.
- Validate daylight-saving gaps/folds for timezones that use them; Egypt timezone rules must come from the maintained timezone database, not hard-coded offsets.
- A booking stores a price snapshot and currency at creation/reschedule; later price-rule edits do not rewrite past bookings.
- Status events and audit events are append-only to application roles; corrections are additional events.
- Do not cascade-delete bookings, payment ledger entries, or audit history when a resource/tenant is archived.
- Duplicate client submissions must not create duplicate bookings.
- Resource lock ordering must be deterministic for multi-resource operations.
- Any failed transaction must leave no booking without its status event/audit event, and no ledger entry without its audit event.

## 9. Required synthetic test plan

### Identity and isolation
1. Unauthenticated caller invokes every protected RPC → denied.
2. Tenant A member attempts Tenant B branch/resource/booking IDs → no data disclosure and no write.
3. Same tenant, wrong branch staff attempts another branch → denied.
4. Invitee whose organization link points to a different user or branch → invitation acceptance rejected.
5. Revoked branch staff attempts operation → denied immediately.
6. Branch manager attempts to assign tenant admin/owner or grant a permission they lack → denied.
7. Last required manager removal follows the approved recovery rule.

### License and entitlement
8. Expired/suspended license → create/confirm booking denied.
9. Booking feature disabled → booking writes denied.
10. Quota exhausted → new resource/booking denied according to the configured entitlement.
11. Re-enabled entitlement restores only permitted actions; it does not resurrect revoked staff or old invalid records.

### Booking correctness
12. Two concurrent requests for the same resource/time → at most one succeeds.
13. Adjacent slots → both succeed.
14. Same idempotency key and same payload → same booking returned.
15. Same idempotency key and different payload → conflict.
16. Reschedule to occupied slot → no partial change to original booking.
17. Reschedule between two resources locks deterministically and does not deadlock under load.
18. Closure/maintenance block prevents booking.
19. Outside operating hours and invalid duration are rejected.
20. Confirm/reject/cancel invalid state transitions are rejected.
21. Stale expected version is rejected.
22. Price change after booking does not change existing booking snapshot.
23. Duplicate manual payment submission is prevented; correction is an append-only reversal/adjustment.

### GPS and navigation
24. Valid synthetic coordinates save and render on the facility map preview.
25. Out-of-range, NaN, infinity, and swapped coordinates are rejected/detected.
26. Player's Directions action resolves to the exact verified facility coordinates.
27. Device location permission denied → manual origin selection remains possible.
28. Google Maps installed/uninstalled and Android app/web fallback are tested.
29. Unverified/missing facility point → no misleading Directions action.
30. Correcting the facility pin records actor, previous/new point, reason, and timestamp.
31. Multiple facilities within one branch each navigate to their own correct point.
32. No player location is collected or tracked in background for this feature.

### Reporting and audit
33. Staff sees only assigned branch data.
34. Accountant sees permitted financial summaries but cannot create bookings or payment entries without write permission.
35. Manual receipts are distinguished from verified online payments.
36. Every privileged configuration, booking transition, location correction, and ledger entry has an immutable audit trail.

## 10. Delivery gates before pilot

**Gate A — schema review:** reconcile the canonical branch/facility GPS placement with the proposed SQL schema and existing commercial tables.

**Gate B — authorization implementation:** implement and review RPCs, policies/grants, and authorization helpers only after explicit approval of the concrete migration plan.

**Gate C — automated database tests:** run the synthetic isolation, concurrency, idempotency, GPS, and lifecycle tests against a disposable test project/database.

**Gate D — app integration:** connect the player app Directions action and facility management GPS pin workflow; validate deep links on real Android devices.

**Gate E — pilot readiness:** create the pilot tenant/branch/resources only after approvals, verified GPS, tested role isolation, and reviewed rollback plan. Keep public booking and real payment collection disabled until separately approved.

---
**Explicit non-action statement:** This file is an engineering specification only. It does not create or modify Supabase objects, permissions, data, tenants, branches, facilities, users, bookings, app builds, or production settings.
