-- Supervisor read access is deliberately limited to groups explicitly assigned by platform administration.
-- No direct table grants are added; supervisors receive a scoped, read-only RPC.
create or replace function public.supervisor_list_my_courier_group_attendance(
  p_work_date date default ((now() at time zone 'Africa/Cairo')::date)
)
returns table(
  group_id uuid,
  group_name text,
  member_user_id uuid,
  member_display_name text,
  shift_start_place_label text,
  shift_start_latitude double precision,
  shift_start_longitude double precision,
  shift_start_radius_m integer,
  shift_start_time time,
  assignment_active boolean,
  assignment_active_until date,
  checked_in_at timestamptz,
  attendance_status text,
  distance_m double precision
)
language plpgsql
stable
security definer
set search_path=''
as $$
declare
  v_date date := coalesce(p_work_date,(now() at time zone 'Africa/Cairo')::date);
begin
  if auth.uid() is null then
    raise exception 'يجب تسجيل الدخول' using errcode='42501';
  end if;

  return query
  select
    g.id,
    g.name,
    m.user_id,
    coalesce(nullif(trim(u.raw_user_meta_data->>'display_name'),''),nullif(trim(u.raw_user_meta_data->>'full_name'),''),nullif(trim(u.raw_user_meta_data->>'name'),''),'مندوب '||right(m.user_id::text,6)),
    g.shift_start_place_label,
    g.shift_start_latitude,
    g.shift_start_longitude,
    g.shift_start_radius_m,
    g.shift_start_time,
    coalesce(a.is_active and v_date between a.active_from and a.active_until,false),
    a.active_until,
    atn.checked_in_at,
    atn.status,
    atn.distance_m
  from public.courier_zone_groups g
  join public.courier_zone_group_members m on m.group_id=g.id
  left join auth.users u on u.id=m.user_id
  left join public.courier_start_assignments a
    on a.user_id=m.user_id
   and a.courier_source=g.courier_source
   and a.organization_id is not distinct from g.organization_id
   and v_date between a.active_from and a.active_until
  left join public.courier_start_attendance atn
    on atn.assignment_id=a.id and atn.user_id=m.user_id and atn.work_date=v_date
  where g.is_active and g.supervisor_user_id=auth.uid()
  order by g.name,m.created_at,m.user_id;
end;
$$;

revoke all on function public.supervisor_list_my_courier_group_attendance(date) from public,anon;
grant execute on function public.supervisor_list_my_courier_group_attendance(date) to authenticated;
comment on function public.supervisor_list_my_courier_group_attendance(date) is
  'Read-only roster and attendance for groups where auth.uid() is the admin-assigned supervisor. No group mutation privileges.';
notify pgrst,'reload schema';
