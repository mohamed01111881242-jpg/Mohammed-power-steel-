-- Complete the existing platform-courier weekly schedule lifecycle.
-- Submission, review, and schedule eligibility are server-authoritative.
begin;

alter table public.platform_courier_weekly_schedules
  add column if not exists reviewed_by uuid references auth.users(id),
  add column if not exists reviewed_at timestamptz,
  add column if not exists review_note text not null default '';

alter table public.platform_courier_weekly_schedules
  drop constraint if exists platform_courier_weekly_schedules_status_check;
alter table public.platform_courier_weekly_schedules
  add constraint platform_courier_weekly_schedules_status_check
  check (status = any (array['submitted'::text,'approved'::text,'rejected'::text,'superseded'::text]));
alter table public.platform_courier_weekly_schedules
  add constraint platform_courier_weekly_schedules_review_note_ck
  check (char_length(review_note) <= 1000);

create or replace function public.submit_my_platform_courier_weekly_schedule(
  p_week_start date,p_week_end date,p_timezone text,p_shifts jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user_id uuid := (select auth.uid());
  v_result jsonb;
  v_schedule_id uuid;
  v_local_date date;
begin
  if v_user_id is null then
    raise exception 'Authentication required' using errcode='42501';
  end if;
  if p_week_start is null or p_week_end is distinct from p_week_start + 6 then
    raise exception 'Week must contain exactly seven days' using errcode='22023';
  end if;
  if p_timezone is null or length(p_timezone)>80
     or not exists(select 1 from pg_catalog.pg_timezone_names z where z.name=p_timezone) then
    raise exception 'A valid timezone is required' using errcode='22023';
  end if;
  v_local_date := (now() at time zone p_timezone)::date;
  if extract(dow from p_week_start)::integer<>0 then
    raise exception 'Weekly schedules must start on Sunday' using errcode='22023';
  end if;
  if p_week_start < v_local_date - extract(dow from v_local_date)::integer then
    raise exception 'Past weekly schedules cannot be submitted' using errcode='22023';
  end if;
  v_result := private.submit_my_platform_courier_weekly_schedule(p_week_start,p_week_end,p_timezone,p_shifts);
  v_schedule_id := nullif(v_result->>'schedule_id','')::uuid;
  if v_schedule_id is not null then
    update public.platform_courier_weekly_schedules
    set reviewed_by=null,reviewed_at=null,review_note=''
    where id=v_schedule_id and user_id=v_user_id and status='submitted';
  end if;
  return v_result;
end;
$function$;
revoke all on function public.submit_my_platform_courier_weekly_schedule(date,date,text,jsonb) from public,anon;
grant execute on function public.submit_my_platform_courier_weekly_schedule(date,date,text,jsonb) to authenticated;
revoke all on function private.submit_my_platform_courier_weekly_schedule(date,date,text,jsonb) from public,anon,authenticated;

create or replace function public.list_my_platform_courier_weekly_schedules()
returns table(
  schedule_id uuid,week_start date,week_end date,timezone text,shifts jsonb,
  status text,submitted_at timestamptz,reviewed_at timestamptz,review_note text
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if (select auth.uid()) is null then
    raise exception 'Authentication required' using errcode='42501';
  end if;
  return query
  select s.id,s.week_start,s.week_end,s.timezone,s.shifts,s.status,s.submitted_at,s.reviewed_at,s.review_note
  from public.platform_courier_weekly_schedules s
  where s.user_id=(select auth.uid())
  order by s.week_start desc
  limit 12;
end;
$function$;
revoke all on function public.list_my_platform_courier_weekly_schedules() from public,anon;
grant execute on function public.list_my_platform_courier_weekly_schedules() to authenticated;

create or replace function public.admin_list_platform_courier_weekly_schedules(p_status text default 'submitted')
returns table(
  schedule_id uuid,user_id uuid,courier_name text,week_start date,week_end date,
  timezone text,shifts jsonb,status text,submitted_at timestamptz,review_note text
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if not public.admin_check_platform_permission('delivery.manage') then
    raise exception 'Permission denied' using errcode='42501';
  end if;
  if p_status is null or p_status not in ('submitted','approved','rejected','superseded') then
    raise exception 'Invalid schedule status' using errcode='22023';
  end if;
  return query
  select s.id,s.user_id,coalesce(p.display_name,pr.full_name,'مندوب معارف'),
         s.week_start,s.week_end,s.timezone,s.shifts,s.status,s.submitted_at,s.review_note
  from public.platform_courier_weekly_schedules s
  left join public.platform_courier_profiles p on p.user_id=s.user_id
  left join public.profiles pr on pr.id=s.user_id
  where s.status=p_status
  order by s.week_start,s.submitted_at
  limit 300;
end;
$function$;
revoke all on function public.admin_list_platform_courier_weekly_schedules(text) from public,anon;
grant execute on function public.admin_list_platform_courier_weekly_schedules(text) to authenticated;

create or replace function public.admin_review_platform_courier_weekly_schedule(
  p_schedule_id uuid,p_decision text,p_note text default ''
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare v_schedule public.platform_courier_weekly_schedules%rowtype;
begin
  if not public.admin_check_platform_permission('delivery.manage') then
    raise exception 'Permission denied' using errcode='42501';
  end if;
  if p_decision is null or p_decision not in ('approved','rejected') then
    raise exception 'Decision must be approved or rejected' using errcode='22023';
  end if;
  if length(coalesce(p_note,''))>1000 then
    raise exception 'Review note is too long' using errcode='22023';
  end if;
  if p_decision='rejected' and nullif(btrim(coalesce(p_note,'')),'') is null then
    raise exception 'A rejection reason is required' using errcode='22023';
  end if;
  select * into v_schedule
  from public.platform_courier_weekly_schedules
  where id=p_schedule_id
  for update;
  if not found then raise exception 'Schedule not found'; end if;
  if v_schedule.status<>'submitted' then
    raise exception 'Only submitted schedules can be reviewed' using errcode='55000';
  end if;
  update public.platform_courier_weekly_schedules
  set status=p_decision,reviewed_by=(select auth.uid()),reviewed_at=now(),
      review_note=btrim(coalesce(p_note,'')),updated_at=now()
  where id=p_schedule_id;
  return jsonb_build_object('ok',true,'schedule_id',p_schedule_id,'status',p_decision);
end;
$function$;
revoke all on function public.admin_review_platform_courier_weekly_schedule(uuid,text,text) from public,anon;
grant execute on function public.admin_review_platform_courier_weekly_schedule(uuid,text,text) to authenticated;

create or replace function public.is_platform_courier_scheduled_now(p_courier_user_id uuid)
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare v_now timestamptz := now();
begin
  if auth.uid() is not null
     and auth.uid() <> p_courier_user_id
     and not public.admin_check_platform_permission('delivery.manage') then
    raise exception 'Platform courier schedule access denied' using errcode='42501';
  end if;

  return (
    exists (
      select 1 from public.platform_courier_profiles p
      where p.user_id=p_courier_user_id and p.approval_status='approved'
    )
    and not exists (
      select 1 from public.courier_shift_requests s
      where s.requester_user_id=p_courier_user_id and s.courier_source='platform'
        and s.request_type='swap_shift' and s.status='approved'
        and s.starts_at<=v_now and s.ends_at>v_now
    )
    and (
      exists (
        select 1
        from public.platform_courier_weekly_schedules s
        cross join lateral jsonb_array_elements(s.shifts) x(shift)
        where s.user_id=p_courier_user_id and s.status='approved'
          and (v_now at time zone s.timezone)::date between s.week_start and s.week_end
          and (x.shift->>'weekday')::integer=extract(dow from (v_now at time zone s.timezone))::integer
          and (x.shift->>'start')::time <= (v_now at time zone s.timezone)::time
          and (x.shift->>'end')::time > (v_now at time zone s.timezone)::time
      )
      or (
        not exists (
          select 1 from public.platform_courier_weekly_schedules s
          where s.user_id=p_courier_user_id and s.status='approved'
            and (v_now at time zone s.timezone)::date between s.week_start and s.week_end
        )
        and exists (
          select 1
          from public.platform_courier_profiles p
          join public.platform_courier_operating_hours h on h.user_id=p.user_id
          where p.user_id=p_courier_user_id and p.approval_status='approved' and not h.is_off
            and (
              (h.weekday=extract(dow from (v_now at time zone 'Africa/Cairo'))::smallint
                and ((h.opens_at<=h.closes_at and (v_now at time zone 'Africa/Cairo')::time>=h.opens_at and (v_now at time zone 'Africa/Cairo')::time<h.closes_at)
                  or (h.opens_at>h.closes_at and (v_now at time zone 'Africa/Cairo')::time>=h.opens_at)))
              or (h.weekday=((extract(dow from (v_now at time zone 'Africa/Cairo'))::integer+6)%7)::smallint
                and h.opens_at>h.closes_at and (v_now at time zone 'Africa/Cairo')::time<h.closes_at)
            )
        )
      )
      or exists (
        select 1 from public.courier_shift_requests s
        where s.courier_source='platform' and s.status='approved'
          and s.starts_at<=v_now and s.ends_at>v_now
          and ((s.request_type='extra_shift' and s.requester_user_id=p_courier_user_id)
            or (s.request_type='swap_shift' and s.counterpart_user_id=p_courier_user_id))
      )
    )
    and not exists (
      select 1 from public.platform_courier_leave_requests l
      where l.courier_user_id=p_courier_user_id and l.status='approved'
        and l.starts_at<=v_now and l.ends_at>v_now
    )
  );
end;
$function$;

commit;
