# Courier support-relation consumer-chain review — 2026-12-21

Branch: `feature/maaref-commercial-platform`  
Mode: static repository/source review using the checked-in migration files and previously captured read-only catalog snapshots. No SQL execution, database access, production data access, or schema change occurred in this step.

## Executive finding

The two missing creation sources are not isolated omissions. Each relation is consumed by later migrations and by trigger/RPC paths. The existing migrations are consumers or hardening changes; none of the reviewed files supplies the authoritative CREATE TABLE source. The preflight must remain blocked.

## 1. `public.courier_monitoring_events`

### Current-state evidence
The read-only catalog snapshot records:
- 15 columns, including user/source/organization/group identity, event type/severity, timestamps, last coordinates, details, and JSON metadata.
- Foreign keys to `auth.users`, `organizations`, and `courier_zone_groups`.
- Two partial/open-event indexes plus the primary-key index.
- RLS enabled, no observed table policies, and no anon/authenticated table privileges in the captured column-grant result.
- No user trigger attached directly to this relation.

This is descriptive catalog evidence, not historical DDL.

### Consumer chain
- `private.capture_courier_geo_monitoring()` reads, updates, resolves, and inserts monitoring events for both platform and company courier presence.
- The function depends on `courier_zone_groups`, `courier_zone_group_members`, `courier_operating_zones`, and `private.courier_point_in_polygon(...)`.
- The catalog trigger inventory attaches this function to the company and platform courier-presence paths.
- The zone/group tables have a checked-in creation source in `20261206003428_courier_multi_zone_group_management.sql`; that migration does not create `courier_monitoring_events`.
- `20261206050000_restrict_courier_location_trigger_function.sql` is only a 192-byte hardening artifact in the branch and is not a table-creation source.

### Replay implication
The monitoring table must exist before the monitoring trigger function is installed or any trigger can execute its body. Reconstructing only the platform core tables or zone-group tables is insufficient.

## 2. `public.delivery_handoff_proofs`

### Current-state evidence
The read-only catalog snapshot records:
- 15 columns covering assignment source/id, delivery request, courier/requester identities, recipient, optional photo/signature/note, GPS coordinates, verification/creation timestamps, and optional GPS accuracy.
- Unique assignment-source/assignment-id constraint; foreign keys to auth users and service requests; source and coordinate checks.
- An authenticated participant-read policy.
- A BEFORE INSERT customer-geofence trigger calling `private.enforce_handoff_proof_customer_geofence()`.
- RLS enabled and no FORCE RLS.

Again, this is current-state evidence, not historical DDL.

### Consumer chain
- `20261206010000_courier_private_handoff_proofs.sql` creates the private Storage bucket and policies, plus `private.can_view_courier_handoff_photo(text)` and `public.submit_delivery_handoff_proof(...)`. It inserts/selects from `delivery_handoff_proofs`; it does **not** create the relation.
- `20261213151200_protect_submitted_courier_handoff_proof_files.sql` replaces the Storage delete policy and queries the proof relation.
- `20261213151500_enforce_customer_geofence_on_handoff_proof.sql` defines the geofence trigger function and attaches it to the proof relation.
- `20261213151700_fix_delivery_handoff_customer_identity.sql` replaces the proof-submission implementation and inserts into the relation.
- The handoff path also depends on `delivery_handoff_codes`, `delivery_handoff_details`, `service_requests`, company/platform assignment/event tables, Storage objects, and `extensions.digest`. Those dependencies must be ordered and reviewed as a unit.

### Replay implication
The proof table must precede the first consumer migration at version `20261206010000`; it must also exist before the later Storage policy and geofence trigger migrations. The existence of `20261201200000_secure_delivery_handoff_details.sql` does not solve this: that file creates the separate `delivery_handoff_details` relation, not `delivery_handoff_proofs`.

## 3. Source-search conclusion

The branch's recursive tree and the previously recorded branch/history scans do not identify an authoritative CREATE TABLE migration for either support relation. The checked-in SQL files listed above are consumers/hardening layers. The catalog snapshot provides columns, constraints, indexes and selected access metadata, but it is not a substitute for the original DDL, object ownership, complete grants/policies, or original migration history.

## 4. Required recovery order

1. Recover the original migration/archive or authoritative source commit for both support relations and the missing platform-courier foundation migrations.
2. Verify exact table DDL, constraints, indexes, policies, grants, owner, and checksums against the catalog evidence.
3. Reconstruct helper-function and trigger dependency order, including Storage bucket/policies and extension prerequisites for handoff proofs.
4. Resolve duplicate migration versions using the historical applied ledger and original source order.
5. Only then prepare a disposable local bootstrap/replay plan and role-based authorization tests.

## Decision

**Still blocked from local replay and owner-dashboard integration.** No executable SQL was generated from the catalog notes. No migration/config change, production change, manual workflow run, paid resource, or merge to `main` was performed.
