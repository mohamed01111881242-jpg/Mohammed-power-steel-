-- Recover recurring group commute request state when a driver rejects or an offer expires.
-- This is additive and does not modify the legacy one-off bus booking flow.

create or replace function public.bus_commute_refresh_request_allocation_status(
  p_commute_request_id uuid
)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if p_commute_request_id is null then
    return;
  end if;

  update public.bus_commute_requests r
  set status = case
    when not exists (
      select 1
      from public.bus_commute_passengers p
      where p.commute_request_id = r.id
        and not exists (
          select 1
          from public.bus_commute_allocation_passengers ap
          join public.bus_commute_allocations a
            on a.id = ap.allocation_id
           and a.occurrence_id = ap.occurrence_id
          where ap.passenger_id = p.id
            and a.status in ('offered', 'accepted')
            and (a.status = 'accepted' or a.expires_at > now())
        )
    ) then 'allocated'
    when exists (
      select 1
      from public.bus_commute_passengers p
      join public.bus_commute_allocation_passengers ap
        on ap.passenger_id = p.id
      join public.bus_commute_allocations a
        on a.id = ap.allocation_id
       and a.occurrence_id = ap.occurrence_id
      where p.commute_request_id = r.id
        and a.status in ('offered', 'accepted')
        and (a.status = 'accepted' or a.expires_at > now())
    ) then 'partially_allocated'
    else 'submitted'
  end,
  updated_at = now()
  where r.id = p_commute_request_id;

  update public.bus_commute_occurrences o
  set status = 'scheduled',
      updated_at = now()
  where o.status = 'offered'
    and exists (
      select 1
      from public.bus_commute_allocations a
      where a.occurrence_id = o.id
        and a.commute_request_id = p_commute_request_id
    )
    and not exists (
      select 1
      from public.bus_commute_allocations a
      where a.occurrence_id = o.id
        and (a.status = 'accepted'
          or (a.status = 'offered' and a.expires_at > now()))
    );
end;
$function$;

revoke all on function public.bus_commute_refresh_request_allocation_status(uuid)
  from public, anon, authenticated;

create or replace function public.bus_commute_driver_respond_allocation(
  p_allocation_id uuid,
  p_accept boolean
)
returns text
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_uid uuid := (select auth.uid());
  v_driver public.bus_driver_profiles;
  v_allocation public.bus_commute_allocations;
  v_assigned_seats integer := 0;
  v_requested_seats integer := 0;
begin
  if v_uid is null then
    raise exception 'سجل الدخول أولاً' using errcode = '42501';
  end if;
  if p_allocation_id is null or p_accept is null then
    raise exception 'بيانات الرد على التخصيص غير مكتملة';
  end if;

  select p.* into v_driver
  from public.bus_driver_profiles p
  where p.user_id = v_uid
  for update;

  if not found or v_driver.approval_status <> 'approved' or not v_driver.is_active then
    raise exception 'حساب سائق الباص غير معتمد أو غير نشط' using errcode = '42501';
  end if;
  if coalesce(v_driver.vehicle_seats, 0) < 1 then
    raise exception 'سعة المركبة غير مسجلة بشكل صحيح';
  end if;

  select a.* into v_allocation
  from public.bus_commute_allocations a
  where a.id = p_allocation_id
    and a.driver_id = v_uid
  for update;

  if not found then
    raise exception 'التخصيص غير موجود لهذا السائق' using errcode = '42501';
  end if;
  if v_allocation.status <> 'offered' then
    raise exception 'تم الرد على هذا التخصيص من قبل';
  end if;

  if not exists (
    select 1 from public.bus_commute_occurrences o
    where o.id = v_allocation.occurrence_id
      and o.driver_id = v_uid
      and o.status not in ('cancelled', 'driver_absent', 'completed')
  ) then
    raise exception 'الرحلة لم تعد متاحة لهذا السائق';
  end if;

  if v_allocation.expires_at <= now() then
    update public.bus_commute_allocations
    set status = 'expired', responded_at = now(), updated_at = now()
    where id = v_allocation.id;
    perform public.bus_commute_refresh_request_allocation_status(v_allocation.commute_request_id);
    return 'expired';
  end if;

  if not p_accept then
    update public.bus_commute_allocations
    set status = 'rejected', responded_at = now(), updated_at = now()
    where id = v_allocation.id;
    perform public.bus_commute_refresh_request_allocation_status(v_allocation.commute_request_id);
    return 'rejected';
  end if;

  select count(*)::integer into v_requested_seats
  from public.bus_commute_allocation_passengers ap
  where ap.allocation_id = v_allocation.id
    and ap.occurrence_id = v_allocation.occurrence_id;

  if v_requested_seats < 1 then
    raise exception 'لا يوجد ركاب مرتبطون بهذا التخصيص';
  end if;

  select count(*)::integer into v_assigned_seats
  from public.bus_commute_allocation_passengers ap
  join public.bus_commute_allocations a
    on a.id = ap.allocation_id
   and a.occurrence_id = ap.occurrence_id
  where ap.occurrence_id = v_allocation.occurrence_id
    and a.driver_id = v_uid
    and (
      a.status = 'accepted'
      or (a.status = 'offered' and a.expires_at > now() and a.id <> v_allocation.id)
    );

  if v_assigned_seats + v_requested_seats > v_driver.vehicle_seats then
    raise exception 'عدد الركاب يتجاوز سعة المركبة؛ المتاح حالياً % مقعداً',
      greatest(v_driver.vehicle_seats - v_assigned_seats, 0);
  end if;

  update public.bus_commute_allocations
  set status = 'accepted', responded_at = now(), updated_at = now()
  where id = v_allocation.id;

  update public.bus_commute_occurrences
  set status = 'confirmed', updated_at = now()
  where id = v_allocation.occurrence_id
    and status in ('scheduled', 'offered');

  perform public.bus_commute_refresh_request_allocation_status(v_allocation.commute_request_id);
  return 'accepted';
end;
$function$;

revoke all on function public.bus_commute_driver_respond_allocation(uuid, boolean)
  from public, anon;
grant execute on function public.bus_commute_driver_respond_allocation(uuid, boolean)
  to authenticated;

comment on function public.bus_commute_driver_respond_allocation(uuid, boolean) is
  'Driver responds to a recurring commute allocation; capacity is serialized per vehicle and request/occurrence states are recalculated after every response.';
