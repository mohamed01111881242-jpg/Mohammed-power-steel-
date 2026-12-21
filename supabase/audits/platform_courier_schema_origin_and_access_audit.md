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


## Additional evidence recovered from the existing live-catalog inventory

The repository already contains two read-only catalog snapshots captured on 2026-12-20:
- `docs/courier-schema-recovery-inventory.md`
- `docs/courier-schema-catalog-details.md`

These confirm ten live platform relations:
1. `platform_courier_profiles`
2. `platform_courier_presence`
3. `platform_courier_response_metrics`
4. `platform_courier_operating_hours`
5. `platform_courier_leave_requests`
6. `platform_courier_wallet_ledger`
7. `platform_courier_payout_requests`
8. `platform_delivery_assignments`
9. `platform_delivery_dispatch_attempts`
10. `platform_delivery_events`

The catalog snapshot records columns, defaults, key constraints, status checks, and selected indexes for these relations. It is useful evidence for recovery, but it is explicitly not complete executable DDL: it does not supply every exact constraint/index definition, every policy/grant, or all trigger/RPC dependencies. The recovery inventory also identifies dependencies on `courier_monitoring_events`, `platform_admin_audit_log`, `admin_courier_location_history`, zone tables, attendance tables, and private helper functions.

### Security hardening located in repository migrations

Static source review found the following hardening for platform self-service reads:
- `20261213114210_secure_platform_courier_profile_self_read_invoker.sql`: self-only SELECT policies for profile and presence; revokes broad table privileges; grants only selected safe columns; changes the profile read RPC to SECURITY INVOKER with an empty search_path. Latitude/longitude and administrative review fields are not included in the granted presence/profile column lists.
- `20261213114800_make_my_platform_courier_hours_invoker.sql`: self-only SELECT policy, limited column SELECT grant, and SECURITY INVOKER hours RPC.
- `20261213115800_make_my_platform_courier_payouts_invoker.sql`: self-only SELECT policy, limited column SELECT grant, and SECURITY INVOKER payout RPC.
- `20261213120000_make_my_platform_courier_wallet_entries_invoker.sql`: self-only SELECT policy, limited column SELECT grant, and SECURITY INVOKER wallet RPC.
- `20261213150623_move_courier_admin_read_rpcs_to_private.sql`: moves privileged courier admin read implementations into `private`, with public SECURITY INVOKER wrappers. The private implementations must still be checked for effective grants and permission helper behavior.

These are source-level findings only. The complete policy/grant set is not yet reconstructed for all ten relations, especially the three platform dispatch relations and response/leave tables. The two catalog notes also contain a count inconsistency: one section says six platform-courier relations had RLS output, while another lists seven self-read policy observations. Reconcile against a fresh complete catalog export before calling this audit complete.

## Isolated workflow evidence

- Run `50676636243` (2026-12-20) did start a disposable local Supabase stack and apply the documented legacy bootstrap, but repository migration replay failed. The reseller assertions were skipped. This is an actual failed replay, not a security-test pass.
- Run `50728142594` failed at the fail-closed preflight; Supabase CLI installation, local stack startup, replay, and assertions were skipped.
- After adding the platform-table source guard, run `50729099828` failed at the preflight step as intended; the local stack and all database steps were skipped. The workflow failure is a blocker signal, not a database test result.
- Run `50728861138` succeeded, but it is the commercial support preview deployment only. It does not replay migrations or validate RLS.

The current preflight now scans the bootstrap and all migration SQL for authoritative `CREATE TABLE public.<name>` declarations for the ten catalog-confirmed platform relations. It does not count references, ALTER statements, policies, or RPCs as creation. It exits non-zero if any source is absent. The change is on this feature branch in commit `fbe0d38017eeaed07d823959fa0409df9b02d342`.

## Revised recovery decision

Do not create a synthetic executable bootstrap from the catalog notes alone. The source history for the ten relations and their dependent trigger/RPC objects remains incomplete, and the preflight currently blocks replay. The next admissible work is to recover a complete, ordered, read-only catalog export (definitions, constraints, indexes, RLS policies, grants, triggers, function bodies and dependencies) and reconcile it against repository history. Only then prepare a separately reviewed local-only recovery bootstrap and isolated role tests.

No production Supabase object, data, grant, policy, RPC, or migration was changed by this follow-up. No workflow was manually dispatched or rerun.
