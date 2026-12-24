# Atomic food-order v2 — live schema compatibility audit

Date: 2026-12-24
Scope: read-only inspection of the active Supabase catalog plus disposable PostgreSQL replay.
No production DDL/DML was executed by this audit.

## 1. Migration source recovery result

The live migration ledger confirms these applied versions:
- \`20261213143635\` — \`restaurant_order_items_snapshots\`
- \`20261214084519\` — \`restaurant_order_operations_and_dashboard\`

The ledger provides version/name metadata only; it does not return the original SQL bodies.
The exact source files were not found in the previously enumerated repository branches or sibling repositories, and code/commit searches did not locate either migration body or the distinctive table/function definitions.

A recovered later candidate exists at:
\`supabase/recovered/20261219000300_atomic_food_order_creation.sql\`
It remains historical evidence only; its idempotency and commercial-scope defects were reproduced in the earlier disposable replay. It is not promoted as a production migration.

## 2. Confirmed live write-path contract

### Core table shapes

- \`public.service_requests\` includes \`organization_id\`, \`created_by\`, \`request_type\`, \`targeted_provider_organization_id\`, \`title\`, \`details\`, \`city\`, \`status\`, \`is_public\`, \`delivery_priority\`, and \`parent_request_id\`.
- \`public.restaurant_menu_items\` includes \`organization_id\`, \`name\`, \`price_egp\`, \`price_options jsonb\`, \`addons jsonb\`, and \`is_available\`.
- \`public.restaurant_order_items\` uses the exact snapshot columns referenced by v2: \`request_id\`, \`restaurant_organization_id\`, \`menu_item_id\`, \`item_name\`, \`variant_name\`, \`quantity\`, \`unit_price_egp\`, \`addons\`, \`extras_total_egp\`, \`line_total_egp\`.
- \`public.delivery_handoff_details\` uses \`request_id\`, contact fields, dropoff address/coordinates, and \`dropoff_city\`.

### Relevant live constraints

- \`restaurant_order_items.quantity\` is 1–50.
- Unit price, extras and line totals are non-negative.
- Line total must equal \`round((unit_price_egp + extras_total_egp) * quantity, 2)\`.
- Item name length is 1–160; variant name is at most 120.
- Item add-ons must be a JSON array with at most 20 entries.
- Item rows cascade with the parent request; restaurant organization is RESTRICT; menu item deletion sets \`menu_item_id\` null.
- Handoff rows are one-per-request (primary key), cascade with the request, and validate contact name, phone digits, address length and coordinate ranges.
- \`service_requests.request_type\` allows \`food_order\` and \`delivery\`; targeted provider is only permitted for \`food_order\`.

### Existing handoff RPC

The exact live overload is:
\`public.save_food_order_handoff(uuid, uuid, text, text, text, double precision, double precision, text)\`.

Its body:
- requires authenticated user;
- locks the target food-order row \`FOR UPDATE\`;
- requires the selected restaurant to match \`targeted_provider_organization_id\`;
- requires the caller to be the request creator or a member of the customer organization;
- verifies restaurant account type and validates contact/address/coordinates;
- upserts the handoff row.

The v2 proposal calls this exact eight-argument overload.

### RLS, function ownership and trigger behavior

- RLS is enabled (but not FORCE-enabled) on `service_requests`, `restaurant_order_items`, `delivery_handoff_details`, `restaurant_menu_items`, and the commercial tenant/license/policy tables inspected.
- The customer insert policy on `service_requests` requires `created_by = auth.uid()`, membership in the customer organization, and `platform_feature_is_enabled('delivery_orders')` for food orders.
- The item insert policy requires the parent to be a food order, the restaurant target to match, customer membership, the request creator to equal `auth.uid()`, and a restaurant provider account. Menu reads are public only for available items belonging to listed restaurants; restaurant manager writes require owner/admin/manager membership.
- The proposal function is SECURITY DEFINER and created by the migration owner. Since the live tables are not FORCE ROW LEVEL SECURITY, its owner may bypass RLS. Explicit customer, restaurant, menu and commercial authorization checks are therefore mandatory; RLS alone is not a safety boundary for this RPC.
- The live eight-argument handoff overload is SECURITY DEFINER, owned by `postgres`, has `search_path=''`, and is executable by `authenticated` and `service_role`. The private membership helper is also SECURITY DEFINER with an empty search path.
- The live `platform_feature_is_enabled(text)` returns false when maintenance mode is active, and otherwise reads `platform_feature_controls`; a missing feature-control row defaults to enabled. The v2 proposal explicitly checks `delivery_orders`.
- A BEFORE INSERT trigger `enforce_request_plan_limit` invokes `private.enforce_subscription_limits()`. It reads monthly request entitlement, serializes quota checks with an advisory transaction lock, counts requests created this month, and rejects exhausted quotas. The trigger still runs inside the atomic RPC transaction and can reject it.
- AFTER INSERT notification and timeline triggers run on the parent request. They are transaction-scoped and roll back if a later step fails.
- The trigger named `create_delivery_request_after_food_order` calls `private.create_delivery_request_for_food_order()`, whose current body only returns `NEW`; it does not create a delivery child.
- The unique partial index `service_requests_one_delivery_child_idx` protects the later delivery-child operation. V2 deliberately does not create that child at checkout.

### Extension

\`pgcrypto\` is installed in schema \`extensions\`; the proposal's \`extensions.digest(..., 'sha256')\` reference matches the live extension namespace.

## 3. Commercial eligibility blockers observed live

- \`commercial.products\` currently reports both \`digital_menu\` and \`maaref_core\` as \`in_development\`; the proposal accepts only \`pilot\` or \`available\`.
- The observed tenant owner-access policy rows include \`tenant.view_dashboard = true\`, but no \`tenant.manage_restaurants = true\` allow row was observed. The proposed function therefore fails closed until the platform owner explicitly grants the capability through the owner-control workflow.
- The proposal also requires an active tenant, active direct restaurant link or active branch under an active restaurant-brand link, a published storefront (public slug or verified custom domain), a valid license window, and a positive integer \`restaurants.max\` entitlement.

No product lifecycle state, owner policy, license, tenant, or storefront setting was changed by this audit.

## 4. Proposal hardening in this batch

The proposal remains at \`supabase/proposals/food-order-atomic-v2-proposal-2026-12-24.sql\`, outside migrations.

This batch:
- replaced the fixture's simplified handoff stub with the live eight-argument handoff RPC validation and row lock;
- aligned disposable fixture checks with live core request, order-item and handoff constraints, foreign keys and the unique delivery-child index;
- replaced the always-enabled feature stub with the live maintenance-mode / feature-control behavior;
- added a disposable BEFORE INSERT monthly-request quota trigger model with advisory locking;
- added explicit locking of the `tenant.manage_restaurants` owner capability row during checkout;
- added tests for cross-account idempotency replay, owner capability denial, unpublished storefront, expired license, disabled delivery feature, maintenance mode, monthly quota rejection and rollback.

The expanded replay on PostgreSQL 17.12 passed, including feature disablement, maintenance mode, monthly quota rejection/rollback, existing idempotency and tenant gates, price validation, injected failure rollback, and concurrent duplicate submissions:
https://github.com/mohamed01111881242-jpg/Mohammed-power-steel-/actions/runs/51558811518

The prior fixture-only replay before adding the final gate tests also passed:
https://github.com/mohamed01111881242-jpg/Mohammed-power-steel-/actions/runs/51558779618

The fixture still intentionally does not claim to be a complete production-schema dump. In particular, it does not replay every production trigger, RLS policy, plan table, notification dependency, or all commercial foreign keys. A successful fixture run is necessary but not sufficient for production approval.

## 5. Release state

- Checkout remains fail-closed.
- The proposal is not in \`supabase/migrations\`.
- No production database writes, schema changes, or \`main\` merges were made.
- Remaining release gates: recover/authoritatively reconstruct the missing migration source, run a full isolated replay against a faithful schema snapshot, review grants/ownership/RLS and trigger side effects, confirm owner product lifecycle and capability decisions, then wire checkout to the approved RPC and run real Android end-to-end tests.


## 6. Latest release-contract verification (2026-12-24)

A static release-contract guard was added at
`supabase/tests/food-order-atomic-v2-release-contract.test.mjs` and wired into
`.github/workflows/food-order-atomic-v2-proposal-replay.yml`. It checks that:
- the checkout feature flag remains disabled and the proposal is not promoted into migrations;
- the RPC is SECURITY DEFINER with an empty search path;
- customer identity/membership, listed restaurant, feature control, commercial tenant, owner capability,
  product lifecycle, license, entitlement, menu pricing/add-ons and payload-bound idempotency checks remain present;
- parent request, item snapshots and handoff stay in one transaction; delivery child creation remains separate;
- direct idempotency-table access is revoked and authenticated users receive only RPC execution.

The combined workflow run completed successfully:
https://github.com/mohamed01111881242-jpg/Mohammed-power-steel-/actions/runs/51559313269
All steps passed, including the new static guard, disposable PostgreSQL 17.12 fixture replay and
two-session concurrent same-key replay.

The isolated commercial preview was also built and deployed successfully for the same commit:
https://github.com/mohamed01111881242-jpg/Mohammed-power-steel-/actions/runs/51559313277

A fresh read-only production check reconfirmed:
- `digital_menu` lifecycle is `in_development`;
- `maaref_core` lifecycle is `in_development`;
- no tenant-scoped `tenant.manage_restaurants` allow-policy rows were returned.

These are live commercial authorization/product-state blockers, not CI failures. No values were changed.

The development branch is not a release-ready fast-forward of `main`: GitHub comparison reports the
development branch as 1,421 commits ahead and 16 behind, with divergent history. No merge or
rebase was attempted. `main` remains untouched.

## 7. Current release decision

The preview deployment and disposable test gate are green, but this is **not production approval**.
Checkout remains disabled. Do not deploy the proposal or enable customer order writes until:
1. the missing authoritative migration/schema source is recovered or supplied by an approved database export;
2. full schema parity replay and independent SQL/security review pass;
3. the platform owner explicitly approves product lifecycle and tenant capability policy changes;
4. the RPC is wired into checkout on an approved release branch and tested end-to-end on real Android devices;
5. the release branch is reconciled with current `main` without overwriting unrelated production changes.
