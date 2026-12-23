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
## Migration replay blocker provenance cross-check — 2026-12-23

A further source-history and read-only production-ledger check was completed. No SQL was executed and no migration files were renamed, resequenced, or edited.

### Duplicate migration version source history

| Existing version | File | Source-history evidence |
|---|---|---|
| `20261206023000` | `courier_delivery_ratings.sql` | Initial commit `6325f6f96d67b826a25e615bbd73252bf4f19d91` at 2026-12-05 22:28:14Z; follow-up commit `67af39aa32eca4818cbb828d99a6a0312bc25267` at 22:29:58Z. |
| `20261206023000` | `notify_admins_on_courier_support_replies.sql` | Added in commit `718ee631405893362d5bd62757b15ef1ae1ced7c` at 2026-12-05 23:30:19Z. |
| `20261206030000` | `courier_demand_insights.sql` | Initial commit `667ccda8a6e1a06e14bf30130b9f4dfff0883e73` at 2026-12-05 22:30:24Z; syntax follow-up `70c121264728aff9899e5ecff626e668eef252fc` at 22:30:33Z. |
| `20261206030000` | `courier_support_chat_reliability_and_notifications.sql` | Added in commit `0b2add8757efaa9e424266da603869a58b45c662` at 2026-12-05 23:58:04Z. |

The source history establishes a relative commit chronology inside each duplicate group. In particular, the support-chat reliability migration replaces `reply_courier_support_ticket` with a version that catches notification enqueue failures, so its definition must not be applied before the earlier notification implementation. Commit chronology alone does not authorize changing migration version identifiers or establish a complete production replay order.

### Read-only production migration-ledger cross-check

A read-only query of `supabase_migrations.schema_migrations` for versions `20261206023000`, `20261206030000`, and the selected bootstrap comparison version returned only `20261127173046` (`subscription_policy_and_private_rls_helpers`). Neither duplicate version appears in the returned live ledger rows. This is useful evidence that the duplicate version strings were not recorded as applied under those exact version identifiers in the inspected project; it does not prove that equivalent SQL was never deployed under another version/name or manually.

### Unversioned directory/profile migration source

- `20261127_directory_and_profiles.sql` was introduced in commit `a66eb18bd3055e346d30a8e0d599c2ca1f8c90d8` at 2026-11-27 14:44:15Z with message `Add Supabase directory and auth profile migration`.
- Its body adds `organizations.is_listed` and `organizations.is_verified`, changes the public directory SELECT policy, creates `public.handle_new_user()`, and installs the `auth.users` after-insert trigger.
- Its header explicitly describes it as a one-time migration to run after `schema.sql`; however, its filename has no 14-digit version. The commit timestamp is provenance evidence, not permission to invent a new migration version.

### Safe decision

- Do not rename or resequence the duplicate files based only on commit timestamps. First reconcile exact migration names/versions and SQL effects with a complete deployment ledger or authoritative migration archive, including any equivalent SQL applied under another name.
- Do not move the unversioned file into `schema.sql`, auto-run it, or assign a guessed version. Preserve its original body and provenance until the historical bootstrap sequence is authoritatively reconciled.
- The 12 missing courier/platform-delivery CREATE TABLE sources and seven missing original platform-courier migration bodies remain unrecovered. Later RPC/function files and live catalog snapshots are not substitutes for those original sources.
- The preflight remains fail-closed. No changes to its acceptance rules, no replay bypass, no migration replay, no paid resources, and no production changes were made.

**Result:** provenance improved; replay remains BLOCKED. The next valid recovery input remains an authoritative historical migration archive, original remote, or deployment backup that contains the missing SQL bodies and their original versions/checksums.