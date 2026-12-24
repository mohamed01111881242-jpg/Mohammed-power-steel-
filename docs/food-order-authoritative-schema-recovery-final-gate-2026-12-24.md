# Food-order authoritative schema recovery — final source gate

Date: 2026-12-24
Target: `feature/maaref-commercial-platform`
Production project: `llkxjglbxxsrhagjfhqx`

## Objective

Recover the authoritative original SQL for the two applied migrations:
- `20261213143635_restaurant_order_items_snapshots`
- `20261214084519_restaurant_order_operations_and_dashboard`

This gate intentionally does not recreate either migration from live catalog metadata.

## Additional recovery sweep

The following were checked after the earlier repository-tree and artifact sweep:

1. GitHub code search in the primary repository for `20261213143635`, `20261214084519`, both migration names, `CREATE TABLE restaurant_order_items`, and the order-stage trigger name. No matching source files were returned.
2. GitHub global commit search for both migration names and both exact migration versions. No commit matching the migration versions or names was found. Generic matches from unrelated repositories were excluded; they are not Maaref provenance.
3. All repositories currently visible under the connected owner were enumerated:
   - `Mohammed-power-steel-`
   - `tosileh-mohamed`
   - `mohamed01111881242-jpg-mrsoul-flutter`
   - `vigilant-tribble`
   - `Mohamedpowersteel-`
   - `qafla-app`
   - `register`
   Searches of the other six repositories for `restaurant_order_items`, `restaurant_order_operations`, `20261213143635`, and `food_order_submission_keys` returned no matching files.
4. Existing source-recovery records already document the recursive branch-tree checks, migration ledger versions, historical atomic candidate, release assets, and Actions artifact inventory. None supplied the two original migration bodies.

## Conclusion

The authoritative SQL is not present in the connected GitHub repositories/branches searched, and the Supabase migration ledger exposes version/name metadata rather than SQL bodies. The available Supabase database connector exposes schema/catalog reads and SQL execution but no backup/PITR download or migration-body retrieval action.

**The source cannot be truthfully recovered from the currently connected sources.** The next required input is one of:
- the original two `.sql` migration files from the developer workstation/archive;
- a trusted schema/migration export made by the project owner that includes the exact table DDL, constraints, indexes, policies, grants, triggers, and relevant function dependencies;
- a provider backup/PITR export containing the source definitions and provenance.

A generic schema snapshot generated from the current live catalog may help validate a later implementation, but it is not the historical source and must be labelled as a new reviewed baseline, not silently substituted for the missing migrations.

## Safe continuation once source arrives

1. Verify provenance and compare the supplied DDL against the read-only production contract captured in `food-order-live-schema-contract-readonly-2026-12-24.md`.
2. Reconstruct the disposable PostgreSQL test environment from authoritative DDL plus required parent dependencies.
3. Implement payload-bound idempotency and server-side tenant, branch, publication, entitlement, and canonical-price validation.
4. Test rollback, retries, conflicting payloads, concurrency, cross-tenant denial, stale prices, and ready-to-delivery lifecycle.
5. Only then prepare a reviewed migration and checkout RPC cutover on the development branch.

## Safety

- No production DDL/DML or migration was executed.
- No paid Supabase branch, paid database, or paid service was created.
- No change was made to `main`.
- No guessed SQL was introduced.
- The historical `20261219000300_atomic_food_order_creation.sql` remains review-only and must not be replayed unchanged.

## Exact recovery package requested

Please provide either:
- `20261213143635_restaurant_order_items_snapshots.sql`
- `20261214084519_restaurant_order_operations_and_dashboard.sql`

or one trusted schema export containing the full definitions and dependencies for:
`restaurant_order_items`, `restaurant_order_operations`, their RLS policies, grants, indexes, triggers, and the notification trigger function.

Do not send database passwords, service-role keys, or other secrets.


## Fail-closed checkout containment (2026-12-24)

To prevent a customer-facing partial order while the authoritative schema is unavailable:

- `restaurant-checkout.html` now declares `ATOMIC_FOOD_ORDER_RELEASE_ENABLED=false`.
- The submit handler exits before any `service_requests`, `restaurant_order_items`, or handoff write while that flag is false.
- The signed-in checkout UI explains that submission is temporarily paused and that no save operation was performed.
- The previous multi-write implementation is retained only behind the disabled guard as migration context; it is not an approved live checkout path.
- `supabase/tests/food-order-atomic-historical-source-safety.test.mjs` now asserts the disabled flag, early guard, user-facing message, and guard ordering before the first write.
- Added `.github/workflows/food-order-atomic-safety-gate.yml` to run the static provenance/fail-closed assertions on relevant pushes and pull requests to the development branch.

Changes were committed on `feature/maaref-commercial-platform`:
- Checkout containment: `f8d81ca533f4937cda4d44df0cc848732ea30104`
- Test update: `465f4516cde00b1f6dcf45cf20d54a906b7c9371`
- CI gate: `65af1acefb2f07ec56cf76f90b4b3d74fa302eba`

The workflow run could not yet be confirmed from the connected Actions run lookup for the workflow commit. Therefore this is a committed CI definition, **not a claimed passing CI run**. The static assertions themselves have not been executed in this turn.

## Remaining hard blocker

This containment prevents new incomplete food orders; it does not restore the customer ordering capability or close the atomic persistence implementation. The remaining required input is still the original SQL for migrations `20261213143635` and `20261214084519`, or an owner-provided trusted schema export with DDL, constraints, indexes, RLS, grants, triggers, and dependencies. After that input arrives, the PostgreSQL integration suite must pass before the feature flag can be enabled.

No production database writes, production schema changes, paid services, paid Supabase branches, or `main` changes were made.


## Read-only live compatibility audit and CI result (2026-12-24)

A targeted production-catalog audit was completed without writes. Findings are recorded in `docs/food-order-live-schema-contract-readonly-2026-12-24.md`. In particular:
- The trigger named `create_delivery_request_after_food_order` currently calls a no-op trigger function; it does not create delivery.
- Delivery partner enqueue runs for delivery child inserts, while restaurant order-stage notifications run on the order-operations stage changes.
- The recovered candidate's 8-argument handoff RPC call and item insert columns match the current catalog, but its idempotency and commercial tenant/license checks remain insufficient.
- The live database currently has no candidate idempotency table and no atomic checkout RPC.

The static CI gate was extended to assert these compatibility facts. The first run exposed one brittle test-string mismatch; that assertion was corrected. The subsequent run **passed**:
- Workflow run: `51508005300` (Food order atomic safety gate, run #5)
- Head commit: `14c65c728c21b217aa25825fd518ad9d3749448e`
- Job: `Fail-closed checkout and source provenance` — success
- Result: static source/contract assertions only; not PostgreSQL integration, concurrency, rollback, or device checkout proof.

Commits for this audit batch:
- Read-only live contract and trigger audit: `4f273d7c12ff398ad8bea1957b84b5495b1352d2`
- Expanded static compatibility assertions: `7da08f6f8689344720cb26dc8204b58e485a67c7`
- CI watches the live schema contract: `1e326b11f43973a0cf4bdbb57817499eb3440243`
- Corrected assertion after the first failing run: `14c65c728c21b217aa25825fd518ad9d3749448e`

The checkout remains fail-closed. No production DDL/DML, migration, RPC replacement, paid branch/service, or `main` update was performed.
