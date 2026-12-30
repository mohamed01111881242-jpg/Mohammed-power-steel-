# Maaref Delivery Lifecycle — Live Function, ACL, and RLS Follow-up

Date: 2026-12-30
Scope: read-only inspection of the live Maaref Supabase project and repository call-site discovery.
Environment: live project metadata only; no writes, test rows, JWT sessions, migrations, or deployments were performed.

## Confirmed live function definitions

The following definitions were read from `pg_get_functiondef`:

- `public.respond_to_delivery_assignment(uuid,text)`
- `public.confirm_delivery_pickup_location(uuid,double precision,double precision,double precision)`
- `public.submit_delivery_handoff_proof(...)`
- `public.respond_to_platform_delivery_offer(uuid,text)`
- `private.guard_service_request_status()`
- `private.create_restaurant_food_order_delivery_request(...)`
- `public.create_restaurant_food_order_delivery_request(...)`

All six SECURITY DEFINER functions inspected have an explicit function-level search_path. The private restaurant creation function uses an empty path and fully-qualified object names. The public courier RPCs also have pinned paths; however, `submit_delivery_handoff_proof` uses `public, auth, private, extensions, storage, pg_temp` rather than an empty path. Its body uses several unqualified references (for example `auth.uid()`, `auth.uid`, `storage.objects`, `extensions.digest`, and `private.queue_maaref_notification`); these currently resolve under the pinned path, but the function should be reviewed for conversion to an empty path with complete qualification in a separately tested change. Do not change it in place without a regression environment.

## ACL results

Exact effective EXECUTE ACLs were expanded with `aclexplode`:

| Function | EXECUTE roles observed |
|---|---|
| private.create_restaurant_food_order_delivery_request | postgres, authenticated |
| public.create_restaurant_food_order_delivery_request | postgres, authenticated, service_role |
| public.respond_to_delivery_assignment | postgres, authenticated, service_role |
| public.confirm_delivery_pickup_location | postgres, authenticated, service_role |
| public.respond_to_platform_delivery_offer | postgres, authenticated, service_role |
| public.submit_delivery_handoff_proof | postgres, authenticated, service_role |

No `PUBLIC` or `anon` EXECUTE grant appeared for these exact signatures. The private SECURITY DEFINER implementation is not granted to anon/PUBLIC. This is a positive result for the inspected signatures only; it is not a complete project-wide function ACL audit.

## RLS observations

The live policies inspected include:

- `delivery_courier_assignments`: participant read is limited to the assigned courier, provider owner/admin/manager, or platform admin.
- `delivery_handoff_proofs`: read limited to requester or courier.
- `platform_delivery_assignments`: admin read uses `admin_check_platform_permission('delivery.read')`.
- `restaurant_order_operations`: manager read is limited to restaurant owner/admin/manager or platform admin.
- `restaurant_order_items`: customer insert verifies the parent food order, requester membership/ownership, targeted restaurant, and restaurant account type; select is limited to either party's organization membership.
- `service_requests`: insert verifies creator and organization membership; member select is organization/platform-admin scoped; provider marketplace select is limited to public open requests visible to that provider; update is limited to organization owner/admin/manager.

The query returned no policy rows for `delivery_handoff_codes`, `delivery_request_pickup_locations`, or `delivery_route_details`. This is not proof that those tables are unprotected: confirm RLS enabled state, grants, schema exposure, and any applicable policies in a dedicated pass before making an access conclusion.

## Lifecycle findings requiring regression tests

### 1. Company-courier acceptance does not advance the request
`respond_to_delivery_assignment` changes the assignment to `accepted`, records the dispatch attempt/event, and updates courier availability. It does not update `service_requests.status` to `in_progress`.

### 2. Company-courier pickup does not advance the request
`confirm_delivery_pickup_location` validates courier ownership, assignment state, GPS accuracy, and distance to pickup, then changes only the assignment to `picked_up` and records an event. It does not update the delivery request status.

### 3. Platform-courier acceptance advances the request
`respond_to_platform_delivery_offer` changes the platform assignment and attempt, then changes an open delivery request to `in_progress`. The status guard permits this only because the accepted platform assignment exists.

### 4. Delivery completion conflicts with the status guard
`submit_delivery_handoff_proof` changes the assignment to `delivered`, stores the proof and consumes the code, then attempts to change both the delivery request and parent request to `completed` whenever either is `open` or `in_progress`.

The live guard rejects `completed` unless the old request status is exactly `in_progress`. Therefore:
- A company-courier delivery whose child request remains `open` will fail completion.
- A parent food order still `open` will also fail completion.
- Since the operations run in one PostgreSQL transaction, an exception during either status update is expected to roll back the proof/code/assignment changes as well. This rollback behavior must be verified in an isolated database before any fix is designed.

### 5. Restaurant child reopen does not visibly retire stale dispatch state
The live restaurant RPC reuses the unique delivery child and changes `cancelled` back to `open`, refreshes pickup/handoff/route details, and calls the restaurant dispatch function. The function body does not itself delete or retire old company/platform assignment rows, attempts, offers, or handoff codes. Because assignment tables have one-row-per-delivery unique constraints, the dispatch path may reuse existing state or be blocked by stale state. This must be traced through `private.dispatch_ready_restaurant_food_order` and tested before deciding a safe re-open policy.

## Trigger inventory

Live triggers on the relevant tables include:

- `service_requests`: status guard, timeline capture, updated_at, legacy food-order child trigger, restaurant external partner enqueue, and notification triggers.
- `delivery_courier_assignments`: schedule eligibility, operating-zone enforcement, assignment notifications, settlement snapshot, and campaign award triggers.
- `platform_delivery_assignments`: operating-zone enforcement.
- `delivery_handoff_proofs`: customer geofence enforcement.

The legacy `create_delivery_request_after_food_order` trigger still exists, but its function body was previously inspected as a no-op returning `NEW`. The explicit RPC `create_restaurant_food_order_delivery_request` remains the actual child-creation path found in the live database.

## Frontend call-site status

GitHub code search on the repository default branch returned no indexed matches for the RPC names or likely camelCase call name. This does not establish that no call-site exists: the relevant implementation is on feature branches and GitHub code search here indexes the default branch. A branch-specific tree/file inspection is still required to confirm the restaurant UI calls the explicit RPC after the order is marked ready.

## Required next work (no production changes yet)

1. Inspect `private.dispatch_ready_restaurant_food_order` and every helper it invokes, including reuse behavior for existing assignments and offers.
2. Inspect branch-specific restaurant UI files and verify the exact RPC call, readiness transition, and error handling.
3. Audit RLS-enabled flags and grants for handoff codes, pickup locations, and route details.
4. Add isolated regression cases for company accept → pickup → proof, platform accept → proof, parent open/in_progress combinations, cancelled-child reopen with old assignment/attempt/code, concurrent reopen, and proof rollback.
5. Only after those results, draft a minimal migration and test it against an isolated database. Do not apply it to production from this audit.

## Safety boundary

No production SQL writes, migration, data mutation, RLS change, grant change, Edge Function deployment, or PR merge was performed during this inspection.


## Additional dispatch and table-access verification

### Restaurant dispatch function

The live `private.dispatch_ready_restaurant_food_order(uuid)` definition was inspected.

Confirmed behavior:
- Locks the delivery child and only accepts child states `open` or `in_progress`.
- Requires the parent restaurant operation to be `ready`.
- Stops if an accepted external company partner exists.
- Requires valid pickup and dropoff coordinates.
- Stops while an active company assignment exists.
- Reuses the single platform assignment row; if it is declined/failed or its offer expires, it marks the old attempt and reassigns the row to the next eligible platform courier.
- Platform couriers are selected using approval, availability, recent GPS, schedule, leave, service-area, zone, pending-offer, and active-task checks.
- If no platform courier is available, the function returns `no_available_courier` and marks company fallback as released.
- The function does not itself set the child request to `in_progress` when it creates the offer; the accepted-offer RPC does that later.

This confirms platform assignment reuse is intentional for this dispatch lane. It does not establish that a cancelled child can safely be reopened when an old company assignment, handoff code, or proof exists.

### RLS and table privileges for sensitive delivery tables

A second live read checked `relrowsecurity` and role table privileges:

| Table | RLS enabled | authenticated SELECT | authenticated INSERT/UPDATE |
|---|---:|---:|---:|
| delivery_courier_assignments | yes | yes | no / no |
| delivery_dispatch_attempts | yes | no | no / no |
| delivery_handoff_codes | yes | no | no / no |
| delivery_handoff_proofs | yes | yes | no / no |
| delivery_request_pickup_locations | yes | no | no / no |
| delivery_route_details | yes | no | no / no |
| platform_delivery_assignments | yes | no | no / no |
| platform_delivery_dispatch_attempts | yes | no | no / no |

No anon SELECT privilege appeared for these tables. For the tables with no authenticated SELECT privilege, access is expected to flow through approved RPCs or privileged server-side code rather than direct table reads. This is consistent with a restrictive access design, but every frontend consumer must be checked to ensure it uses the intended RPC and does not silently rely on direct table access.

RLS is enabled on all eight tables in this check. FORCE ROW LEVEL SECURITY is false on each; table owners and privileged SECURITY DEFINER functions can still bypass RLS depending on execution role, so their bodies and grants remain part of the security boundary.

## Revised remaining work

1. Trace the exact frontend RPC usage from the restaurant order-ready action and courier screens on the feature branches; default-branch code search was insufficient.
2. Trace company-partner acceptance and reassignment, especially how `restaurant_external_delivery_dispatch` interacts with the unique `delivery_courier_assignments` row.
3. Inspect whether reopening a cancelled child invalidates stale handoff codes and whether existing proofs/assignments prevent a second delivery attempt.
4. Build isolated tests for the above plus the completion guard conflict. No safe production fix can be selected until these tests are executed.


## Frontend call-site trace (feature branch verified)

The branch tree and full source files were inspected on `feat/maaref-delivery-state-consistency`:

### Restaurant UI — `restaurant.html`
- The dashboard lists ready food orders and calls `get_restaurant_food_order_delivery_status`.
- When an order is advanced to `ready`, the UI calls `createRestaurantCourierTask`.
- That function calls the explicit RPC `create_restaurant_food_order_delivery_request` with the restaurant organization, parent food-order ID, pickup address/GPS/accuracy, ready timestamp, dropoff city, and notes.
- A manager can also manually request/retry dispatch after readiness.
- This confirms the explicit RPC is wired into the restaurant ready flow; the legacy trigger is not required for this UI path.

### Courier UI — `courier.html`
- Company assignment responses call `respond_to_delivery_assignment`.
- Company pickup confirmation calls `confirm_delivery_pickup_location` with current GPS and accuracy.
- Handoff code requests call `request_delivery_handoff_code`.
- Delivery proof submission calls `submit_delivery_handoff_proof` with source, recipient, OTP, GPS, photo path, signature, and note.
- The company-courier lifecycle therefore reaches the exact RPCs identified in the database audit.

### UI/backend alignment gap
The UI refreshes task lists after company acceptance and pickup, but neither RPC changes the parent/child `service_requests.status` to `in_progress`. The delivery child can remain `open` until proof submission attempts completion. The completion-guard conflict is therefore a real source-level end-to-end path to test, not just an unused backend concern.

## Additional acceptance tests required
- UI-REST-01: Mark a restaurant food order ready; verify exactly one delivery child is created through the explicit RPC.
- UI-REST-02: Repeat manual dispatch; verify idempotent reuse of the same child and no duplicate child.
- UI-COMP-01: Company courier accepts; verify assignment and request states.
- UI-COMP-02: Company courier confirms pickup with valid GPS; verify assignment and request lifecycle.
- UI-COMP-03: Request OTP, submit valid proof, and verify atomic completion of child and parent.
- UI-COMP-04: Keep parent open and verify completion-guard behavior without consuming OTP or persisting partial proof.
- UI-PLAT-01: Platform courier acceptance followed by proof; verify child and parent completion.
- UI-REOPEN-01: Reopen a cancelled child with prior company/platform assignment, handoff code, and/or proof; verify stale state cannot authorize an old courier or code.

No live browser session or authenticated user workflow was run. This is source-level call-site verification only.
