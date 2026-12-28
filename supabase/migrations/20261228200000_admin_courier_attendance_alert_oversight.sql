-- Platform-admin oversight for supervisor attendance alerts. Read-only; supervisors retain acknowledgement ownership.
create or replace function public.admin_list_courier_supervisor_attendance_alerts(
  p_work_date date default null,
  p_acknowledged boolean default null,
  p_limit integer default 200
)
returns table(
  alert_id uuid,
  group_id uuid,
  group_name text,
  courier_user_id uuid,
  courier_display_name text,
  supervisor_user_id uuid,
  supervisor_display_name text,
  work_date date,
  alert_type text,
  created_at timestamptz,
  acknowledged_at timestamptz,
  acknowledged_by uuid
)
language plpgsql
stable
security definer
set search_path=''
as $$
begin
  if auth.uid() is null or not private.is_platform_admin() then
    raise exception 'صلاحية إدارة المنصة مطلوبة' using errcode='42501';
  end if;
  if p_limit is null or p_limit not between 1 and 500 then
    raise exception 'حد النتائج يجب أن يكون بين 1 و500' using errcode='22023';
  end if;

  return query
  select l.id,l.group_id,g.name,l.courier_user_id,
    coalesce(nullif(trim(c.raw_user_meta_data->>'display_name'),''),nullif(trim(c.raw_user_meta_data->>'full_name'),''),nullif(trim(c.raw_user_meta_data->>'name'),''),'مندوب '||right(l.courier_user_id::text,6)),
    l.supervisor_user_id,
    coalesce(nullif(trim(s.raw_user_meta_data->>'display_name'),''),nullif(trim(s.raw_user_meta_data->>'full_name'),''),nullif(trim(s.raw_user_meta_data->>'name'),''),'مشرف '||right(l.supervisor_user_id::text,6)),
    l.work_date,l.alert_type,l.created_at,l.acknowledged_at,l.acknowledged_by
  from public.courier_supervisor_attendance_alert_log l
  join public.courier_zone_groups g on g.id=l.group_id
  left join auth.users c on c.id=l.courier_user_id
  left join auth.users s on s.id=l.supervisor_user_id
  where (p_work_date is null or l.work_date=p_work_date)
    and (p_acknowledged is null or (l.acknowledged_at is not null)=p_acknowledged)
  order by l.work_date desc,l.created_at desc,l.id
  limit p_limit;
end;
$$;

revoke all on function public.admin_list_courier_supervisor_attendance_alerts(date,boolean,integer) from public,anon;
grant execute on function public.admin_list_courier_supervisor_attendance_alerts(date,boolean,integer) to authenticated;
comment on function public.admin_list_courier_supervisor_attendance_alerts(date,boolean,integer) is
  'Platform-admin-only read view of all courier supervisor attendance alerts; supervisors alone acknowledge their own alerts.';
notify pgrst,'reload schema';
