# Platform courier function dependency closure — 2026-12-21

## Scope

Read-only dependency review of the exact 37 live function definitions saved in `platform-courier-live-function-trigger-snapshot-20261221.sql`. The snapshot names were matched to live `pg_proc` definitions in Supabase project `llkxjglbxxsrhagjfhqx` (37/37 present). Function bodies were scanned for schema-qualified references to `public`, `private`, `auth`, `storage`, and `extensions`.

This is a source-text dependency inventory, not a complete PostgreSQL dependency graph. PL/pgSQL dynamic SQL, unqualified identifiers, trigger side effects, views, policies, and extension internals can add dependencies.

No production data was read. All database calls were SELECT-only. No schema, grants, policies, functions, triggers, or settings were changed.

## Direct relation references found

The 37 function bodies reference these 30 public relations:

| Relation | Source status in development branch |
|---|---|
| `courier_monitoring_events` | Creation source not identified in the reviewed migration candidates; unresolved |
| `courier_operating_zones` | Created by `20261206003428_courier_multi_zone_group_management.sql` |
| `courier_shift_requests` | Created by `20261206040000_courier_shift_requests.sql` |
| `courier_start_assignments` | Created by `20261206001459_courier_registration_codes_weekly_start_location_and_attendance.sql` |
| `courier_start_attendance` | Created by `20261206001459_courier_registration_codes_weekly_start_location_and_attendance.sql` |
| `courier_zone_group_members` | Created by `20261206003428_courier_multi_zone_group_management.sql` |
| `courier_zone_groups` | Created by `20261206003428_courier_multi_zone_group_management.sql` |
| `delivery_company_ledger` | Created by `20261201220000_courier_dispatch_accountability.sql` |
| `delivery_courier_assignments` | Created by `20261201210000_delivery_courier_dispatch.sql` |
| `delivery_finance_ledger` | Created by `20261201270000_delivery_finance_ledger_review.sql` |
| `delivery_handoff_details` | Created by `20261201200000_secure_delivery_handoff_details.sql` |
| `delivery_handoff_proofs` | Creation source not identified in the reviewed migration candidates; unresolved |
| `delivery_request_pickup_locations` | Created by `20261201220000_courier_dispatch_accountability.sql` |
| `delivery_route_details` | Created by `20261202010000_delivery_routes_and_km_pricing.sql` |
| `memberships` | Legacy bootstrap source: `supabase/schema.sql` |
| `offers` | Legacy bootstrap source: `supabase/schema.sql` |
| `organizations` | Legacy bootstrap source: `supabase/schema.sql` |
| `platform_admin_audit_log` | Created by `20261203010000_admin_organization_moderation_and_audit.sql` |
| `platform_courier_leave_requests` | Current live catalog snapshot only; original platform-courier foundation migration is absent from the checked branch |
| `platform_courier_operating_hours` | Current live catalog snapshot only; original platform-courier foundation migration is absent from the checked branch |
| `platform_courier_payout_requests` | Current live catalog snapshot only; original platform-courier foundation migration is absent from the checked branch |
| `platform_courier_presence` | Current live catalog snapshot only; original platform-courier foundation migration is absent from the checked branch |
| `platform_courier_profiles` | Current live catalog snapshot only; original platform-courier foundation migration is absent from the checked branch |
| `platform_courier_response_metrics` | Current live catalog snapshot only; original platform-courier foundation migration is absent from the checked branch |
| `platform_courier_wallet_ledger` | Current live catalog snapshot only; original platform-courier foundation migration is absent from the checked branch |
| `platform_delivery_assignments` | Current live catalog snapshot only; original platform-courier foundation migration is absent from the checked branch |
| `platform_delivery_dispatch_attempts` | Current live catalog snapshot only; original platform-courier foundation migration is absent from the checked branch |
| `platform_delivery_events` | Current live catalog snapshot only; original platform-courier foundation migration is absent from the checked branch |
| `restaurant_external_delivery_dispatch` | Created by `20261202060000_restaurant_external_delivery_dispatch.sql` |
| `service_requests` | Legacy bootstrap source: `supabase/schema.sql` |

The ten platform-courier/platform-delivery relations remain the major baseline blocker: their current live catalog snapshot exists, but the authoritative original creation migration sequence remains absent from all 41 checked repository branches. Two additional dependencies, `courier_monitoring_events` and `delivery_handoff_proofs`, still lack a confirmed CREATE TABLE source in the targeted migration files inspected for this pass. Do not infer their DDL from similarly named audit or handoff migrations.

## Function-to-function dependencies observed

Schema-qualified helper references found in the 37 bodies include:

- `private.courier_point_in_polygon`
- `private.courier_shift_start_time`
- `private.dispatch_ready_restaurant_food_order`
- `private.normalize_maaref_city`
- `private.point_in_courier_polygon`
- `private.queue_maaref_notification`
- `public.admin_check_platform_permission`
- `public.dispatch_next_platform_courier`
- `public.get_my_platform_courier_wallet_summary`
- `public.is_platform_courier_scheduled_now`
- `auth.uid`

The dependency scanner matched the live function names to catalog objects where possible. It is a name-level reference scan and does not prove exact overload resolution for every call. The two polygon helpers are distinct names; do not merge them.

## Trigger and platform-managed dependencies

- `auth.users` is referenced by the signup trigger chain and is supplied by Supabase Auth, not by application SQL in this repository.
- `storage.objects` is referenced by handoff proof validation and requires the local Supabase Storage schema/service environment.
- `extensions.digest` is referenced by handoff confirmation-code hashing.
- The 37-function source-text scan also uses `auth.uid()` for caller identity.
- Live installed extensions observed: `pg_cron 1.6.4`, `pg_net 0.20.4`, `pg_stat_statements 1.11`, `pgcrypto 1.3`, `plpgsql 1.0`, `supabase_vault 0.3.2`, and `uuid-ossp 1.1`. This is an inventory of installed extensions, not proof that every extension is required by these 37 routines. `pgcrypto` is directly implicated by the `extensions.digest` reference; notification delivery and scheduled dispatch may separately depend on `pg_net` and `pg_cron` migrations.

## Migration-source checks performed in this pass

The following candidate files were fetched from `feature/maaref-commercial-platform` and their actual SQL text scanned for CREATE TABLE / ALTER TABLE declarations:

- `20261201210000_delivery_courier_dispatch.sql`
- `20261202010000_delivery_routes_and_km_pricing.sql`
- `20261201200000_secure_delivery_handoff_details.sql`
- `20261201270000_delivery_finance_ledger_review.sql`
- `20261202060000_restaurant_external_delivery_dispatch.sql`
- `20261206003428_courier_multi_zone_group_management.sql`
- `20261206001459_courier_registration_codes_weekly_start_location_and_attendance.sql`
- `20261201220000_courier_dispatch_accountability.sql`
- `20261203010000_admin_organization_moderation_and_audit.sql`
- `20261206040000_courier_shift_requests.sql`
- plus candidate hardening/reporting migrations for courier monitoring, handoff proof, location, zones, and scoring.

The scan confirmed the creation-source mappings in the table above. The reviewed monitoring and handoff-proof hardening candidates did not contain CREATE TABLE declarations for `courier_monitoring_events` or `delivery_handoff_proofs`.

## Decision

**Recovery migration remains blocked.** We have a verified 37/37 function-name match and a useful 30-relation direct-reference inventory, but the dependency closure is not complete or replay-ready.

Before authoring any consolidated recovery migration:
1. Recover authoritative creation SQL for all ten platform-courier relations and the two unresolved supporting relations.
2. Capture every dependent view, sequence, trigger, policy, grant, helper overload, and relevant storage bucket/policy.
3. Confirm extension creation/schema placement for local Supabase compatibility.
4. Resolve function overloads and unqualified references; inspect all transitive trigger functions.
5. Replay in a disposable free/local environment and compare object signatures with the saved live catalog snapshots.
6. Run role-based negative authorization tests before allowing owner-console write operations.

No production changes, paid Supabase branch, manual workflow run, or merge to `main` was performed.
