# Atomic restaurant checkout v2 — implementation and release gate

Date: 2026-12-25

## Work completed on the isolated development branch

- Added \`supabase/proposals/food-order-atomic-v2-proposal-2026-12-25.sql\`.
- Added a disposable PostgreSQL fixture, sequential regression suite, concurrent retry script, and GitHub Actions workflow.
- Updated \`restaurant-checkout.html\` to use the future \`create_food_order_atomic_v2\` RPC instead of the legacy three-write client flow.
- Kept \`ATOMIC_FOOD_ORDER_RELEASE_ENABLED=false\`. The browser still refuses to submit orders until the SQL proposal passes disposable tests, is reviewed against all live dependencies, and is deliberately approved for application.
- The client persists a UUID idempotency key in session storage across ambiguous network retries and clears it only after the RPC returns a request ID.
- The server derives item names, variants, base prices, add-on prices, totals, and snapshots from \`restaurant_menu_items\`; client prices are not accepted as authoritative input.
- Parent food order, item snapshots, and handoff details are written in the same RPC transaction. Delivery child creation remains deferred until the restaurant marks the order ready.

## Live schema facts used

Read-only inspection confirmed:
- \`service_requests\` supports \`food_order\`, targeted restaurant, customer organization, status, city and total fields.
- \`restaurant_order_items\` has a foreign key to the parent request and checks quantity, amount, add-on array and computed line total.
- \`delivery_handoff_details\` is keyed by request ID and enforces contact/address/coordinate constraints.
- \`restaurant_menu_items\` stores \`price_egp\`, JSONB \`price_options\`, JSONB \`addons\`, availability, and organization ownership.
- Existing request-insert triggers enforce subscription limits and queue provider/restaurant notifications. The atomic RPC inserts the parent before child rows so those notifications become visible only after the transaction commits.
- The delivery-creation trigger body currently returns NEW without creating a child. The RPC does not rely on it and does not create a delivery child.
- The current schema has no dedicated restaurant branch table or branch identifier on menu items/orders. Branch validation is therefore not claimed or simulated in this proposal.

## Exact live-schema reconciliation (read-only, 2026-12-25)

The following were checked against the active database without writing to it:

- The columns written by the RPC match the live `service_requests` table, including `targeted_provider_organization_id`, `budget_max`, and current request-type/status constraints.
- The live item table has the same parent-request FK, restaurant FK, nullable menu-item FK, quantity range, add-on JSON array limit, variant-name length, and computed line-total check used by the proposal.
- The live handoff table is keyed by `request_id` and enforces name length 2–120, phone digit count 8–15, address length 5–500, and latitude/longitude ranges. The proposal validates these before insertion.
- The live catalog has `price_egp`, `price_options`, `addons`, availability, and restaurant organization ownership; the proposal uses those columns and locks the selected menu row while deriving prices.
- The live customer insert policy requires membership and `platform_feature_is_enabled('delivery_orders')`. A read-only check returned this feature as enabled. The proposal independently checks the feature and customer membership; the checkout UI remains fail-closed.
- Live `service_requests` insert triggers include monthly subscription-limit enforcement, matching-provider notifications, targeted restaurant notifications, and request timeline capture. They execute inside the same transaction as the parent insert; a downstream failure rolls the complete RPC back.
- The current live `create_delivery_request_after_food_order` trigger body is a no-op (`RETURN NEW`), despite a historical migration having contained automatic child creation. The proposal intentionally does not create a delivery child; restaurant-ready dispatch remains a separate lifecycle step.
- The inspected live policy set has no direct INSERT policies for `restaurant_order_items` or `delivery_handoff_details`. This is compatible with the proposed SECURITY DEFINER RPC, but the final production review must still verify the function owner, execute grants, RLS bypass behavior, and all trigger dependencies on the deployment role.

The disposable fixture is a focused structural fixture, **not** a full production clone: it does not recreate all live RLS policies, notification/timeline/subscription trigger dependencies, the `auth.users` FK, or every production index. Passing CI proves isolated function behavior against the represented schema, not a complete production migration replay.

## Production INSERT-trigger dependency closure added

A second fixture layer now recreates the inspected live INSERT-trigger path for `service_requests` before applying the proposal:

- `enforce_request_plan_limit` and its free-plan lookup path, including `get_organization_subscription_access`, `private.is_org_member`, and the monthly request quota.
- `maaref_notify_matching_providers_after_insert` and `maaref_notify_targeted_restaurant_food_order`, with the live notification queue helper and its push/WhatsApp job rows.
- `service_request_timeline_capture`, writing the request-created timeline event.
- `create_delivery_request_after_food_order`, whose inspected live body is currently a no-op.
- `enqueue_restaurant_external_delivery_partners`, which returns without dispatch creation for a parent `food_order`.

The regression script now runs under the actual `authenticated` database role (not the postgres owner role), sets the JWT subject claim, and checks the RPC execute ACL. A separate shell-level test switches to `anon` and verifies PostgreSQL returns `permission denied for function create_food_order_atomic_v2`. Regression assertions require the expected notification, notification-job, and timeline rows on success; verify the live monthly quota trigger blocks a new order at the configured limit; and prove a late handoff failure rolls back those trigger side effects as well as the parent, items, and handoff.

The checkout static test also verifies the browser keeps the same idempotency key after an ambiguous failure and clears it only after the RPC returns a committed request.\n\nThis is a focused recreation of the live **INSERT path**, not a byte-for-byte database clone. The fixture still omits production RLS policy enforcement, auth.users foreign-key behavior, unrelated update-only triggers, external notification delivery, and unrelated indexes/dependencies. The expanded INSERT-trigger fixture, authenticated-role regression, anonymous denial, transaction rollback, and concurrent retry checks all passed GitHub Actions run `51699348616` on commit `e474b8f4b863251c3dd38684b8d5cb323a601d2a`. This remains a focused fixture rather than a full production clone.

## Test coverage authored

- Same-key/same-payload retry returns the same request ID.
- A committed retry still returns its original request ID if the platform pauses new ordering after the first commit; new keys are rejected while paused.
- Same-key/different-payload retry is rejected.
- Concurrent same-key submissions return one stable request ID and create one parent plus one set of child rows.
- Catalog variant and add-on prices are resolved on the server.
- Forged add-ons and unavailable menu items are rejected.
- Customer organization membership is enforced.
- Failed calls leave no parent, item, or handoff partial rows.
- A fixture-only injected failure on the final handoff insert confirms the parent request and item snapshot are rolled back too.
- No delivery child is created before restaurant-ready.
- RPC grants deny anon and allow authenticated.
- Checkout browser script stays fail-closed, uses only the atomic RPC, preserves retry key, and passes JavaScript syntax validation.

## Important remaining gates

1. Run the newly added \`Food order atomic v2 proposal checks\` workflow and repair any failures.
2. Extend the disposable fixture with production trigger bodies, exact RLS policy/ACL state, and the subscription/notification dependency closure before calling it an exact production clone.
3. Confirm how the current cart builder serializes \`itemId\`, \`variantName\`, and add-ons on the exact customer menu page; the checkout RPC expects menu item UUID, selected variant name, and add-on names.
4. Review operating-hours and delivery-area policy with product owner. No branch-specific gate can be implemented until the schema has a branch model.
5. Apply the migration to production only after explicit approval and a backup/rollback plan. Then perform real authenticated customer-to-restaurant Android/browser tests.
6. Only then change the release flag from false to true in a separately reviewed commit.

## Safety status

NOT READY for production. No production SQL, schema, data, RLS, or permissions were changed. No deployment or merge occurred.


## CI results — 2026-12-25
- Food order atomic v2 workflow run `51698044452` completed successfully on commit `46b1c2277a664fba782cbc7e22156d7aa4877aa0`. All steps passed: client static/syntax check, fixture creation, proposal application to disposable PostgreSQL, sequential regression, and concurrent same-key retry.
- The regression payload deliberately includes forged `price`, `unit_price_egp`, and `line_total` fields set to zero; the server still stores the catalog-derived total of 116 for the fixture line, proving those client-supplied price fields do not control the charge.
- Owner-console reconciliation static workflow run `51698104192` completed successfully after updating its checkout assertions to require the atomic RPC and forbid the legacy multi-write flow.
- These results validate the proposal against the simplified disposable fixture only. They do not constitute an exact production-schema replay, real authenticated browser/Android acceptance, or permission to apply SQL.
