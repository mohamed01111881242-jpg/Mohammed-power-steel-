-- Supervisor-only alert inbox with an auditable acknowledgement action.
alter table public.courier_supervisor_attendance_alert_log
  add column if not exists acknowledged_at timestamptz,
  add column if not exists acknowledged_by uuid references auth.users(id) on delete set null;

create index if not exists courier_supervisor_attendance_alerts_inbox_idx
  on public.courier_supervisor_attendance_alert_log(supervisor_user_id,work_date desc,created_at desc);

create or replace function public.supervisor_list_my_courier_attendance_alerts(
  p_work_date date default null
)
returns table(
  alert_id uuid,
  group_id uuid,
  group_name text,
  courier_user_id uuid,
  courier_display_name text,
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
  if auth.uid() is null then
    raise exception 'يجب تسجيل الدخول' using errcode='42501';
  end if;

  return query
  select l.id,l.group_id,g.name,l.courier_user_id,
    coalesce(nullif(trim(u.raw_user_meta_data->>'display_name'),''),nullif(trim(u.raw_user_meta_data->>'full_name'),''),nullif(trim(u.raw_user_meta_data->>'name'),''),'مندوب '||right(l.courier_user_id::text,6)),
    l.work_date,l.alert_type,l.created_at,l.acknowledged_at,l.acknowledged_by
  from public.courier_supervisor_attendance_alert_log l
  join public.courier_zone_groups g on g.id=l.group_id
  left join auth.users u on u.id=l.courier_user_id
  where l.supervisor_user_id=auth.uid()
    and (p_work_date is null or l.work_date=p_work_date)
  order by l.created_at desc,l.id
  limit 100;
end;
$$;

create or replace function public.supervisor_ack_courier_attendance_alert(p_alert_id uuid)
returns boolean
language plpgsql
security definer
set search_path=''
as $$
declare v_found boolean:=false;
begin
  if auth.uid() is null then
    raise exception 'يجب تسجيل الدخول' using errcode='42501';
  end if;

  update public.courier_supervisor_attendance_alert_log
     set acknowledged_at=coalesce(acknowledged_at,now()),
         acknowledged_by=coalesce(acknowledged_by,auth.uid())
   where id=p_alert_id and supervisor_user_id=auth.uid();

  if found then return true; end if;

  select exists(
    select 1 from public.courier_supervisor_attendance_alert_log
    where id=p_alert_id and supervisor_user_id=auth.uid()
  ) into v_found;
  return v_found;
end;
$$;

revoke all on function public.supervisor_list_my_courier_attendance_alerts(date) from public,anon;
revoke all on function public.supervisor_ack_courier_attendance_alert(uuid) from public,anon;
grant execute on function public.supervisor_list_my_courier_attendance_alerts(date) to authenticated;
grant execute on function public.supervisor_ack_courier_attendance_alert(uuid) to authenticated;
comment on function public.supervisor_list_my_courier_attendance_alerts(date) is
  'Read-only alert inbox restricted to alerts addressed to auth.uid() as the assigned group supervisor.';
comment on function public.supervisor_ack_courier_attendance_alert(uuid) is
  'Idempotently acknowledges only an alert addressed to auth.uid(); no group or shift settings can be changed.';
notify pgrst,'reload schema';
