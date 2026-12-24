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
