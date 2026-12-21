# Platform courier schema origin and access audit

Date: 2026-12-21
Branch: `feature/maaref-commercial-platform`
Scope: static repository review only. No SQL was executed and no Supabase project was contacted.

## Findings

### 1. Company-courier tables have a located origin

`20261201210000_delivery_courier_dispatch.sql` creates:
- `public.delivery_courier_presence`
- `public.delivery_courier_assignments`
- `public.delivery_assignment_events`

The migration enables RLS and revokes direct table privileges from `PUBLIC`, `anon`, and `authenticated`. A later migration, `20261204062519_secure_courier_read_access_and_dashboard.sql`, grants authenticated SELECT on the first two tables and installs participant policies:
- presence: own row, or delivery-company owner/admin/manager, or platform admin;
- assignments: assigned courier, or delivery-company owner/admin/manager, or platform admin.

This is a static policy review, not a live proof that role grants, helper functions, or policy behavior are correct.

### 2. Platform/free-courier core table origins remain unresolved

The reviewed migrations reference, but do not create, these tables:
- `public.platform_courier_profiles`
- `public.platform_courier_presence`
- `public.platform_delivery_assignments`
- `public.platform_delivery_dispatch_attempts`
- `public.platform_courier_leave_requests`

Confirmed references include:
- `20261206001459_courier_registration_codes_weekly_start_location_and_attendance.sql` inserts into platform profile and presence tables.
- `20261206004138_platform_dispatch_respects_courier_operating_zones.sql` reads/writes platform assignments and dispatch attempts, and filters against platform leave requests.
- `20261213190000_fix_platform_courier_dispatch_acceptance_sequence.sql` replaces the dispatch function while continuing to depend on the same platform tables.
- `20261206003428_courier_multi_zone_group_management.sql` validates platform group members against `platform_courier_profiles`.

The exact creation migration or bootstrap source for those five tables was not located in the files reviewed. Their RLS state, policies, table grants, sequence grants, and RPC exposure therefore cannot yet be certified. This is a hard dependency blocker for a reliable isolated replay and for connecting owner controls to this data.

### 3. Courier zone-group tables have a clear, restrictive access pattern

`20261206003428_courier_multi_zone_group_management.sql` creates:
- `public.courier_zone_groups`
- `public.courier_operating_zones`
- `public.courier_zone_group_members`

All three have RLS enabled and direct privileges revoked from `anon` and `authenticated`. The migration exposes authenticated RPCs for zone-group management, and each management/list RPC explicitly checks `private.is_platform_admin()` before accessing the data. This is a promising fail-closed pattern, but the underlying helper's effective owner, EXECUTE grants, and live behavior still need the broader privilege audit.

### 4. Company and platform dispatch are separate lanes

The company lane uses `delivery_courier_assignments` and a 45-second courier response window. The independent platform lane uses a separate assignment/attempt model and a later dispatcher implementation. Do not treat one lane's RLS findings as evidence for the other.

## Blocking actions before replay or backend connection

1. Locate the authoritative creation source for the five platform-courier tables above, including any non-migration bootstrap SQL.
2. Review each table's RLS enabled/forced state, policies, grants, sequences, and every SECURITY DEFINER function that reads or writes it.
3. Trace the exact dependencies of platform leave requests and dispatch attempts, then reconcile the migration ordering.
4. Only after the schema origin is proven, continue the complete privilege audit and prepare a disposable local baseline. Do not replay against production.

## Evidence reviewed

- `20261201210000_delivery_courier_dispatch.sql`
- `20261204062519_secure_courier_read_access_and_dashboard.sql`
- `20261206001459_courier_registration_codes_weekly_start_location_and_attendance.sql`
- `20261206003428_courier_multi_zone_group_management.sql`
- `20261206004138_platform_dispatch_respects_courier_operating_zones.sql`
- `20261213190000_fix_platform_courier_dispatch_acceptance_sequence.sql`
- `20261201240000_courier_leave_wallet_incentives.sql`
- `20261201250000_courier_hours_compensation_settlement.sql`
- `20261201220000_courier_dispatch_accountability.sql`

No migrations were changed. No database was modified. No workflow was manually started.
