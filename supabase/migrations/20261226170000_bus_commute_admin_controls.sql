-- Admin review and lifecycle controls for recurring employee commute lines.
-- Uses the platform's existing transport.read / transport.manage permission checks.
-- No direct table writes are granted to browser clients.

create or replace function public.bus_commute_admin_list_lines()
returns table (
  id uuid,
  line_name text,
  driver_id uuid,
  driver_name text,
  driver_phone text,
  vehicle_type text,
  plate_number text,
  vehicle_seats integer,
  service_area text,
  outbound_route text,
  return_route text,
  weekdays smallint[],
  starts_on date,
  ends_on date,
  status text,
  created_at timestamptz,
  schedules jsonb
)
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if not coalesce(public.admin_check_platform_permission('transport.read'), false) then
    raise exception 'لا تملك صلاحية عرض خطوط النقل المتكرر' using errcode='42501';
  end if;

  return query
  select
    l.id,
    l.line_name,
    l.driver_id,
    coalesce(nullif(btrim(d.full_name),''),'سائق بدون اسم'),
    d.phone,
    d.vehicle_type,
    d.plate_number,
    d.vehicle_seats,
    d.service_area,
    ro.route_label,
    rr.route_label,
    l.weekdays,
    l.starts_on,
    l.ends_on,
    l.status,
    l.created_at,
    coalesce((
      select jsonb_agg(
        jsonb_build_object(
          'direction', s.direction,
          'departure_time', s.departure_time,
          'route_label', r.route_label,
          'is_enabled', s.is_enabled
        ) order by case when s.direction='outbound' then 0 else 1 end
      )
      from public.bus_commute_direction_schedules s
      join public.bus_routes r on r.id=s.route_id
      where s.commute_line_id=l.id
    ), '[]'::jsonb)
  from public.bus_commute_lines l
  join public.bus_driver_profiles d on d.user_id=l.driver_id
  join public.bus_routes ro on ro.id=l.outbound_route_id
  join public.bus_routes rr on rr.id=l.return_route_id
  order by
    case l.status when 'pending' then 0 when 'active' then 1 when 'paused' then 2 else 3 end,
    l.created_at desc;
end;
$function$;

create or replace function public.bus_commute_admin_set_line_status(
  p_line_id uuid,
  p_status text
)
returns text
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_line public.bus_commute_lines;
  v_driver public.bus_driver_profiles;
  v_outbound public.bus_routes;
  v_return public.bus_routes;
  v_schedule_count integer;
begin
  if not coalesce(public.admin_check_platform_permission('transport.manage'), false) then
    raise exception 'لا تملك صلاحية إدارة خطوط النقل المتكرر' using errcode='42501';
  end if;
  if p_line_id is null or p_status not in ('active','paused','cancelled') then
    raise exception 'حالة الخط المطلوبة غير صحيحة';
  end if;

  select * into v_line
  from public.bus_commute_lines
  where id=p_line_id
  for update;
  if not found then
    raise exception 'خط النقل غير موجود';
  end if;
  if v_line.status in ('completed','cancelled') then
    raise exception 'لا يمكن تغيير حالة خط مكتمل أو ملغي';
  end if;

  if p_status='active' then
    select * into v_driver
    from public.bus_driver_profiles
    where user_id=v_line.driver_id
    for share;
    if not found or v_driver.approval_status <> 'approved' or not v_driver.is_active
       or coalesce(v_driver.vehicle_seats,0) < 1 then
      raise exception 'لا يمكن اعتماد الخط قبل اعتماد السائق وتفعيل حسابه وتسجيل سعة المركبة';
    end if;

    select * into v_outbound from public.bus_routes
    where id=v_line.outbound_route_id and is_active and direction='outbound'
    for share;
    if not found then raise exception 'خط الذهاب غير نشط أو غير صالح'; end if;

    select * into v_return from public.bus_routes
    where id=v_line.return_route_id and is_active and direction='return'
    for share;
    if not found then raise exception 'خط العودة غير نشط أو غير صالح'; end if;

    if v_outbound.paired_route_id is distinct from v_return.id
       or v_return.paired_route_id is distinct from v_outbound.id
       or v_outbound.service_area <> v_driver.service_area
       or v_return.service_area <> v_driver.service_area then
      raise exception 'تحقق من ارتباط خطي الذهاب والعودة ومنطقة تشغيل السائق';
    end if;

    select count(*)::integer into v_schedule_count
    from public.bus_commute_direction_schedules s
    where s.commute_line_id=v_line.id
      and s.is_enabled
      and ((s.direction='outbound' and s.route_id=v_line.outbound_route_id)
        or (s.direction='return' and s.route_id=v_line.return_route_id));
    if v_schedule_count <> 2 then
      raise exception 'يجب وجود موعد ذهاب وموعد عودة نشطين قبل الاعتماد';
    end if;
    if v_line.starts_on < current_date then
      raise exception 'تاريخ بداية الخط في الماضي؛ راجع بيانات الخط قبل الاعتماد';
    end if;
  end if;

  update public.bus_commute_lines
  set status=p_status, updated_at=now()
  where id=v_line.id;

  return p_status;
end;
$function$;

revoke all on function public.bus_commute_admin_list_lines() from public, anon;
revoke all on function public.bus_commute_admin_set_line_status(uuid,text) from public, anon;
grant execute on function public.bus_commute_admin_list_lines() to authenticated;
grant execute on function public.bus_commute_admin_set_line_status(uuid,text) to authenticated;

comment on function public.bus_commute_admin_list_lines() is
  'Lists recurring employee transport lines for administrators with transport.read permission.';
comment on function public.bus_commute_admin_set_line_status(uuid,text) is
  'Approves, pauses, or cancels a recurring employee transport line after permission and readiness checks.';
