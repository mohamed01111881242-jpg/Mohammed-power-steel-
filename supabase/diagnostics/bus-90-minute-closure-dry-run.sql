-- Maaref bus 90-minute closure: read-only operational dry run.
-- Safe to execute against a database where the reviewed bus schema exists.
-- This script DOES NOT update trips/bookings, call RPCs, or require service_role.
-- Review output before designing/enabling any scheduled mutation worker.

begin transaction read only;

with reference_clock as (
  select statement_timestamp() as checked_at
),
booking_rollup as (
  select
    b.trip_id,
    count(*) filter (where b.status = 'confirmed')::integer as confirmed_count,
    count(*) filter (where b.status = 'boarded')::integer as boarded_count,
    count(*) filter (where b.status = 'no_show')::integer as no_show_count,
    count(*) filter (where b.status = 'cancelled')::integer as cancelled_count
  from public.bus_bookings b
  group by b.trip_id
),
aged_trips as (
  select
    t.id as trip_id,
    t.driver_id,
    t.service_area,
    t.route_label,
    t.status,
    t.opened_at,
    t.ended_at,
    c.checked_at,
    (c.checked_at - t.opened_at) as trip_age,
    coalesce(b.confirmed_count, 0) as confirmed_count,
    coalesce(b.boarded_count, 0) as boarded_count,
    coalesce(b.no_show_count, 0) as no_show_count,
    coalesce(b.cancelled_count, 0) as cancelled_count
  from public.bus_trips t
  cross join reference_clock c
  left join booking_rollup b on b.trip_id = t.id
  where t.status in ('open', 'full')
    and t.opened_at <= c.checked_at - interval '90 minutes'
)
select
  trip_id,
  driver_id,
  service_area,
  route_label,
  status as trip_status,
  opened_at,
  checked_at,
  trip_age,
  confirmed_count,
  boarded_count,
  no_show_count,
  cancelled_count,
  case
    when confirmed_count > 0 then 'BLOCKED_CONFIRMED_BOOKINGS'
    when boarded_count > 0 then 'BLOCKED_BOARDED_PASSENGERS'
    else 'ELIGIBLE_FOR_REVIEW_ONLY'
  end as dry_run_decision,
  case
    when confirmed_count > 0
      then 'Do not close: driver/admin must reconcile confirmed passengers first'
    when boarded_count > 0
      then 'Do not close: one or more passengers are recorded as boarded'
    else 'No confirmed or boarded passengers remain; still requires approved worker policy before automatic closure'
  end as explanation
from aged_trips
order by opened_at asc, trip_id;

-- Deterministic boundary assertions for the 90-minute predicate.
-- These assertions validate the timestamp comparison only, not database rows,
-- scheduler behavior, authorization, locking, or passenger reconciliation.
do $$
declare
  v_start timestamptz := '2026-12-30 10:00:00+02'::timestamptz;
begin
  if ((v_start + interval '89 minutes 59 seconds') - v_start) >= interval '90 minutes' then
    raise exception 'FAIL: 89m59s must not be eligible';
  end if;
  if ((v_start + interval '90 minutes') - v_start) < interval '90 minutes' then
    raise exception 'FAIL: exactly 90m must be eligible';
  end if;
  if ((v_start + interval '91 minutes') - v_start) < interval '90 minutes' then
    raise exception 'FAIL: 91m must be eligible';
  end if;
  if (case when 1 > 0 then 'BLOCKED_CONFIRMED_BOOKINGS'
           when 0 > 0 then 'BLOCKED_BOARDED_PASSENGERS'
           else 'ELIGIBLE_FOR_REVIEW_ONLY' end) <> 'BLOCKED_CONFIRMED_BOOKINGS' then
    raise exception 'FAIL: confirmed passengers must block closure';
  end if;
  if (case when 0 > 0 then 'BLOCKED_CONFIRMED_BOOKINGS'
           when 1 > 0 then 'BLOCKED_BOARDED_PASSENGERS'
           else 'ELIGIBLE_FOR_REVIEW_ONLY' end) <> 'BLOCKED_BOARDED_PASSENGERS' then
    raise exception 'FAIL: boarded passengers must block closure';
  end if;
end $$;

rollback;
