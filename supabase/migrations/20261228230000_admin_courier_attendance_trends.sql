-- Read-only date-range data for admin courier attendance trends and group comparisons.
create index if not exists courier_supervisor_attendance_alert_work_date_idx
  on public.courier_supervisor_attendance_alert_log(work_date desc,group_id,supervisor_user_id);

create or replace function public.admin_list_courier_supervisor_attendance_trends(
  p_from_date date default (current_date - 13),
  p_to_date date default current_date,
  p_acknowledged boolean default null,
  p_limit integer default 5000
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
  admin_escalated_at timestamptz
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
  if p_from_date is null or p_to_date is null or p_from_date>p_to_date
     or p_to_date-p_from_date>89 then
    raise exception 'الفترة المطلوبة يجب أن تكون بين يوم واحد و90 يومًا' using errcode='22023';
  end if;
  if p_limit is null or p_limit not between 1 and 5000 then
    raise exception 'حد النتائج يجب أن يكون بين 1 و5000' using errcode='22023';
  end if;

  return query
  select l.id,l.group_id,g.name,l.courier_user_id,
    coalesce(nullif(trim(c.raw_user_meta_data->>'display_name'),''),nullif(trim(c.raw_user_meta_data->>'full_name'),''),nullif(trim(c.raw_user_meta_data->>'name'),''),'مندوب '||right(l.courier_user_id::text,6)),
    l.supervisor_user_id,
    coalesce(nullif(trim(s.raw_user_meta_data->>'display_name'),''),nullif(trim(s.raw_user_meta_data->>'full_name'),''),nullif(trim(s.raw_user_meta_data->>'name'),''),'مشرف '||right(l.supervisor_user_id::text,6)),
    l.work_date,l.alert_type,l.created_at,l.acknowledged_at,l.admin_escalated_at
  from public.courier_supervisor_attendance_alert_log l
  join public.courier_zone_groups g on g.id=l.group_id
  left join auth.users c on c.id=l.courier_user_id
  left join auth.users s on s.id=l.supervisor_user_id
  where l.work_date between p_from_date and p_to_date
    and (p_acknowledged is null or (l.acknowledged_at is not null)=p_acknowledged)
  order by l.work_date,l.created_at,l.id
  limit p_limit;
end;
$$;

revoke all on function public.admin_list_courier_supervisor_attendance_trends(date,date,boolean,integer) from public,anon;
grant execute on function public.admin_list_courier_supervisor_attendance_trends(date,date,boolean,integer) to authenticated;
comment on function public.admin_list_courier_supervisor_attendance_trends(date,date,boolean,integer) is
  'Platform-admin-only read-only attendance trend rows for a bounded date range; includes acknowledgement and escalation timestamps.';
notify pgrst,'reload schema';
