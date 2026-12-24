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

### Existing RLS and trigger behavior

- \`service_requests\` has an authenticated insert policy requiring \`created_by = auth.uid()\`, organization membership, and the \`delivery_orders\` feature gate for food orders.
- A BEFORE INSERT trigger \`enforce_request_plan_limit\` invokes \`private.enforce_subscription_limits()\`. Because v2 inserts as the authenticated caller through a security-definer function, this existing subscription/quota trigger remains part of the transaction and may reject an order.
- AFTER INSERT notification and timeline triggers run on the parent request. They are transaction-scoped and roll back if a later step fails.
- The trigger named \`create_delivery_request_after_food_order\` calls \`private.create_delivery_request_for_food_order()\`, whose current body only returns \`NEW\`; it does not create a delivery child.
- \`restaurant_order_items\` has an authenticated customer insert policy tied to the same parent request, restaurant target, and customer membership. The security-definer RPC must preserve those semantic checks even though its table owner may bypass RLS.
- The unique partial index \`service_requests_one_delivery_child_idx\` still protects the later delivery-child operation. V2 deliberately does not create that child at checkout.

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
- aligned disposable fixture checks with the live core request, order-item and handoff constraints;
- added explicit lock of the \`tenant.manage_restaurants\` owner capability row for the duration of checkout, in addition to the existing capability helper check;
- added disposable tests for cross-account idempotency-key replay, owner capability denial, unpublished storefront denial, and expired-license denial.
- updated the fixture's handoff RPC to match the live eight-argument function's auth, parent-row lock, restaurant-target and address validation.
- added the observed live core table checks, foreign keys and the unique delivery-child index to the disposable fixture.

The expanded replay passed on PostgreSQL 17.12, including the proposal parse, all gate/rollback assertions and concurrent retry test:
https://github.com/mohamed01111881242-jpg/Mohammed-power-steel-/actions/runs/51558336479

The fixture still intentionally does not claim to be a complete production-schema dump. In particular, it does not replay every production trigger, RLS policy, plan table, notification dependency, or all commercial foreign keys. A successful fixture run is necessary but not sufficient for production approval.

## 5. Release state

- Checkout remains fail-closed.
- The proposal is not in \`supabase/migrations\`.
- No production database writes, schema changes, or \`main\` merges were made.
- Remaining release gates: recover/authoritatively reconstruct the missing migration source, run a full isolated replay against a faithful schema snapshot, review grants/ownership/RLS and trigger side effects, confirm owner product lifecycle and capability decisions, then wire checkout to the approved RPC and run real Android end-to-end tests.
