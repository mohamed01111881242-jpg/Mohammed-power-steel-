-- Automatically complete every live bus trip 90 minutes after its start.
-- bus_start_trip inserts bus_trips.opened_at at the actual trip start.
create or replace function private.bus_close_expired_trips()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_closed integer := 0;
begin
  update public.bus_trips
     set status = 'completed',
         boarding_closed_at = coalesce(boarding_closed_at, now()),
         ended_at = coalesce(ended_at, now()),
         updated_at = now()
   where status in ('open','full')
     and opened_at <= now() - interval '90 minutes';

  get diagnostics v_closed = row_count;
  return v_closed;
end;
$$;

revoke all on function private.bus_close_expired_trips() from public, anon, authenticated;

-- Run once per minute. The function is idempotent: completed trips are not touched again.
do $schedule_bus_auto_close$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    execute $unschedule$
      select cron.unschedule(jobid)
      from cron.job
      where jobname = 'maaref-bus-auto-close-trips'
    $unschedule$;
    perform cron.schedule(
      'maaref-bus-auto-close-trips',
      '* * * * *',
      'select private.bus_close_expired_trips();'
    );
  end if;
end;
$schedule_bus_auto_close$;

-- Database-level guard: requests cannot be created after the 90-minute trip window.
create or replace function private.reject_stale_bus_trip_request()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_opened_at timestamptz;
  v_status text;
begin
  select t.opened_at, t.status
    into v_opened_at, v_status
  from public.bus_trips t
  where t.id = new.trip_id;

  if not found then
    raise exception 'الرحلة غير موجودة أو لم تعد متاحة';
  end if;

  if v_status not in ('open','full')
     or v_opened_at <= now() - interval '90 minutes'
     or v_opened_at > now() then
    raise exception 'انتهت مدة الرحلة (90 دقيقة). حدّث قائمة الرحلات واختر رحلة متاحة.';
  end if;

  return new;
end;
$$;

revoke all on function private.reject_stale_bus_trip_request() from public, anon, authenticated;

drop trigger if exists bus_bookings_reject_stale_trip on public.bus_bookings;
create trigger bus_bookings_reject_stale_trip
before insert on public.bus_bookings
for each row execute function private.reject_stale_bus_trip_request();

drop trigger if exists bus_waitlist_reject_stale_trip on public.bus_waitlist;
create trigger bus_waitlist_reject_stale_trip
before insert on public.bus_waitlist
for each row execute function private.reject_stale_bus_trip_request();
