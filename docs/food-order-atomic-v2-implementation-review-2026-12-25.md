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

## Test coverage authored

- Same-key/same-payload retry returns the same request ID.
- Same-key/different-payload retry is rejected.
- Concurrent same-key submissions return one stable request ID and create one parent plus one set of child rows.
- Catalog variant and add-on prices are resolved on the server.
- Forged add-ons and unavailable menu items are rejected.
- Customer organization membership is enforced.
- Failed calls leave no parent, item, or handoff partial rows.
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
