# Courier schema recovery inventory

Status: read-only inventory captured from the Maaref Supabase project on 2026-12-20.
Target: disposable local Supabase replay only. This document does not authorize or perform production DDL, DML, grants, RLS changes, RPC changes, or migration application.

## Verified platform courier relations

The live catalog contains these relations:

| Relation | Observed columns |
|---|---:|
| platform_courier_profiles | 11 |
| platform_courier_presence | 8 |
| platform_courier_response_metrics | 5 |
| platform_courier_operating_hours | 7 |
| platform_courier_leave_requests | 11 |
| platform_courier_wallet_ledger | 8 |
| platform_courier_payout_requests | 10 |
| platform_delivery_assignments | 9 |
| platform_delivery_dispatch_attempts | 9 |
| platform_delivery_events | 6 |

All ten relations above were observed in the public schema. The six platform_courier_* relations for which policy output was retrieved have RLS enabled. The retrieved policies are self-read SELECT policies for authenticated users; this is not evidence that the complete policy set for all ten tables has been reconstructed.

## Observed dependencies outside the platform tables

The live catalog also contains:

- courier_zone_groups
- courier_zone_group_members
- courier_operating_zones
- courier_start_assignments
- courier_start_attendance
- courier_start_reminder_log
- courier_operating_hours
- admin_courier_location_history

The geo-monitoring trigger function references courier_monitoring_events, courier_zone_groups, courier_zone_group_members, courier_operating_zones, and private.courier_point_in_polygon(...).

The attendance guard references courier_start_assignments, courier_start_attendance, and private.courier_shift_start_time(...).

The audit trigger writes to platform_admin_audit_log.

The shared location-history trigger writes to admin_courier_location_history and is attached to platform_courier_presence. It obtains organization_id through row JSON because the platform presence row does not have that column.

## Observed triggers on platform courier tables

- platform_courier_profiles: audit_courier_admin_change (INSERT/UPDATE/DELETE), seed_platform_courier_hours_after_insert (INSERT).
- platform_courier_presence: capture_free_courier_location_history (INSERT/UPDATE), trg_capture_platform_courier_geo_monitoring (INSERT/UPDATE), trg_guard_platform_start_attendance (INSERT/UPDATE).
- platform_courier_leave_requests: audit_courier_admin_change (INSERT/UPDATE/DELETE).
- platform_courier_payout_requests: audit_courier_admin_change (INSERT/UPDATE/DELETE).
- platform_courier_wallet_ledger: audit_courier_admin_change (INSERT/UPDATE/DELETE).

Trigger function definitions were read from the live catalog. They are not sufficient on their own to reconstruct every dependency or the original migration ordering.

## Important security observations

- RLS was enabled on the platform courier relations inspected.
- Self-read policies were observed for profile, presence, response metrics, operating hours, leave requests, payout requests, and wallet ledger where policies were returned.
- The live routine inventory includes SECURITY DEFINER administrative RPCs and courier self-service RPCs. Their existence and grants must be replayed and tested as a separate layer.
- No live grants, policies, functions, triggers, or data were changed during this audit.

## Replay blocker

The current isolated workflow applies only:

1. supabase/schema.sql
2. supabase/subscriptions.sql
3. repository migrations

Those baseline SQL files do not define the platform courier tables. The current replay therefore reaches a later migration that expects public.platform_courier_presence before that relation has been created, and fails with SQLSTATE 42P01.

The failing observed run is:
https://github.com/mohamed01111881242-jpg/Mohammed-power-steel-/actions/runs/50676636243

## Recovery requirements before writing an executable bootstrap migration

1. Recover exact column definitions, defaults, primary/foreign/check constraints, indexes, and RLS state for all ten platform relations.
2. Recover exact definitions and dependency order for the referenced zone, attendance, monitoring, audit, and location-history objects.
3. Recover every function called by the relevant triggers and RPCs, including private helpers.
4. Reconstruct the intended grants and policies from catalog evidence and repository history; do not infer grants from function existence.
5. Add a deterministic local bootstrap layer before migrations that reference these objects.
6. Run structural assertions and actual two-tenant runtime isolation tests in a disposable local database.
7. Only after all assertions pass, consider whether the migration replay workflow should include the recovery layer.

## Explicit non-goals

- No migration has been applied to production.
- No production data has been copied into a local environment.
- No tenant has been created in production.
- No public booking page, courier dispatch, payout, or payment flow has been enabled.
- This inventory is not a claim that the recovery migration or tenant-isolation tests have passed.
