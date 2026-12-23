# Platform courier migration recovery manifest — 2026-12-21

## Purpose
A controlled recovery checklist for the missing original platform/free-courier SQL migrations. This manifest was prepared by comparing the live Supabase migration ledger (read-only) with the checked GitHub development-branch history and existing source audit. It is not executable SQL and does not authorize replay.

## Exact applied migration-ledger entries requiring original source recovery

| Production migration version | Production ledger name | Recovery status |
|---|---|---|
| `20261203232105` | `add_platform_free_courier_dispatch` | Original SQL source not found in checked repository refs |
| `20261203232125` | `platform_courier_profile_and_task_rpcs` | Original SQL source not found in checked repository refs |
| `20261203232135` | `prevent_company_and_platform_courier_overlap` | Original SQL source not found in checked repository refs |
| `20261203232239` | `secure_platform_courier_data_and_route` | Original SQL source not found in checked repository refs |
| `20261203232455` | `prioritize_company_fallback_before_free_courier` | Original SQL source not found in checked repository refs |
| `20261203232612` | `free_courier_hours_and_leave_controls` | Original SQL source not found in checked repository refs |
| `20261203232745` | `free_courier_wallet_and_payouts` | Original SQL source not found in checked repository refs |

These are exact version/name pairs read from the production migration ledger. The migration ledger proves that versions were recorded as applied; it does not preserve their SQL bodies or checksums in the result used for this review.

## Unresolved live relations requiring authoritative CREATE TABLE sources

1. `public.platform_courier_profiles`
2. `public.platform_courier_presence`
3. `public.platform_courier_response_metrics`
4. `public.platform_courier_operating_hours`
5. `public.platform_courier_leave_requests`
6. `public.platform_courier_wallet_ledger`
7. `public.platform_courier_payout_requests`
8. `public.platform_delivery_assignments`
9. `public.platform_delivery_dispatch_attempts`
10. `public.platform_delivery_events`
11. `public.courier_monitoring_events`
12. `public.delivery_handoff_proofs`

The ten platform courier/platform delivery relations are part of the missing foundation. The last two relations have separate unresolved creation-source chains.

## Additional unresolved function/trigger source items

- `private.capture_courier_geo_monitoring()`
- `private.seed_platform_courier_hours()`
- `private.disable_free_courier_when_joining_company()`

Other trigger/function source items remain as listed in `trigger_function_source_and_dependency_audit_20261221.md`; do not treat this short list as the full dependency closure.

## Recovery package required before replay

Obtain one authoritative source artifact containing the original SQL bodies and provenance, preferably the original migration directory/archive or historical commit export. For each migration above, verify:
- exact filename, version, name, full SQL body, and original commit/source;
- relation/function definitions and all transitive dependencies;
- policies, grants, column privileges, function owner, SECURITY DEFINER/INVOKER, function settings and ACLs;
- trigger definitions, timing/events, enabled state, ordering, and later replacement migrations;
- extensions, secrets/configuration prerequisites, and required external services;
- checksums against any available deployment/archive records.

Then reconcile the recovered SQL against the live catalog snapshots and the production migration ledger. Do not generate a replay migration from current-state snapshots alone.

## Explicit safety boundary
- Read-only production migration-ledger inspection only.
- No production SQL/DDL/DML, grants, policies, or configuration changes.
- No Supabase paid branch or new paid project.
- No migration replay, local Docker/Supabase execution, or manual GitHub Actions dispatch.
- No merge to `main`.
- Development branch only: `feature/maaref-commercial-platform`.

## Current decision
**RECOVERY BLOCKED — authoritative original SQL source is still missing.** The next valid input is the original migration archive/history or an authorized backup/artifact containing these exact source bodies.


## Follow-up repository-wide branch sweep — 2026-12-23

A further read-only Git object/history check was performed after the original manifest was written:

- Confirmed the current development branch head and recursively inspected its Git tree. None of the seven exact migration filenames listed above exists in that tree.
- Queried path-specific commit history for all seven exact filenames, scoped to `feature/maaref-commercial-platform`; all seven returned empty histories.
- Inspected recursive Git trees at the current heads of `main`, `integration/maaref-release`, `release/maaref-launch-2026-12-19`, `qa/maaref-release-validation`, and `architecture/courier-admin-organization`. None contained the seven original migration files.
- Related later migrations and catalog snapshots are present, but they are not the original source bodies and do not establish the missing initial table/function definitions.

This narrows the repository recovery route: the seven originals were not found in the inspected active/release branches or their path histories. It does not prove that no unlisted remote, deleted Git object, external archive, or deployment backup exists. Do not synthesize replacements from later migrations or live catalog snapshots.

## Next admissible recovery route

Continue only if a distinct authoritative source becomes available: an old repository archive/remote, a backup artifact, or a deployment export that preserves the exact SQL bodies and provenance. Otherwise keep the replay gate closed and continue menu work that does not depend on courier schema replay.