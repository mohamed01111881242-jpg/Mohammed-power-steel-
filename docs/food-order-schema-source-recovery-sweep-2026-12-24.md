# Food-order schema source recovery sweep — 2026-12-24

Target: `feature/maaref-commercial-platform`

## Scope checked

A recursive Git tree inspection was performed for the three named development/release branches:

- `feature/maaref-commercial-platform` — HEAD `80840ec1ee6b55177fb22a16e9046d4c63957d79`
- `release/maaref-launch-2026-12-19` — HEAD `16084de55c2e9139c2c68247c0297b07dcb6899b`
- `integration/maaref-release` — HEAD `ccd2212905d72fe74475eeb411c7b591d3ddd19b`
- `qa/maaref-release-validation` — HEAD `dbff828a98fe84d0547f741abd366cfc88ecdda6`

The recursive trees were not truncated. None contains a migration/file path matching the missing table-source migration IDs `20261213143635` or `20261214084519`, nor a file path explicitly named for `restaurant_order_items` or `restaurant_order_operations`.

## Historical commits found are not table definitions

Two related commits were inspected:

- `220efae6f761c42061e57c2ad3cb702292f0abe2` — adds client-side insertion of restaurant item snapshots in `customer.html`; it does not create the table or define its constraints/RLS.
- `0a9e4f3269d4d955015144c8e8ad5a38df041ecb` — refreshes `restaurant.html` presentation; it does not define the table schema.

These commits must not be treated as substitutes for the missing original migrations.

## Decision

The original CREATE TABLE / constraints / indexes / RLS / grants / triggers source remains unrecovered from these branches. Do not reconstruct it from the current live catalog and do not apply a guessed migration.

The historical atomic checkout migration remains a reference only. The customer checkout still needs a reviewed server transaction with payload-bound idempotency, canonical menu price resolution, tenant/branch entitlement checks, and atomic parent + item snapshots + handoff writes. Delivery creation remains a later restaurant-ready action.

No production database operation was performed. No `main` change was made.