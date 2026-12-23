# Historical courier migration source recovery — 2026-12-23

## Scope and safety

This is a read-only source-history investigation recorded on the development branch.
No production Supabase calls, SQL execution, migration replay, DDL/DML, or main-branch changes were performed.

## Confirmed original migration sources

The following files were located in historical GitHub commits and independently fetched from the current development branch. They are already present; they must not be re-added as duplicate migrations.

| Migration path | Original source commit | Current development-branch blob |
|---|---|---|
| `supabase/migrations/20261130180000_restaurant_menu_and_delivery_areas.sql` | `1207439e5c34d3cc0ee896f830a522f09b24280d` | `d590aae4dd98783bd7ad6fe39f61749aea6d09a1` |
| `supabase/migrations/20261201210000_delivery_courier_dispatch.sql` | `e58f010d65f56a0e57dabaaf47400ed2eeb678e3` | `14766f807351e2ce5cee6f307c6147b18465adcf` |
| `supabase/migrations/20261201220000_courier_dispatch_accountability.sql` | `0550f79aa1b7d2c599ce4a34d02562dca5104a30` | `8ea06592acb1a44057ed4880d33c54f0d112434d` |
| `supabase/migrations/20261202065000_atomic_external_request_creation.sql` | `acc41a1432d5759cb8325199ffdeef64c5f76036` | `1049dbf56630e3663a9174a7afd3d1971743eecc` |
| `supabase/migrations/20261201240000_courier_leave_wallet_incentives.sql` | `8175c57492ada2eb88de9924b44ad9ec5b9fa750` | `961ad01ae7242745d2ba01db1d054b6267ecee58` |
| `supabase/migrations/20261202040000_delivery_courier_schedule_guard.sql` | `ab2f09c40652e174af6038b2ab557cac0ba6d434` | `07e3e183b2ca92940da85c8546296c98dd715360` |
| `supabase/migrations/20261204063243_seed_delivery_company_courier_default_hours.sql` | `14d742c881a967e9afb38e7cfabf9f86fd6d4d6f` | `695fef9635663a69f690a83b3e62acffe6eb4b29` |

Historical source commits:
- https://github.com/mohamed01111881242-jpg/Mohammed-power-steel-/commit/1207439e5c34d3cc0ee896f830a522f09b24280d
- https://github.com/mohamed01111881242-jpg/Mohammed-power-steel-/commit/e58f010d65f56a0e57dabaaf47400ed2eeb678e3
- https://github.com/mohamed01111881242-jpg/Mohammed-power-steel-/commit/0550f79aa1b7d2c599ce4a34d02562dca5104a30
- https://github.com/mohamed01111881242-jpg/Mohammed-power-steel-/commit/acc41a1432d5759cb8325199ffdeef64c5f76036
- https://github.com/mohamed01111881242-jpg/Mohammed-power-steel-/commit/8175c57492ada2eb88de9924b44ad9ec5b9fa750
- https://github.com/mohamed01111881242-jpg/Mohammed-power-steel-/commit/ab2f09c40652e174af6038b2ab557cac0ba6d434
- https://github.com/mohamed01111881242-jpg/Mohammed-power-steel-/commit/14d742c881a967e9afb38e7cfabf9f86fd6d4d6f

## Important naming mismatch in replay preflight

The current `supabase/audits/replay_preflight.py` requires authoritative CREATE TABLE sources for these 12 live-catalog relations:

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

The historical migrations confirmed above create a different set of public relations, including `delivery_courier_presence`, `delivery_courier_assignments`, `delivery_dispatch_attempts`, `courier_leave_requests`, and related objects. Their existence does **not** prove the 12 expected `platform_*` relations have authoritative CREATE TABLE sources.

No automatic renaming, aliasing, schema substitution, or generated bootstrap was attempted. The next recovery pass must locate the original commits/files for the exact 12 relation names, or establish from an authoritative schema-history record that the preflight inventory is stale and can be corrected safely. A production catalog snapshot alone is not an original migration source.

## Replay status

Not run. The existing preflight remains fail-closed and the known historical SETUP.md warning about incomplete migration history remains unresolved. The isolated PostgreSQL replay must not proceed until:
1. The exact 12 relation sources are found or their inventory is reconciled against authoritative history.
2. All migration filename/version conflicts and bootstrap prerequisites are resolved from original sources.
3. A clean disposable PostgreSQL/Supabase test environment is provisioned in CI.
4. Replay and RLS regression tests pass there.

## Result

Seven original migration files were confirmed present in the development branch. This is partial source recovery, not full recovery of the 12 missing platform-courier relation definitions, and not a replay pass.


## Second-pass cross-branch and exact-name search

A second search pass covered the repository branches (including `architecture/courier-admin-organization`, `integration/maaref-release`, `release/maaref-launch-2026-12-19`, `qa/maaref-release-validation`, and `main`) and searched commit history for each of the 12 expected relation names. GitHub commit search returned no matching commits for any exact relation name.

The following additional original migration sources were confirmed present on the development branch and checked against other available branches:

- `20261201240000_courier_leave_wallet_incentives.sql` — creates legacy-named courier leave/wallet/payout foundations; it does not create the expected `platform_courier_*` names.
- `20261202040000_delivery_courier_schedule_guard.sql` — defines the schedule/leave dispatch guard; not a CREATE TABLE source for the expected platform relation set.
- `20261204063243_seed_delivery_company_courier_default_hours.sql` — seeds operating hours and depends on `public.courier_operating_hours`; it does not create that table.
- `20261213151200_protect_submitted_courier_handoff_proof_files.sql` — a storage deletion policy references `public.delivery_handoff_proofs`, but this policy migration is not the table's CREATE TABLE source.

The same leave/wallet migration and handoff-proof storage policy were found on other branches, including the architecture branch and main. This confirms those branches do not currently supply a missing original CREATE TABLE source by simply copying their version of these files.

## Updated recovery conclusion

No authoritative CREATE TABLE source for the exact 12 expected `platform_*`/monitoring/handoff relations was recovered in this pass. There is evidence of a legacy-named courier schema and later policies/functions that depend on some relations, but no evidence establishing that those legacy tables are equivalent to the platform-prefixed catalog relations.

Do not rename tables, synthesize migrations, or relax the preflight based on this evidence. The remaining valid paths are:
1. Recover the authoritative migration archive/source branch or original commit that introduced the platform-prefixed schema.
2. Obtain an approved schema-history artifact that explicitly maps each expected relation to its canonical CREATE TABLE source and migration version.
3. If the preflight inventory itself was generated from a different subsystem, have the schema owner approve a corrected inventory with traceable provenance before changing the gate.

The exact-name search returned no commit matches; this is a bounded GitHub history search, not proof that no external backup or unindexed source exists.

## Third-pass provenance and scope reconciliation

The replay preflight's own source shows that `EXPECTED_COURIER_REPLAY_RELATIONS` is a manually maintained tuple introduced with this comment: "Live-catalog inventory confirms these relations exist in production". It is not read from a migration manifest, migration ledger, or historical baseline. The CREATE TABLE check then searches only `schema.sql`, `subscriptions.sql`, and files under `supabase/migrations/`.

The 2026-12-21 catalog snapshot explicitly declares its scope as **ten platform/free-courier tables**. Its CREATE TABLE inventory is:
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

The two additional names in the preflight tuple, `courier_monitoring_events` and `delivery_handoff_proofs`, are not CREATE TABLE entries in that ten-table snapshot. The separate function/trigger snapshot references `courier_monitoring_events` in monitoring function bodies and references `delivery_handoff_proofs` in a delivery-completion check. These references establish dependencies, not their canonical CREATE TABLE source or owning subsystem.

This distinction matters: the current blocker is a missing authoritative source for ten platform/free-courier catalog tables plus two referenced dependency tables, while the preflight inventory itself is an audit-maintained list based on live catalog observations. It must not be treated as proof that all twelve tables belong to one migration or one subsystem.

No evidence in this pass establishes that the inventory is stale. Therefore the gate remains unchanged. The next provenance check should trace the introduction of the monitoring and handoff-proof dependencies separately, and identify the historical source/owner for each of the ten platform/free-courier tables. A reviewed source-history mapping is required before any inventory correction or replay attempt.

No production connection, SQL execution, schema mutation, migration replay, or main-branch change occurred in this pass.

## Fourth-pass dependency tracing

A broader filename inventory and targeted source inspection found additional evidence about when the missing relations became dependencies:

### Platform/free-courier tables

- `20261204061504_admin_courier_management_controls.sql` already queries `platform_courier_profiles` and `platform_delivery_assignments`; it does not create either table.
- `20261204114500_admin_courier_control_center_tracking.sql` creates `admin_courier_location_history`, while its RPC reads `platform_courier_profiles` and `platform_delivery_assignments`. It is not their bootstrap source.
- `20261206001459_courier_registration_codes_weekly_start_location_and_attendance.sql` creates four separate onboarding/attendance tables, but its functions insert into and join `platform_courier_profiles`; it does not create that platform table.
- `20261206002125_admin_courier_automatic_performance_scoring.sql` and `20261206002207_admin_courier_live_operations_map.sql` are function-only consumers of platform courier tables.
- `20261206003428_courier_multi_zone_group_management.sql` creates zone/group tables and checks membership against `platform_courier_profiles`; it does not create the profile table.
- `20261206020000_courier_sos_alerts.sql`, `20261206023000_courier_delivery_ratings.sql`, and `20261206033000_courier_per_order_earnings.sql` create their own feature tables or functions but consume the platform courier relations.

This establishes that the platform-prefixed relations were already assumed by multiple early-December migrations. It does not identify their original CREATE TABLE migration. The reviewed migrations show a dependency chain, not a valid bootstrap substitute.

### Handoff proof

- `20261206010000_courier_private_handoff_proofs.sql` defines the private submission/access functions and inserts into `public.delivery_handoff_proofs`; it does not create the table.
- `20261213151500_enforce_customer_geofence_on_handoff_proof.sql` adds a trigger to the same table; it does not create it.
- `20261213152100_require_accurate_gps_at_delivery_proof.sql` alters the same table to add/require GPS accuracy; it is an ALTER migration, not the original CREATE TABLE source.
- `20261213151200_protect_submitted_courier_handoff_proof_files.sql` protects stored proof files but is not the relation's CREATE TABLE source.

### Monitoring relation

The live function/trigger snapshot shows the monitoring function writing/updating `public.courier_monitoring_events` during courier availability and geofence monitoring. The snapshot does not include a CREATE TABLE definition for this relation. The reviewed migration filename inventory did not reveal a clearly named monitoring-table bootstrap, and no canonical source was established.

### Revised evidence classification

| Relation group | Evidence found | Source status |
|---|---|---|
| Ten platform/free-courier relations | Multiple migrations depend on them; 10-table live catalog snapshot contains their definitions | Original CREATE TABLE migration not recovered |
| `delivery_handoff_proofs` | Submission functions, geofence trigger, later ALTER and storage policies | Original CREATE TABLE migration not recovered |
| `courier_monitoring_events` | Function/trigger snapshot references writes and updates | Original CREATE TABLE migration not recovered |

The earliest reviewed consumers are already present by 2026-12-04 for core platform courier tables, and by 2026-12-06 for handoff-proof functions. This narrows the historical window but does not authorize reconstructing the missing definitions from live snapshots or later ALTER/function code.

No production database access, SQL execution, migration replay, DDL/DML, or main-branch change occurred.

## Fifth-pass branch and Git-history check

The current branch, `architecture/courier-admin-organization`, `integration/maaref-release`, `release/maaref-launch-2026-12-19`, `qa/maaref-release-validation`, and `main` were compared at the migration-filename inventory level. They carry the same relevant courier migration sequence and do not expose an additional platform-courier bootstrap file. The branch `feature/cloud-platform-next-step` did not expose a courier migration inventory at the queried path.

The repository's baseline files were checked directly:
- `supabase/schema.sql` creates only the six core marketplace tables (`profiles`, `organizations`, `memberships`, `service_requests`, `offers`, `activity_log`).
- `supabase/subscriptions.sql` creates platform-admin and subscription tables; it does not create the courier/platform-delivery relations.
- The preflight's source set is exactly these two baseline files plus every SQL file in `supabase/migrations/`.

Path-specific Git history confirms:
- `20261201210000_delivery_courier_dispatch.sql` was present in the December 1 courier-dispatch history and creates the legacy `delivery_courier_*` relations, not the platform-prefixed relation set.
- `20261204061504_admin_courier_management_controls.sql` was introduced on December 4 with the commit message "Track platform courier administration migration"; it consumes `platform_courier_profiles` and `platform_delivery_assignments` but has no CREATE TABLE statements for them.
- `20261206001459_courier_registration_codes_weekly_start_location_and_attendance.sql` was introduced on December 6 and creates separate onboarding/attendance tables while consuming `platform_courier_profiles`.

This narrows the likely source gap: the platform-prefixed courier schema was already assumed by the December 4 admin migration, but its foundational CREATE TABLE source is absent from the checked baseline and the relevant branch migration inventories. The exact source commit/archive may be outside the branches and path history checked so far, or the relations may have been created through a non-migration workflow. Neither possibility is proven.

No migration was copied from a different subsystem, no SQL was synthesized, no replay was run, and no production or main-branch change was made.

## Sixth-pass provenance finding: first observable dependency

A path-specific commit-history check found the first confirmed platform-courier schema dependency in the checked migration history:
- On December 4, commit `d3c6ad005adda81dc8f6f29733f4155f6153f87f` introduced `20261204061504_admin_courier_management_controls.sql` ("Track platform courier administration migration"). That migration consumes platform courier relations but does not create their foundational tables.
- On December 5, commit `acf73dd959e5c4e864af835e1710681055dd4999` modified `20261206041000_apply_courier_shift_requests_to_availability.sql` to require an approved row in `platform_courier_profiles`. This confirms the dependency was already assumed before the December 6 feature sequence.
- On December 6, commit `a6e7b8ef23acded600525fa578c0ae9b65b5e76c` expanded live courier operations UI. On December 13, commit `2daca55029ac04081595b613efe1d5273edf2865` added RLS hardening against the same platform profile/presence tables. These are consumers/hardening, not table bootstrap sources.

Broader commit-message searches for platform-courier creation/profile-schema/bootstrap terms did not identify an authoritative source commit. The public branch inventory and checked migration histories still show no recoverable CREATE TABLE source for the expected 12 relations. No evidence of a deletion or rename of the missing bootstrap file has been established; therefore it is not accurate to label this a proven deleted migration.

## Work-priority correction

The source-recovery investigation has reached diminishing returns: it establishes an unresolved historical schema gap, but cannot safely reconstruct the missing schema. Further broad searches should be time-boxed and should not block independent digital-menu frontend work. The next productive track is to continue menu-specific static/isolated checks and close checkout/manager UI gaps while preserving the replay blocker as an explicit separate dependency. Any database-backed menu test remains gated on a verified isolated schema.
