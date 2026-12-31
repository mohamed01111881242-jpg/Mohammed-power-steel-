-- Recovered source migration for the existing Maaref free-courier weekly schedule table.
-- The migration is already recorded in the linked Supabase project; this file restores
-- the repository's reproducible schema history for fresh/test databases.
begin;

create table if not exists public.platform_courier_weekly_schedules (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  week_start date not null,
  week_end date not null,
  timezone text not null default 'Africa/Cairo',
  shifts jsonb not null,
  status text not null default 'submitted',
  submitted_at timestamptz not null default now(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint platform_courier_weekly_schedules_range_ck
    check (week_end = week_start + 6),
  constraint platform_courier_weekly_schedules_shifts_array_ck
    check (jsonb_typeof(shifts) = 'array' and jsonb_array_length(shifts) between 1 and 21),
  constraint platform_courier_weekly_schedules_status_check
    check (status = any (array['submitted'::text,'superseded'::text])),
  constraint platform_courier_weekly_schedules_user_week_uq
    unique (user_id, week_start)
);

alter table public.platform_courier_weekly_schedules enable row level security;
revoke all on table public.platform_courier_weekly_schedules from public, anon, authenticated;
grant all on table public.platform_courier_weekly_schedules to service_role;

create or replace function private.submit_my_platform_courier_weekly_schedule(
  p_week_start date,
  p_week_end date,
  p_timezone text,
  p_shifts jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user_id uuid := auth.uid();
  v_profile_status text;
  v_count integer;
  v_bad integer;
  v_overlap integer;
  v_id uuid;
begin
  if v_user_id is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_week_start is null or p_week_end is distinct from p_week_start + 6 then
    raise exception 'week_must_be_exactly_seven_days' using errcode = '22023';
  end if;
  if p_timezone is null or length(p_timezone) > 80
     or not exists (select 1 from pg_catalog.pg_timezone_names z where z.name = p_timezone) then
    raise exception 'valid_timezone_required' using errcode = '22023';
  end if;
  if jsonb_typeof(p_shifts) is distinct from 'array' then
    raise exception 'shifts_must_be_array' using errcode = '22023';
  end if;
  v_count := jsonb_array_length(p_shifts);
  if v_count < 1 or v_count > 21 then
    raise exception 'shift_count_must_be_between_1_and_21' using errcode = '22023';
  end if;
  select approval_status into v_profile_status
  from public.platform_courier_profiles where user_id = v_user_id;
  if v_profile_status is distinct from 'approved' then
    raise exception 'approved_courier_profile_required' using errcode = '42501';
  end if;
  select count(*) into v_bad
  from jsonb_array_elements(p_shifts) as x(shift)
  where jsonb_typeof(x.shift) <> 'object'
     or coalesce((x.shift->>'weekday') !~ '^[0-6]$', true)
     or coalesce((x.shift->>'start') !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$', true)
     or coalesce((x.shift->>'end') !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$', true)
     or coalesce(x.shift->>'start','') >= coalesce(x.shift->>'end','');
  if v_bad > 0 then
    raise exception 'invalid_shift_entry' using errcode = '22023';
  end if;
  if exists (
    select 1
    from jsonb_array_elements(p_shifts) as x(shift)
    group by x.shift->>'weekday', x.shift->>'start', x.shift->>'end'
    having count(*) > 1
  ) then
    raise exception 'duplicate_shift_entry' using errcode = '22023';
  end if;
  select count(*) into v_overlap
  from jsonb_array_elements(p_shifts) with ordinality as a(shift, ord)
  join jsonb_array_elements(p_shifts) with ordinality as b(shift, ord)
    on a.shift->>'weekday' = b.shift->>'weekday'
   and a.ord < b.ord
   and (a.shift->>'start') < (b.shift->>'end')
   and (b.shift->>'start') < (a.shift->>'end');
  if v_overlap > 0 then
    raise exception 'overlapping_shifts_not_allowed' using errcode = '22023';
  end if;

  insert into public.platform_courier_weekly_schedules
    (user_id, week_start, week_end, timezone, shifts, status, submitted_at, updated_at)
  values
    (v_user_id, p_week_start, p_week_end, p_timezone, p_shifts, 'submitted', now(), now())
  on conflict (user_id, week_start) do update
    set week_end = excluded.week_end,
        timezone = excluded.timezone,
        shifts = excluded.shifts,
        status = 'submitted',
        submitted_at = now(),
        updated_at = now()
  returning id into v_id;

  return jsonb_build_object(
    'ok', true,
    'schedule_id', v_id,
    'week_start', p_week_start,
    'week_end', p_week_end,
    'shift_count', v_count,
    'status', 'submitted',
    'weekly_code_issued', false
  );
end;
$function$;

revoke all on function private.submit_my_platform_courier_weekly_schedule(date,date,text,jsonb) from public, anon;
grant execute on function private.submit_my_platform_courier_weekly_schedule(date,date,text,jsonb) to authenticated;

commit;
