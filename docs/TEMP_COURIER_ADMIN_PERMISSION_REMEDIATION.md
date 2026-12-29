# Temporary Courier Admin RPC Permission Remediation

Status: **prepared for isolated migration review; not applied to production**.

## Why this is required

The current definitions of these three public RPCs use a fixed JWT email comparison:

- `admin_list_temp_courier_bookings()`
- `admin_list_temp_courier_incidents()`
- `admin_resolve_temp_courier_incident(uuid,text,text)`

This bypasses the platform's existing staff permission model. The database already has `private.has_platform_permission(text)`, and the allowed staff permissions already include `couriers.read`, `couriers.manage`, `safety.read`, `safety.manage`, and `finance.manage`.

The current `platform_admin_staff` table has zero active staff rows, so no existing staff access is being relied on by this fix.

## Proposed authorization contract

| Operation | Required permission |
|---|---|
| List temporary courier bookings | `couriers.read` |
| List non-safety courier incidents | `couriers.read` |
| List safety incidents | `safety.read` |
| Resolve non-safety courier incident | `couriers.manage` |
| Resolve safety incident | `safety.manage` |
| Change a pending/disputed settlement as part of resolution | additionally `finance.manage` |

Platform owners continue to pass through `private.has_platform_permission`. An active staff member must hold the exact permission. `support.read` alone does not grant courier or safety data access.

## SQL guard changes to apply in the next generated migration

Use `CREATE OR REPLACE FUNCTION` and preserve the existing return signatures, booking query body, notification behavior, `SECURITY DEFINER`, empty `search_path`, and existing EXECUTE grants. The live `private.has_platform_permission(text)` helper returns true for a platform owner or an active `platform_admin_staff` row containing the exact permission; it does not read user-editable `user_metadata`. Current RPC ACLs deny `anon` and `PUBLIC` and allow `authenticated`/`service_role`.

### 1. `admin_list_temp_courier_bookings()`

Replace the fixed-email check with:

```sql
if auth.uid() is null
   or not private.has_platform_permission('couriers.read') then
  raise exception 'غير مصرح: صلاحية قراءة إدارة المندوب مطلوبة'
    using errcode='42501';
end if;
```

### 2. `admin_list_temp_courier_incidents()`

Replace the fixed-email check with a permission check, and scope the returned incident rows so a courier reader does not automatically receive safety details. The live `incident_type` CHECK constraint explicitly allows `late`, `no_show`, `payment`, `safety`, `work_scope`, `damage`, and `other`; use this verified `safety` value rather than inventing a new category:

```sql
if auth.uid() is null
   or not (
     private.has_platform_permission('couriers.read')
     or private.has_platform_permission('safety.read')
   ) then
  raise exception 'غير مصرح: صلاحية قراءة البلاغات مطلوبة'
    using errcode='42501';
end if;
```

In the query's WHERE clause, retain the existing open/under-review filter and add:

```sql
and (
  (i.incident_type='safety'
    and private.has_platform_permission('safety.read'))
  or
  (i.incident_type<>'safety'
    and private.has_platform_permission('couriers.read'))
)
```

### 3. `admin_resolve_temp_courier_incident(p_incident_id,p_decision,p_resolution_note)`

Remove the fixed-email check. Keep the authenticated-user check before loading the incident. After the existing `SELECT ... FOR UPDATE` and not-found/status validation, enforce the domain-specific permission:

```sql
if i.incident_type='safety' then
  if not private.has_platform_permission('safety.manage') then
    raise exception 'غير مصرح: صلاحية إدارة بلاغات السلامة مطلوبة'
      using errcode='42501';
  end if;
else
  if not private.has_platform_permission('couriers.manage') then
    raise exception 'غير مصرح: صلاحية إدارة المندوب مطلوبة'
      using errcode='42501';
  end if;
end if;
```

Before any settlement update, lock the exact settlement rows that the existing decision would change (ordered by `id` to keep lock order stable), then require finance permission only when such a row exists. This avoids a check-then-update race:

```sql
perform 1
from public.maaref_temp_courier_settlements s
where s.booking_id=i.booking_id
  and (
    (p_decision='cancel' and s.status in ('pending','disputed'))
    or
    (p_decision in ('resume','reject','complete') and s.status='disputed')
  )
order by s.id
for update;

if exists (
  select 1 from public.maaref_temp_courier_settlements s
  where s.booking_id=i.booking_id
    and (
      (p_decision='cancel' and s.status in ('pending','disputed'))
      or
      (p_decision in ('resume','reject','complete') and s.status='disputed')
    )
) and not private.has_platform_permission('finance.manage') then
  raise exception 'يلزم تفويض مالي مستقل لتغيير حالة التسوية'
    using errcode='42501';
end if;
```

Keep all existing decision validation, row locks, attendance prerequisite for `complete`, event insertion, notifications, and settlement state transitions unchanged.

## Required isolated verification before merge

1. Platform owner can list bookings, list incidents, and resolve according to existing decision rules.
2. Staff with `couriers.read` can list bookings and non-safety incidents, but cannot list safety incidents or resolve.
3. Staff with `safety.read` can list safety incidents only.
4. Staff with `couriers.manage` can resolve non-safety incidents only when no pending/disputed settlement is changed.
5. Staff with `couriers.manage` plus `finance.manage` can resolve non-safety incidents that change settlement state.
6. Staff with `safety.manage` plus `finance.manage` can resolve safety incidents that change settlement state.
7. Staff with no relevant permission and anonymous users are denied.
8. Existing booking, incident, settlement, event, and notification behavior remains unchanged for authorized owners.

Also verify the three functions remain `SECURITY DEFINER`, retain `SET search_path TO ''`, and are not executable by `anon` or `PUBLIC`.

## Current boundary

This document is a reviewed implementation contract, not an applied migration. The repository workspace in this session does not have the Supabase CLI available to generate the migration through `supabase migration new`, and no disposable database branch has been created because branch compute may incur charges under the project's zero-budget constraint. Do not paste this SQL into production. Generate the migration through the CLI in the repository, apply it only to a disposable/local database, run the role matrix above, then request approval before production deployment.

## Additional live-schema verification (2026-12-29)

- `private.has_platform_permission(text)` is `STABLE SECURITY DEFINER`, sets an empty search path, and returns true only for `private.is_platform_admin()` or an active staff row with the exact permission string in `platform_admin_staff.permissions`.
- The live incident-type CHECK constraint confirms the seven allowed values: `late`, `no_show`, `payment`, `safety`, `work_scope`, `damage`, `other`. The safety filter in this contract is therefore grounded in the database constraint.
- All three RPCs currently deny `anon` (and have no PUBLIC grant), while `authenticated` and `service_role` have EXECUTE. Keep those grants unchanged; the function body remains the authorization boundary for authenticated staff.
- The live incident and settlement tables contain no rows at the time of this read-only check; tests must seed isolated fixtures rather than treating an empty production table as coverage.
- The current production `platform_admin_staff` table has no permission values to infer from existing staff assignments. Validate the exact permission strings against the canonical staff-permission allowlist/migration before deploying; the names in this contract were confirmed from the current platform permission model and existing admin UI.
