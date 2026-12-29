-- Reject new customer requests against trips that were left open indefinitely.
-- A trip remains bookable for 24 hours after opened_at; the limit is deliberately
-- conservative and can be changed in a future migration after product review.
create or replace function private.reject_stale_bus_trip_request()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_opened_at timestamptz;
begin
  select t.opened_at
    into v_opened_at
  from public.bus_trips t
  where t.id = new.trip_id;

  if not found then
    raise exception 'الرحلة غير موجودة أو لم تعد متاحة';
  end if;

  if v_opened_at < now() - interval '24 hours' or v_opened_at > now() then
    raise exception 'انتهت صلاحية هذه الرحلة. حدّث قائمة الرحلات واختر رحلة متاحة حديثًا.';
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
