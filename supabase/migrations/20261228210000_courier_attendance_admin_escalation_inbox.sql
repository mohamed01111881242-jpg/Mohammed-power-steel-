-- Durable, idempotent escalation of supervisor attendance alerts to the platform-admin inbox.
alter table public.courier_supervisor_attendance_alert_log
  add column if not exists admin_escalated_at timestamptz,
  add column if not exists admin_acknowledged_at timestamptz,
  add column if not exists admin_acknowledged_by uuid references auth.users(id) on delete set null;

create index if not exists courier_supervisor_attendance_admin_escalation_idx
  on public.courier_supervisor_attendance_alert_log(admin_escalated_at,admin_acknowledged_at,created_at desc)
  where admin_escalated_at is not null;

create or replace function public.process_courier_supervisor_attendance_escalations(
  p_now timestamptz default now()
)
returns integer
language plpgsql
security definer
set search_path=''
as $$
declare
  v_count integer:=0;
begin
  update public.courier_supervisor_attendance_alert_log
     set admin_escalated_at=coalesce(admin_escalated_at,coalesce(p_now,now()))
   where acknowledged_at is null
     and admin_escalated_at is null
     and created_at <= coalesce(p_now,now()) - interval '15 minutes';
  get diagnostics v_count = row_count;
  return v_count;
end;
$$;

revoke all on function public.process_courier_supervisor_attendance_escalations(timestamptz) from public,anon,authenticated;

drop function if exists public.admin_list_courier_supervisor_attendance_alerts(date,boolean,integer);
create function public.admin_list_courier_supervisor_attendance_alerts(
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
  acknowledged_by uuid,
  admin_escalated_at timestamptz,
  admin_acknowledged_at timestamptz,
  admin_acknowledged_by uuid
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
    l.work_date,l.alert_type,l.created_at,l.acknowledged_at,l.acknowledged_by,
    l.admin_escalated_at,l.admin_acknowledged_at,l.admin_acknowledged_by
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

create or replace function public.admin_ack_courier_attendance_escalation(p_alert_id uuid)
returns boolean
language plpgsql
security definer
set search_path=''
as $$
begin
  if auth.uid() is null or not private.is_platform_admin() then
    raise exception 'صلاحية إدارة المنصة مطلوبة' using errcode='42501';
  end if;
  update public.courier_supervisor_attendance_alert_log
     set admin_acknowledged_at=coalesce(admin_acknowledged_at,now()),
         admin_acknowledged_by=coalesce(admin_acknowledged_by,auth.uid())
   where id=p_alert_id and admin_escalated_at is not null;
  return found or exists(
    select 1 from public.courier_supervisor_attendance_alert_log
    where id=p_alert_id and admin_escalated_at is not null and admin_acknowledged_by=auth.uid()
  );
end;
$$;

revoke all on function public.admin_list_courier_supervisor_attendance_alerts(date,boolean,integer) from public,anon;
revoke all on function public.admin_ack_courier_attendance_escalation(uuid) from public,anon;
grant execute on function public.admin_list_courier_supervisor_attendance_alerts(date,boolean,integer) to authenticated;
grant execute on function public.admin_ack_courier_attendance_escalation(uuid) to authenticated;

comment on function public.process_courier_supervisor_attendance_escalations(timestamptz) is
  'Idempotently moves unacknowledged supervisor attendance alerts into the platform-admin oversight inbox after 15 minutes.';
comment on function public.admin_ack_courier_attendance_escalation(uuid) is
  'Platform-admin-only acknowledgement of a previously escalated courier attendance alert; does not alter supervisor acknowledgement.';
notify pgrst,'reload schema';

do $$
declare v_job_id bigint;
begin
  if to_regclass('cron.job') is not null then
    for v_job_id in execute 'select jobid from cron.job where jobname = ''maaref-courier-supervisor-attendance-escalations''' loop
      execute 'select cron.unschedule($1)' using v_job_id;
    end loop;
    execute 'select cron.schedule($1,$2,$3)'
      using 'maaref-courier-supervisor-attendance-escalations','* * * * *',
            'select public.process_courier_supervisor_attendance_escalations();';
  end if;
end;
$$;
