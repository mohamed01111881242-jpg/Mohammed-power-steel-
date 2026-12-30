# Maaref courier clean-room replay source gaps — 2026-12-30

## Scope and safety

This is a read-only source-history assessment of the commercial-platform feature branch at commit `3edcebf0c747b15650e664625b637cf573b6be32`. No production database was modified, no migration was executed, no migration ledger was edited, and no missing schema was synthesized.

The GitHub Actions run `52842494008` stopped at `supabase/audits/replay_preflight.py` before Supabase CLI installation or database startup. This is an intentional fail-closed result, not a runtime SQL failure.

## Verified preflight blockers

1. **Two duplicate migration version groups**
   - `20261206023000`: `courier_delivery_ratings.sql` and `notify_admins_on_courier_support_replies.sql`.
   - `20261206030000`: `courier_demand_insights.sql` and `courier_support_chat_reliability_and_notifications.sql`.
   - Git history shows the colliding files were introduced in separate commits and at different author times. The filenames alone do not establish their production execution order. Do not retimestamp or rename them until the original applied order and ledger mapping are proven.

2. **Unversioned migration input**
   - `supabase/migrations/20261127_directory_and_profiles.sql` has no 14-digit migration version. Its execution position is undefined. Do not assign it a guessed timestamp.

3. **Incomplete historical source chain**
   - `supabase/SETUP.md` records 34 historical production migrations and explicitly warns that not all matching source files are present/verified. This prevents claiming a clean-room replay from the current repository.

4. **Missing authoritative CREATE TABLE source for live courier relations**
   The preflight identifies 12 relations:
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

## Evidence that must not be mistaken for source history

`supabase/audits/platform-courier-live-catalog-snapshot-20261221.sql` contains catalog DDL for 10 of the listed relations. Its own header states that it is a read-only live catalog snapshot, not original migration history or a standalone replay script, and that it omits dependencies and exact historical migration semantics. It therefore cannot be promoted into a bootstrap migration or used to claim a complete replay.

The two relations not found in that snapshot are `courier_monitoring_events` and `delivery_handoff_proofs`. Existing references in later migrations do not establish their original table definitions.

## Safe resolution sequence

1. Obtain an authoritative backup/schema export and migration ledger export from the project owner, preserving timestamps and object definitions.
2. Recover the original SQL bytes for the 34 historical ledger entries and reconcile each ledger version to a source hash.
3. Determine the intended ordering of both duplicate-version pairs from the actual production ledger and historical commit/source evidence; do not infer order from filenames.
4. Establish the exact intended position and provenance of `20261127_directory_and_profiles.sql`.
5. Recover original CREATE TABLE definitions and dependencies for all 12 courier relations from authoritative historical sources. Treat the 2026-12-21 catalog snapshot as comparison evidence only.
6. Build a disposable replay fixture from the verified history, then run the complete replay and security assertions. Keep the preflight fail-closed until every blocker is resolved.

## Related successful independent validation

The staff/support authorization branch has a separate successful disposable PostgreSQL workflow, run `52843334772`, including the added support department predicate behavior checks. This result does not resolve any of the courier/commercial migration source gaps above.

## Release decision

**Replay remains blocked.** Do not enable automatic migration replay, run the historical migrations against production, edit the production migration ledger, or claim clean-room reproducibility until the source-history evidence above is complete.

## Follow-up cross-branch check

A later read-only comparison against the clean pre-deployment candidate branch `release/maaref-clean-predeploy-20261230` found that it resolves the two filename collisions by placing the support-notification files at versions `20261206023001` and `20261206030001`. Both candidate files have byte-identical Git blob hashes to their counterparts on the feature branch:

- `notify_admins_on_courier_support_replies.sql`: `2875d5043696ea454881ccd586f056d05a089442`.
- `courier_support_chat_reliability_and_notifications.sql`: `751dc1c5597e34f55c645cb70bc44a7680dd3357`.

This is a useful candidate-branch collision resolution, but it is not by itself proof of the historical production migration order or a substitute for ledger-to-source hash reconciliation. The release candidate still contains the unversioned directory bootstrap file and the historical setup warning; it also does not include the audit snapshot or the fail-closed replay preflight script. Do not infer that the courier clean-room replay is now cleared.

The current check-runs attached to release candidate SHA `dc7c99692d5d336dbf894c05ef287838943edd1a` show the existing replay job and support/runtime checks completed successfully. The replay job's scope and bootstrap baseline must still be read alongside the source gaps above; it does not prove the missing original courier CREATE TABLE history has been recovered.
