-- RPC foundation for recurring bus schedules.
-- Additive only: does not alter the existing ad-hoc bus booking RPCs.
-- A line remains pending until an administrator activates it through a later reviewed RPC.

create or replace function public.bus_commute_driver_create_line(
  p_line_name text,
  p_outbound_route_id uuid,
  p_return_route_id uuid,
  p_weekdays smallint[],
  p_starts_on date,
  p_ends_on date,
  p_outbound_departure time,
  p_return_departure time
)
returns uuid
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_uid uuid := (select auth.uid());
  v_driver public.bus_driver_profiles;
  v_outbound public.bus_routes;
  v_return public.bus_routes;
  v_line_id uuid;
begin
  if v_uid is null then
    raise exception 'سجل الدخول أولاً';
  end if;
  if nullif(btrim(coalesce(p_line_name,'')),'') is null
     or char_length(btrim(p_line_name)) > 120 then
    raise exception 'اكتب اسمًا صحيحًا لخط النقل';
  end if;
  if p_outbound_route_id is null or p_return_route_id is null
     or p_outbound_route_id = p_return_route_id then
    raise exception 'حدد خط الذهاب وخط العودة';
  end if;
  if p_weekdays is null or cardinality(p_weekdays) not between 1 and 7
     or not (p_weekdays <@ array[0,1,2,3,4,5,6]::smallint[]) then
    raise exception 'حدد أيام التشغيل بشكل صحيح';
  end if;
  if p_starts_on is null or (p_ends_on is not null and p_ends_on < p_starts_on)
     or p_outbound_departure is null or p_return_departure is null then
    raise exception 'راجع تاريخ بداية ونهاية التشغيل ومواعيد الذهاب والعودة';
  end if;

  select * into v_driver
  from public.bus_driver_profiles
  where user_id = v_uid
  for share;

  if not found or v_driver.approval_status <> 'approved' or not v_driver.is_active then
    raise exception 'يجب اعتماد حساب سائق الباص وتفعيله أولاً';
  end if;

  select * into v_outbound
  from public.bus_routes
  where id = p_outbound_route_id and is_active
  for share;
  if not found or v_outbound.direction <> 'outbound' then
    raise exception 'خط الذهاب غير موجود أو غير معتمد كخط ذهاب';
  end if;

  select * into v_return
  from public.bus_routes
  where id = p_return_route_id and is_active
  for share;
  if not found or v_return.direction <> 'return' then
    raise exception 'خط العودة غير موجود أو غير معتمد كخط عودة';
  end if;

  if v_outbound.paired_route_id is distinct from v_return.id
     or v_return.paired_route_id is distinct from v_outbound.id then
    raise exception 'خطا الذهاب والعودة غير مرتبطين كمسار واحد';
  end if;
  if v_outbound.service_area <> v_driver.service_area
     or v_return.service_area <> v_driver.service_area then
    raise exception 'خط السير خارج منطقة تشغيل السائق';
  end if;

  insert into public.bus_commute_lines(
    owner_user_id, driver_id, line_name, outbound_route_id, return_route_id,
    weekdays, starts_on, ends_on, status
  )
  values (
    v_uid, v_uid, btrim(p_line_name), v_outbound.id, v_return.id,
    (select array_agg(distinct d order by d) from unnest(p_weekdays) d),
    p_starts_on, p_ends_on, 'pending'
  )
  returning id into v_line_id;

  insert into public.bus_commute_direction_schedules(
    commute_line_id, direction, route_id, departure_time
  )
  values
    (v_line_id, 'outbound', v_outbound.id, p_outbound_departure),
    (v_line_id, 'return', v_return.id, p_return_departure);

  return v_line_id;
end;
$function$;

revoke all on function public.bus_commute_driver_create_line(
  text, uuid, uuid, smallint[], date, date, time, time
) from public, anon;
grant execute on function public.bus_commute_driver_create_line(
  text, uuid, uuid, smallint[], date, date, time, time
) to authenticated;

create or replace function public.bus_commute_ensure_occurrences(
  p_from_date date default current_date,
  p_days_ahead integer default 30
)
returns integer
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_uid uuid := (select auth.uid());
  v_inserted integer := 0;
begin
  if v_uid is null then
    raise exception 'سجل الدخول أولاً';
  end if;
  if p_from_date is null or p_days_ahead not between 1 and 90 then
    raise exception 'نطاق إنشاء الرحلات يجب أن يكون من يوم إلى 90 يومًا';
  end if;

  with eligible as (
    select
      s.id as schedule_id,
      l.id as line_id,
      l.driver_id,
      s.route_id,
      dates.service_day::date as service_date,
      (dates.service_day::date + s.departure_time) at time zone 'Africa/Cairo' as departure_at
    from public.bus_commute_direction_schedules s
    join public.bus_commute_lines l on l.id = s.commute_line_id
    cross join generate_series(p_from_date, p_from_date + p_days_ahead - 1, interval '1 day') as dates(service_day)
    where l.driver_id = v_uid
      and l.status = 'active'
      and s.is_enabled
      and extract(dow from dates.service_day)::smallint = any(l.weekdays)
      and dates.service_day::date >= l.starts_on
      and (l.ends_on is null or dates.service_day::date <= l.ends_on)
      and exists (
        select 1 from public.bus_driver_profiles p
        where p.user_id = l.driver_id
          and p.approval_status = 'approved'
          and p.is_active
      )
  ),
  inserted as (
    insert into public.bus_commute_occurrences(
      direction_schedule_id, commute_line_id, service_date,
      driver_id, route_id, departure_at, status
    )
    select schedule_id, line_id, service_date, driver_id, route_id, departure_at, 'scheduled'
    from eligible
    on conflict (direction_schedule_id, service_date) do nothing
    returning 1
  )
  select count(*) into v_inserted from inserted;

  return v_inserted;
end;
$function$;

revoke all on function public.bus_commute_ensure_occurrences(date, integer) from public, anon;
grant execute on function public.bus_commute_ensure_occurrences(date, integer) to authenticated;

comment on function public.bus_commute_driver_create_line(text, uuid, uuid, smallint[], date, date, time, time) is
  'Creates a pending recurring employee commute line with independent outbound and return times; driver must be approved and routes must be paired.';
comment on function public.bus_commute_ensure_occurrences(date, integer) is
  'Idempotently creates up to 90 days of daily occurrences for the authenticated driver active recurring lines; uses Africa/Cairo local time.';
