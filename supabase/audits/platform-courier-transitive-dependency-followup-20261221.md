# Platform courier transitive dependency follow-up — 2026-12-21

## Scope and safety
Read-only catalog inspection of Supabase production project `llkxjglbxxsrhagjfhqx`, plus source-repository inspection. No production objects, data, grants, policies, or migrations were changed. This is an audit note, not a recovery migration and not replay-ready SQL.

## New catalog inventory
A live catalog query inspected the known platform-courier and delivery support relations. Every listed relation was present in production and had RLS enabled; none had FORCE ROW LEVEL SECURITY.

| Relation | Columns | Constraints | Indexes | Policies | User triggers |
|---|---:|---:|---:|---:|---:|
| admin_courier_location_history | 8 | 2 | 2 | 0 | 0 |
| courier_monitoring_events | 15 | 7 | 3 | 0 | 0 |
| courier_operating_zones | 8 | 3 | 2 | 0 | 1 |
| courier_shift_requests | 16 | 11 | 3 | 1 | 1 |
| courier_start_assignments | 15 | 11 | 2 | 0 | 2 |
| courier_start_attendance | 10 | 5 | 2 | 0 | 0 |
| courier_zone_group_members | 3 | 3 | 2 | 0 | 1 |
| courier_zone_groups | 9 | 6 | 1 | 0 | 1 |
| delivery_company_ledger | 13 | 10 | 3 | 0 | 0 |
| delivery_courier_assignments | 11 | 7 | 5 | 1 | 6 |
| delivery_courier_presence | 8 | 5 | 2 | 1 | 3 |
| delivery_fee_settlements | 18 | 12 | 4 | 1 | 1 |
| delivery_finance_ledger | 10 | 8 | 3 | 0 | 1 |
| delivery_handoff_details | 8 | 7 | 1 | 0 | 0 |
| delivery_handoff_proofs | 15 | 8 | 3 | 1 | 1 |
| delivery_request_pickup_locations | 8 | 6 | 1 | 0 | 0 |
| delivery_route_details | 20 | 13 | 2 | 0 | 4 |
| delivery_service_areas | 10 | 6 | 2 | 2 | 1 |
| memberships | 6 | 5 | 5 | 3 | 5 |
| organizations | 16 | 3 | 4 | 5 | 3 |
| platform_admin_audit_log | 7 | 2 | 1 | 1 | 0 |
| platform_courier_leave_requests | 11 | 6 | 2 | 1 | 1 |
| platform_courier_operating_hours | 7 | 3 | 1 | 1 | 0 |
| platform_courier_payout_requests | 10 | 5 | 2 | 1 | 1 |
| platform_courier_presence | 8 | 6 | 2 | 1 | 3 |
| platform_courier_profiles | 11 | 4 | 2 | 1 | 2 |
| platform_courier_response_metrics | 5 | 5 | 1 | 0 | 0 |
| platform_courier_wallet_ledger | 8 | 5 | 1 | 1 | 1 |
| platform_delivery_assignments | 9 | 5 | 3 | 1 | 1 |
| platform_delivery_dispatch_attempts | 9 | 8 | 4 | 0 | 0 |
| platform_delivery_events | 6 | 3 | 1 | 0 | 0 |
| restaurant_external_delivery_dispatch | 12 | 9 | 5 | 0 | 1 |
| service_requests | 18 | 13 | 7 | 4 | 9 |

Counts are current catalog facts only; they do not capture complete DDL, grants, ownership, policies' expressions, or dependent types.

## Trigger dependency expansion
The live trigger scan shows platform and company courier paths share important routines and supporting objects:

- `private.audit_courier_admin_table_change()` is attached to platform courier profiles, leave requests, payout requests, wallet ledger, and company-side courier operating zones, shift requests, start assignments, zone-group members, zone groups, and courier profiles.
- `private.capture_courier_geo_monitoring()` is attached to both platform and company courier presence; its body reads/writes `public.courier_monitoring_events`, `courier_zone_groups`, `courier_zone_group_members`, and `courier_operating_zones`, and calls `private.courier_point_in_polygon`.
- `private.guard_courier_start_attendance_before_availability()` is attached to both presence tables and depends on `courier_start_assignments`, `courier_start_attendance`, and `private.courier_shift_start_time`.
- `private.enforce_courier_operating_zone_assignment()` is attached to platform and company assignment tables and depends on `courier_zone_group_members`, `courier_zone_groups`, `delivery_route_details`, `courier_operating_zones`, and polygon helper routines.
- Both platform and company presence use `public.capture_admin_courier_location_history()`, writing to `admin_courier_location_history`.
- Company delivery assignments additionally invoke campaign-award, fee-settlement, schedule-eligibility, courier-notification, and operating-zone routines.
- Other related trigger paths touch delivery handoff proof geofencing, route timeline auditing, restaurant dispatch, delivery finance auditing, and tenant delivery-area guards.

This confirms the platform courier feature cannot be replayed in isolation from the shared company-courier and delivery subsystem.

## Important method limitation
A `pg_depend` lookup against PL/pgSQL routine OIDs did not yield a reliable complete relation dependency list. PL/pgSQL body references are not fully represented as catalog dependencies. The trigger inventory and source-body inspection are therefore necessary complements, not a substitute for a full dependency graph. Dynamic SQL and unqualified identifiers remain potential blind spots.

## Source-origin status
Targeted GitHub code-search requests for explicit `CREATE TABLE public.courier_monitoring_events`, `delivery_handoff_proofs`, and `admin_courier_location_history` returned zero matches, but the API marked these code-search results `incomplete_results=true`; this is not conclusive proof that source DDL does not exist. Earlier full checked-branch filename scans still found no original platform-courier foundation migrations. The two unresolved support tables and the location-history table therefore remain source-origin blockers until their authoritative creation scripts are recovered or a complete approved reconstruction process is established.

## Decision
Do not create a recovery migration yet. Next required work is to extract exact live DDL for the newly identified support relations (columns, types, defaults, constraints, indexes, policies, grants, owners, triggers, and dependent routines), map each object to authoritative source migrations, and review all cross-links before any replay plan is proposed. Keep `supabase/config.toml` migrations disabled and preserve production and `main` unchanged.
