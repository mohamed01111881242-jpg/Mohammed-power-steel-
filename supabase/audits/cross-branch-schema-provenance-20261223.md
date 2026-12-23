# Cross-branch schema provenance pass — 2026-12-23

## Scope and safety

Read-only inspection of complete recursive Git trees and selected original SQL files in:
- `feature/restaurant-ops-search` (head `2fcb2da66e2312573cf0cbf1f14495d2a4872641`)
- `architecture/courier-admin-organization` (head `f0612412957e85625044522b25e19224f47986f3`)
- `feature/cloud-platform-next-step` (head `6c1a95e18f58f04625f0871e18d645e7b4e081a9`)
- `release/maaref-launch-2026-12-19` (head `16084de55c2e9139c2c68247c0297b07dcb6899b`)
- `feat/maaref-ops-polish-1-8` (head `050c93c7916a9ed0ce72b7c0d598af575139a518`)
- `feature/maaref-admin-workspaces` (head `4209da8ab1559476178233c9abeb2189bbc82146`)
- current development branch (head at time of inspection: `d9efb417b6f93426ff004a3b604724182ad72c04`)

No production database was accessed in this pass. No SQL, migrations, schema, data, or branch refs were changed. No merge to `main`.

## Restaurant-order relations: still no authoritative CREATE TABLE source

The exact relations remain unresolved in the available migration histories:
- `public.restaurant_order_items`
- `public.restaurant_order_operations`

A complete recursive tree check of the restaurant, architecture, release, ops-polish, admin-workspaces and development branches did not reveal a migration filename that supplies these missing definitions. Targeted GitHub code searches for the exact relation names also returned no indexed source matches. This is not proof that no external backup exists; it confirms that the inspected accessible branch trees do not expose a canonical migration source.

The old atomic-checkout migration `20261219000300_atomic_food_order_creation.sql` in the release branch references `restaurant_order_items` and depends on it. It creates only `food_order_submission_keys`; it does not create `restaurant_order_items` or `restaurant_order_operations`. It is therefore not a schema recovery for those relations.

## Important: older courier tables are real sources, but not substitutes

The historical branch contains original CREATE TABLE migrations for legacy-named courier/delivery relations:

| Source migration | Tables created (relevant subset) |
|---|---|
| `20261201210000_delivery_courier_dispatch.sql` | `delivery_courier_presence`, `delivery_courier_assignments`, `delivery_assignment_events` |
| `20261201220000_courier_dispatch_accountability.sql` | `delivery_request_pickup_locations`, `delivery_dispatch_attempts`, `delivery_company_ledger`, `courier_reliability_events` |
| `20261201240000_courier_leave_wallet_incentives.sql` | `courier_leave_requests`, `courier_wallet_ledger`, `courier_payout_requests`, incentive tables |
| `20261130180000_restaurant_menu_and_delivery_areas.sql` | `restaurant_menu_items`, `delivery_service_areas` |

These are genuine original sources, and the files already exist on the development branch. However, none of these table names is interchangeable with the newer catalog relations:
- `platform_courier_profiles`
- `platform_courier_presence`
- `platform_courier_response_metrics`
- `platform_courier_operating_hours`
- `platform_courier_leave_requests`
- `platform_courier_wallet_ledger`
- `platform_courier_payout_requests`
- `platform_delivery_assignments`
- `platform_delivery_dispatch_attempts`
- `platform_delivery_events`
- `courier_monitoring_events`
- `delivery_handoff_proofs`

The old migrations provide historical context and explain some similar business concepts, but do not define the exact platform-prefixed relations required by the replay preflight. In particular, do not map `delivery_courier_assignments` to `platform_delivery_assignments`, or `courier_wallet_ledger` to `platform_courier_wallet_ledger`, without an authoritative migration or approved schema-history mapping.

## Additional migration-history finding

The release branch contains 232 migration files, compared with 262 in the current development branch. Its relevant restaurant/delivery chain includes the above legacy tables and later functions/policies. It does not contain a CREATE TABLE migration for either missing restaurant-order relation, nor a CREATE TABLE source for the exact platform-prefixed courier relations listed above.

The restaurant branch contains 220 migration files and the same early courier foundations. Its tree likewise does not provide the missing restaurant-order CREATE TABLE definitions. The architecture and ops-polish branches carry substantially the same legacy courier migration chain, not a distinct canonical bootstrap for the missing platform tables.

## Decision

- Keep replay preflight fail-closed.
- Do not copy legacy courier table definitions into platform-prefixed table names.
- Do not reconstruct restaurant-order tables from frontend usage or live production catalog snapshots.
- Do not transplant the release atomic-checkout migration until its base table dependencies, payload-hash idempotency and tenant/branch authorization gaps are resolved.
- Continue menu UI and static validation independently of the blocked schema replay.
- The next valid schema-recovery source is the original migration archive/commit or an approved schema-only export with provenance and migration-version mapping.

## Verification status

This was a source-history inspection only. No test workflow was run by this documentation-only change. It does not change the current conclusion that commercial menu release is blocked on verified server-side atomic checkout, idempotency, tenant isolation and isolated database runtime tests.
