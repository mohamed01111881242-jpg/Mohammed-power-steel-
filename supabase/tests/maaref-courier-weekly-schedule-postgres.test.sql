-- Disposable PostgreSQL integration contract for platform courier weekly schedule lifecycle.
do $$ begin create role anon nologin; exception when duplicate_object then null; end $$;
do $$ begin create role authenticated nologin; exception when duplicate_object then null; end $$;
create schema if not exists auth;
create schema if not exists private;
create table auth.users(id uuid primary key);
create or replace function auth.uid() returns uuid language sql stable as $$
  select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid
$$;

create table public.platform_courier_profiles(
  user_id uuid primary key references auth.users(id),
  display_name text,
  approval_status text not null
);
create table public.profiles(id uuid primary key references auth.users(id),full_name text);
create table public.platform_courier_weekly_schedules(
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id),
  week_start date not null,
  week_end date not null,
  timezone text not null default 'Africa/Cairo',
  shifts jsonb not null,
  status text not null default 'submitted',
  submitted_at timestamptz not null default now(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint platform_courier_weekly_schedules_range_ck check(week_end=week_start+6),
  constraint platform_courier_weekly_schedules_shifts_array_ck check(jsonb_typeof(shifts)='array' and jsonb_array_length(shifts) between 1 and 21),
  constraint platform_courier_weekly_schedules_status_check check(status in ('submitted','superseded')),
  constraint platform_courier_weekly_schedules_user_week_uq unique(user_id,week_start)
);
create table public.platform_courier_operating_hours(
  user_id uuid not null,
  weekday smallint not null,
  opens_at time not null,
  closes_at time not null,
  is_off boolean not null default false
);
create table public.courier_shift_requests(
  requester_user_id uuid,
  counterpart_user_id uuid,
  courier_source text,
  request_type text,
  status text,
  starts_at timestamptz,
  ends_at timestamptz
);
create table public.platform_courier_leave_requests(
  courier_user_id uuid,
  status text,
  starts_at timestamptz,
  ends_at timestamptz
);
create or replace function public.admin_check_platform_permission(p_permission text)
returns boolean language sql stable as $$
  select auth.uid()='00000000-0000-0000-0000-000000000002'::uuid
$$;
create or replace function private.submit_my_platform_courier_weekly_schedule(
  p_week_start date,p_week_end date,p_timezone text,p_shifts jsonb
)
returns jsonb language plpgsql security definer set search_path='' as $$
declare v_id uuid; v_user uuid:=auth.uid();
begin
  if v_user is null then raise exception 'auth required' using errcode='42501'; end if;
  if p_week_end<>p_week_start+6 or jsonb_typeof(p_shifts)<>'array' or jsonb_array_length(p_shifts) not between 1 and 21 then
    raise exception 'invalid schedule' using errcode='22023';
  end if;
  if not exists(select 1 from public.platform_courier_profiles where user_id=v_user and approval_status='approved') then
    raise exception 'approved profile required' using errcode='42501';
  end if;
  insert into public.platform_courier_weekly_schedules(user_id,week_start,week_end,timezone,shifts,status)
  values(v_user,p_week_start,p_week_end,p_timezone,p_shifts,'submitted')
  on conflict(user_id,week_start) do update set week_end=excluded.week_end,timezone=excluded.timezone,
    shifts=excluded.shifts,status='submitted',submitted_at=now(),updated_at=now()
  returning id into v_id;
  return jsonb_build_object('ok',true,'schedule_id',v_id,'status','submitted');
end;
$$;

\i supabase/migrations/20261231200000_maaref_platform_courier_weekly_schedule_api.sql

insert into auth.users(id) values
 ('00000000-0000-0000-0000-000000000001'),
 ('00000000-0000-0000-0000-000000000002');
insert into public.platform_courier_profiles(user_id,display_name,approval_status)
values('00000000-0000-0000-0000-000000000001','مندوب اختبار','approved');
insert into public.profiles(id,full_name)
values('00000000-0000-0000-0000-000000000001','مندوب اختبار');

-- Courier can submit and read only their own schedule; submission is not activation.
set role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',false);
do $$
declare v_result jsonb; v_count integer;
begin
  v_result:=public.submit_my_platform_courier_weekly_schedule(
    (now() at time zone 'Africa/Cairo')::date - extract(dow from now() at time zone 'Africa/Cairo')::integer,
    (now() at time zone 'Africa/Cairo')::date - extract(dow from now() at time zone 'Africa/Cairo')::integer + 6,
    'Africa/Cairo',
    jsonb_build_array(jsonb_build_object('weekday',extract(dow from now() at time zone 'Africa/Cairo')::integer,'start','00:00','end','23:59'))
  );
  if v_result->>'status'<>'submitted' then raise exception 'schedule was not submitted'; end if;
  select count(*) into v_count from public.list_my_platform_courier_weekly_schedules();
  if v_count<>1 then raise exception 'courier cannot read own schedule'; end if;
  if public.is_platform_courier_scheduled_now('00000000-0000-0000-0000-000000000001') then
    raise exception 'submitted schedule must not activate availability';
  end if;
end $$;

-- Another courier cannot read the first courier's schedule.
reset role;
insert into auth.users(id) values('00000000-0000-0000-0000-000000000003');
set role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000003',false);
do $$
begin
  if exists(select 1 from public.list_my_platform_courier_weekly_schedules()) then
    raise exception 'weekly schedule ownership isolation failed';
  end if;
end $$;

-- Only an admin can list and approve schedules; approved schedules control eligibility.
set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',false);
do $$
declare v_row record;
begin
  select * into v_row from public.admin_list_platform_courier_weekly_schedules('submitted');
  if v_row.schedule_id is null then raise exception 'admin cannot list submitted schedule'; end if;
  perform public.admin_review_platform_courier_weekly_schedule(v_row.schedule_id,'approved','تم اعتماد جدول الاختبار');
end $$;

reset role;
set role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',false);
do $$
declare v_row record;
begin
  select * into v_row from public.list_my_platform_courier_weekly_schedules();
  if v_row.status<>'approved' then raise exception 'schedule approval was not persisted'; end if;
  if not public.is_platform_courier_scheduled_now('00000000-0000-0000-0000-000000000001') then
    raise exception 'approved schedule did not grant current shift eligibility';
  end if;
end $$;

reset role;
set role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',false);
do $$
begin
  begin
    perform * from public.admin_list_platform_courier_weekly_schedules('submitted');
    raise exception 'non-admin unexpectedly listed schedules';
  exception when insufficient_privilege then null;
  end;
end $$;

\echo 'Maaref platform courier weekly schedule integration tests passed.'
