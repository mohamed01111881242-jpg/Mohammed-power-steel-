-- Disposable PostgreSQL integration contract for platform courier weekly schedule lifecycle.
do $$ begin create role anon nologin; exception when duplicate_object then null; end $$;
do $$ begin create role authenticated nologin; exception when duplicate_object then null; end $$;
do $$ begin create role service_role nologin bypassrls; exception when duplicate_object then null; end $$;
create schema if not exists auth;
create schema if not exists private;
create table if not exists auth.users(id uuid primary key);
create or replace function auth.uid() returns uuid language sql stable as $$
  select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid
$$;

alter table public.platform_courier_profiles
  add column if not exists approval_status text not null default 'approved';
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
\i supabase/migrations/20261229232140_add_platform_courier_weekly_schedules.sql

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
  begin
    perform public.submit_my_platform_courier_weekly_schedule(
      (now() at time zone 'Africa/Cairo')::date - extract(dow from now() at time zone 'Africa/Cairo')::integer + 1,
      (now() at time zone 'Africa/Cairo')::date - extract(dow from now() at time zone 'Africa/Cairo')::integer + 7,
      'Africa/Cairo',
      jsonb_build_array(jsonb_build_object('weekday',1,'start','09:00','end','17:00'))
    );
    raise exception 'non-Sunday weekly schedule was unexpectedly accepted';
  exception when sqlstate '22023' then null;
  end;
  begin
    perform public.submit_my_platform_courier_weekly_schedule(
      (now() at time zone 'Africa/Cairo')::date - extract(dow from now() at time zone 'Africa/Cairo')::integer - 7,
      (now() at time zone 'Africa/Cairo')::date - extract(dow from now() at time zone 'Africa/Cairo')::integer - 1,
      'Africa/Cairo',
      jsonb_build_array(jsonb_build_object('weekday',1,'start','09:00','end','17:00'))
    );
    raise exception 'past weekly schedule was unexpectedly accepted';
  exception when sqlstate '22023' then null;
  end;
  begin
    perform public.submit_my_platform_courier_weekly_schedule(
      (now() at time zone 'Africa/Cairo')::date - extract(dow from now() at time zone 'Africa/Cairo')::integer,
      (now() at time zone 'Africa/Cairo')::date - extract(dow from now() at time zone 'Africa/Cairo')::integer + 6,
      'Africa/Cairo',
      jsonb_build_array(
        jsonb_build_object('weekday',extract(dow from now() at time zone 'Africa/Cairo')::integer,'start','00:00','end','12:00'),
        jsonb_build_object('weekday',extract(dow from now() at time zone 'Africa/Cairo')::integer,'start','11:00','end','23:59')
      )
    );
    raise exception 'overlapping weekly shifts were unexpectedly accepted';
  exception when sqlstate '22023' then null;
  end;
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
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',false);
do $$
declare v_row record;
begin
  select * into v_row from public.admin_list_platform_courier_weekly_schedules('submitted');
  if v_row.schedule_id is null then raise exception 'admin cannot list submitted schedule'; end if;
  begin
    perform public.admin_review_platform_courier_weekly_schedule(v_row.schedule_id,'rejected','');
    raise exception 'schedule rejection without a reason was unexpectedly accepted';
  exception when sqlstate '22023' then null;
  end;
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

-- Re-submitting a reviewed week resets its review state and removes its eligibility until reviewed again.
do $$
declare v_result jsonb; v_row record; v_week_start date;
begin
  v_week_start := (now() at time zone 'Africa/Cairo')::date
    - extract(dow from now() at time zone 'Africa/Cairo')::integer;
  v_result := public.submit_my_platform_courier_weekly_schedule(
    v_week_start,v_week_start+6,'Africa/Cairo',
    jsonb_build_array(jsonb_build_object('weekday',extract(dow from now() at time zone 'Africa/Cairo')::integer,'start','00:00','end','23:59'))
  );
  if v_result->>'status'<>'submitted' then raise exception 'resubmission did not return submitted state'; end if;
  select * into v_row from public.list_my_platform_courier_weekly_schedules();
  if v_row.status<>'submitted' or v_row.reviewed_at is not null or v_row.review_note<>'' then
    raise exception 'resubmission did not reset prior review metadata';
  end if;
  if public.is_platform_courier_scheduled_now('00000000-0000-0000-0000-000000000001') then
    raise exception 'resubmitted schedule remained active before management approval';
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
