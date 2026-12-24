# Food-order schema source recovery sweep — 2026-12-24

Target: `feature/maaref-commercial-platform`

## Scope checked

Recursive Git tree inspection (all returned trees reported `truncated=false`) covered:

- `feature/maaref-commercial-platform` — HEAD `6549ed989030797e4a32e9ef1343d4506262a41e`
- `release/maaref-launch-2026-12-19` — HEAD `16084de55c2e9139c2c68247c0297b07dcb6899b`
- `integration/maaref-release` — HEAD `ccd2212905d72fe74475eeb411c7b591d3ddd19b`
- `qa/maaref-release-validation` — HEAD `dbff828a98fe84d0547f741abd366cfc88ecdda6`
- `main` — HEAD `8b4b58cf3adba5b0e2ce67cdda487b2e03dabd57`
- `feature/restaurant-ops-search` — HEAD `2fcb2da66e2312573cf0cbf1f14495d2a4872641`
- `feature/maaref-pr15-live-preview` — HEAD `b7fee2a7404f8d2dce433b16a518d9a036f985de`
- `feature/maaref-projects-opportunity-engine-20261213` — HEAD `4b9c0ae2c4f944eb766e5ad13ff27a66ac64f36e`
- `test/storefront-branding-ci-2026-12-19` — HEAD `982765c5438b1c2e49e8fe4544a6d375067be50e`
- `feature/maaref-ops-polish-1-8` — HEAD `050c93c7916a9ed0ce72b7c0d598af575139a518`
- `feature/cloud-platform-next-step` — HEAD `6c1a95e18f58f04625f0871e18d645e7b4e081a9`

None of these trees contains a path matching the missing migration IDs `20261213143635` or `20261214084519`, nor a migration filename explicitly defining `restaurant_order_items` or `restaurant_order_operations`.

## Production migration ledger — read only

Supabase `list_migrations` confirms these migration versions are recorded as applied in the production project's migration ledger:

- `20261213143635` — `restaurant_order_items_snapshots`
- `20261214084519` — `restaurant_order_operations_and_dashboard`

This is important provenance evidence: it confirms the exact version/name pairs, but the ledger does **not** contain the SQL bodies, original constraints, policies, grants, indexes, triggers, or function definitions. It is not a recoverable source migration.

GitHub commit search for both migration names and version IDs returned no matching commits in this repository.

## Historical commits found are not table definitions

- `220efae6f761c42061e57c2ad3cb702292f0abe2` — adds client-side insertion of restaurant item snapshots in `customer.html`; it does not create the table or define its constraints/RLS.
- `0a9e4f3269d4d955015144c8e8ad5a38df041ecb` — refreshes `restaurant.html` presentation; it does not define the table schema.

These commits must not be treated as substitutes for the missing original migrations.

## Decision

The original CREATE TABLE / constraints / indexes / RLS / grants / triggers source remains unrecovered. Do not reconstruct it from the current live catalog and do not apply a guessed migration.

Next safe recovery avenues are an actual database backup/PITR export or an archived source artifact containing the original SQL. The production migration ledger alone is insufficient.

The historical atomic checkout migration remains a reference only. Customer checkout still needs a reviewed server transaction with payload-bound idempotency, canonical menu price resolution, tenant/branch entitlement checks, and atomic parent + item snapshots + handoff writes. Delivery creation remains a later restaurant-ready action.

Only read-only metadata was queried in production. No production rows, schema, policies, functions, grants, triggers, or migration ledger entries were changed. No `main` change was made.
