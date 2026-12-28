-- Notify each admin-assigned group supervisor once for late or missing shift check-ins.
create table if not exists public.courier_supervisor_attendance_alert_log (
  id uuid primary key default gen_random_uuid(),
  group_id uuid not null references public.courier_zone_groups(id) on delete cascade,
  courier_user_id uuid not null references auth.users(id) on delete cascade,
  supervisor_user_id uuid not null references auth.users(id) on delete cascade,
  work_date date not null,
  alert_type text not null check (alert_type in ('late_checkin','missing_after_grace')),
  created_at timestamptz not null default now(),
  unique(group_id,courier_user_id,supervisor_user_id,work_date,alert_type)
);
alter table public.courier_supervisor_attendance_alert_log enable row level security;
revoke all on public.courier_supervisor_attendance_alert_log from public,anon,authenticated;

create or replace function public.process_courier_supervisor_attendance_alerts(
  p_now timestamptz default now()
)
returns integer
language plpgsql
security definer
set search_path=''
as $$
declare
  r record;
  v_count integer:=0;
  v_local timestamp without time zone;
  v_alert_type text;
  v_log_id uuid;
begin
  v_local:=coalesce(p_now,now()) at time zone 'Africa/Cairo';
  for r in
    select g.id as group_id,g.name as group_name,g.supervisor_user_id,
           m.user_id as courier_user_id,
           coalesce(nullif(trim(u.raw_user_meta_data->>'display_name'),''),nullif(trim(u.raw_user_meta_data->>'full_name'),''),nullif(trim(u.raw_user_meta_data->>'name'),''),'مندوب '||right(m.user_id::text,6)) as courier_name,
           a.id as assignment_id,a.start_time,a.place_label,
           atn.checked_in_at,atn.status as attendance_status
    from public.courier_zone_groups g
    join public.courier_zone_group_members m on m.group_id=g.id
    join public.courier_start_assignments a
      on a.user_id=m.user_id
     and a.courier_source=g.courier_source
     and a.organization_id is not distinct from g.organization_id
     and a.is_active
     and v_local::date between a.active_from and a.active_until
    join auth.users u on u.id=m.user_id
    left join public.courier_start_attendance atn
      on atn.assignment_id=a.id and atn.user_id=m.user_id and atn.work_date=v_local::date
    where g.is_active and g.supervisor_user_id is not null
  loop
    v_alert_type:=null;
    if r.checked_in_at is not null and r.attendance_status='late' then
      v_alert_type:='late_checkin';
    elsif r.checked_in_at is null and v_local::time >= (r.start_time + interval '10 minutes') then
      v_alert_type:='missing_after_grace';
    end if;

    if v_alert_type is not null then
      insert into public.courier_supervisor_attendance_alert_log(
        group_id,courier_user_id,supervisor_user_id,work_date,alert_type
      ) values (
        r.group_id,r.courier_user_id,r.supervisor_user_id,v_local::date,v_alert_type
      )
      on conflict(group_id,courier_user_id,supervisor_user_id,work_date,alert_type) do nothing
      returning id into v_log_id;

      if v_log_id is not null then
        if v_alert_type='late_checkin' then
          perform private.queue_maaref_notification(
            r.supervisor_user_id,
            'courier_supervisor_late:'||r.group_id::text||':'||r.supervisor_user_id::text||':'||r.courier_user_id::text||':'||v_local::date::text,
            'courier_shift',
            'تأخر مندوب عن بداية الوردية',
            r.courier_name||' سجل الحضور متأخرًا في مجموعة '||r.group_name||'. نقطة البداية المعتمدة: '||r.place_label||'.',
            'courier.html',
            jsonb_build_object('group_id',r.group_id,'courier_user_id',r.courier_user_id,'assignment_id',r.assignment_id,'work_date',v_local::date,'alert_type',v_alert_type)
          );
        else
          perform private.queue_maaref_notification(
            r.supervisor_user_id,
            'courier_supervisor_missing:'||r.group_id::text||':'||r.supervisor_user_id::text||':'||r.courier_user_id::text||':'||v_local::date::text,
            'courier_shift',
            'مندوب لم يسجل الحضور',
            r.courier_name||' لم يسجل الحضور بعد مرور 10 دقائق على بداية وردية مجموعة '||r.group_name||'. نقطة البداية المعتمدة: '||r.place_label||'.',
            'courier.html',
            jsonb_build_object('group_id',r.group_id,'courier_user_id',r.courier_user_id,'assignment_id',r.assignment_id,'work_date',v_local::date,'alert_type',v_alert_type)
          );
        end if;
        v_count:=v_count+1;
      end if;
      v_log_id:=null;
    end if;
  end loop;
  return v_count;
end;
$$;
revoke all on function public.process_courier_supervisor_attendance_alerts(timestamptz) from public,anon,authenticated;

-- Run once per minute where pg_cron is available; no paid external service is required.
do $$
declare v_job_id bigint;
begin
  if to_regclass('cron.job') is not null then
    for v_job_id in execute 'select jobid from cron.job where jobname = ''maaref-courier-supervisor-attendance-alerts''' loop
      execute 'select cron.unschedule($1)' using v_job_id;
    end loop;
    execute 'select cron.schedule($1,$2,$3)'
      using 'maaref-courier-supervisor-attendance-alerts','* * * * *',
            'select public.process_courier_supervisor_attendance_alerts();';
  end if;
end;
$$;
