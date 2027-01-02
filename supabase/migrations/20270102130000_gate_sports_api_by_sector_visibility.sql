-- Enforce both customer-facing sector visibility and booking operation switches
-- on booking creation and availability. Existing booking lifecycle stays available.
-- Existing booking list/cancel/owner processing/admin approval remain available.

create or replace function public.sports_guard_booking_feature()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not public.platform_feature_is_enabled('sports_bookings')
    or not coalesce((select enabled from public.platform_feature_controls where feature_key='sector_sports_visible'), false) then
    raise exception 'Sports bookings are currently unavailable' using errcode='55000';
  end if;
  return new;
end;
$$;

drop trigger if exists sports_booking_feature_gate on public.sports_bookings;
create trigger sports_booking_feature_gate
before insert on public.sports_bookings
for each row execute function public.sports_guard_booking_feature();

-- Replace the availability RPC from the verified source migration, changing
-- only its public availability predicate to fail closed while the sector is off.
create or replace function public.sports_get_court_availability(p_court_id uuid,p_date date)
returns table(starts_at timestamptz,ends_at timestamptz,amount numeric,currency text)
language sql stable security definer set search_path=''
as $$
 select
  (slots.slot_start at time zone 'Africa/Cairo') as starts_at,
  ((slots.slot_start+make_interval(mins=>p.duration_minutes)) at time zone 'Africa/Cairo') as ends_at,
  p.price,p.currency
 from public.sports_courts c
 join public.sports_facilities f on f.id=c.facility_id
 join public.sports_court_hours h on h.court_id=c.id
 join public.sports_court_pricing p on p.court_id=c.id and p.weekday=h.weekday
 cross join lateral generate_series(
  date_trunc('hour',(p_date+greatest(h.opens_at,p.starts_at))::timestamp)
   + make_interval(mins=>ceil(extract(minute from (p_date+greatest(h.opens_at,p.starts_at))::timestamp)/30.0)::integer*30),
  ((p_date+least(h.closes_at,p.ends_at))-make_interval(mins=>p.duration_minutes))::timestamp,
  interval '30 minutes'
 ) as slots(slot_start)
 where c.id=p_court_id and c.is_active and f.is_active and f.is_approved
  and public.platform_feature_is_enabled('sports_bookings')
  and coalesce((select enabled from public.platform_feature_controls where feature_key='sector_sports_visible'), false)
  and p_date is not null
  and h.weekday=extract(dow from p_date)::integer and not h.is_closed
  and p.is_active
  and p.duration_minutes in (30,60,90,120,150,180)
  and (slots.slot_start at time zone 'Africa/Cairo')>now()
  and not exists(
   select 1 from public.sports_bookings b
   where b.court_id=c.id and b.status in ('requested','confirmed')
    and tstzrange(b.starts_at,b.ends_at,'[)') &&
        tstzrange(slots.slot_start at time zone 'Africa/Cairo',
          (slots.slot_start+make_interval(mins=>p.duration_minutes)) at time zone 'Africa/Cairo','[)')
  )
  and not exists(
   select 1 from public.sports_court_blackouts x
   where x.court_id=c.id
    and tstzrange(x.starts_at,x.ends_at,'[)') &&
        tstzrange(slots.slot_start at time zone 'Africa/Cairo',
          (slots.slot_start+make_interval(mins=>p.duration_minutes)) at time zone 'Africa/Cairo','[)')
  )
 order by slots.slot_start,p.duration_minutes,p.price
$$;

-- Restrictive policies are command-specific: SELECT remains governed by the
-- existing public/owner policies, while owners cannot mutate setup when off.

drop policy if exists sports_facilities_feature_insert on public.sports_facilities;
create policy sports_facilities_feature_insert on public.sports_facilities as restrictive for insert to authenticated
with check (public.platform_feature_is_enabled('sports_bookings') or public.sports_is_platform_admin());
drop policy if exists sports_facilities_feature_update on public.sports_facilities;
create policy sports_facilities_feature_update on public.sports_facilities as restrictive for update to authenticated
using (public.platform_feature_is_enabled('sports_bookings') or public.sports_is_platform_admin())
with check (public.platform_feature_is_enabled('sports_bookings') or public.sports_is_platform_admin());
drop policy if exists sports_facilities_feature_delete on public.sports_facilities;
create policy sports_facilities_feature_delete on public.sports_facilities as restrictive for delete to authenticated
using (public.platform_feature_is_enabled('sports_bookings') or public.sports_is_platform_admin());

drop policy if exists sports_courts_feature_insert on public.sports_courts;
create policy sports_courts_feature_insert on public.sports_courts as restrictive for insert to authenticated
with check (public.platform_feature_is_enabled('sports_bookings') or public.sports_is_platform_admin());
drop policy if exists sports_courts_feature_update on public.sports_courts;
create policy sports_courts_feature_update on public.sports_courts as restrictive for update to authenticated
using (public.platform_feature_is_enabled('sports_bookings') or public.sports_is_platform_admin())
with check (public.platform_feature_is_enabled('sports_bookings') or public.sports_is_platform_admin());
drop policy if exists sports_courts_feature_delete on public.sports_courts;
create policy sports_courts_feature_delete on public.sports_courts as restrictive for delete to authenticated
using (public.platform_feature_is_enabled('sports_bookings') or public.sports_is_platform_admin());

drop policy if exists sports_court_hours_feature_insert on public.sports_court_hours;
create policy sports_court_hours_feature_insert on public.sports_court_hours as restrictive for insert to authenticated
with check (public.platform_feature_is_enabled('sports_bookings') or public.sports_is_platform_admin());
drop policy if exists sports_court_hours_feature_update on public.sports_court_hours;
create policy sports_court_hours_feature_update on public.sports_court_hours as restrictive for update to authenticated
using (public.platform_feature_is_enabled('sports_bookings') or public.sports_is_platform_admin())
with check (public.platform_feature_is_enabled('sports_bookings') or public.sports_is_platform_admin());
drop policy if exists sports_court_hours_feature_delete on public.sports_court_hours;
create policy sports_court_hours_feature_delete on public.sports_court_hours as restrictive for delete to authenticated
using (public.platform_feature_is_enabled('sports_bookings') or public.sports_is_platform_admin());

drop policy if exists sports_court_pricing_feature_insert on public.sports_court_pricing;
create policy sports_court_pricing_feature_insert on public.sports_court_pricing as restrictive for insert to authenticated
with check (public.platform_feature_is_enabled('sports_bookings') or public.sports_is_platform_admin());
drop policy if exists sports_court_pricing_feature_update on public.sports_court_pricing;
create policy sports_court_pricing_feature_update on public.sports_court_pricing as restrictive for update to authenticated
using (public.platform_feature_is_enabled('sports_bookings') or public.sports_is_platform_admin())
with check (public.platform_feature_is_enabled('sports_bookings') or public.sports_is_platform_admin());
drop policy if exists sports_court_pricing_feature_delete on public.sports_court_pricing;
create policy sports_court_pricing_feature_delete on public.sports_court_pricing as restrictive for delete to authenticated
using (public.platform_feature_is_enabled('sports_bookings') or public.sports_is_platform_admin());

drop policy if exists sports_court_blackouts_feature_insert on public.sports_court_blackouts;
create policy sports_court_blackouts_feature_insert on public.sports_court_blackouts as restrictive for insert to authenticated
with check (public.platform_feature_is_enabled('sports_bookings') or public.sports_is_platform_admin());
drop policy if exists sports_court_blackouts_feature_update on public.sports_court_blackouts;
create policy sports_court_blackouts_feature_update on public.sports_court_blackouts as restrictive for update to authenticated
using (public.platform_feature_is_enabled('sports_bookings') or public.sports_is_platform_admin())
with check (public.platform_feature_is_enabled('sports_bookings') or public.sports_is_platform_admin());
drop policy if exists sports_court_blackouts_feature_delete on public.sports_court_blackouts;
create policy sports_court_blackouts_feature_delete on public.sports_court_blackouts as restrictive for delete to authenticated
using (public.platform_feature_is_enabled('sports_bookings') or public.sports_is_platform_admin());


-- Public discovery is gated independently from booking operations.
-- Hide public sports discovery while the sports bookings sector is disabled.
-- Owners retain access to their own setup and platform admins retain the facility
-- review path. Customer booking history/lifecycle RPCs are intentionally unchanged.

drop policy if exists sports_facilities_public_read on public.sports_facilities;
create policy sports_facilities_public_read on public.sports_facilities
for select to anon,authenticated
using (
  (public.platform_feature_is_enabled('sports_bookings') and coalesce((select enabled from public.platform_feature_controls where feature_key='sector_sports_visible'), false))
  and is_active
  and is_approved
);

drop policy if exists sports_courts_public_read on public.sports_courts;
create policy sports_courts_public_read on public.sports_courts
for select to anon,authenticated
using (
  (public.platform_feature_is_enabled('sports_bookings') and coalesce((select enabled from public.platform_feature_controls where feature_key='sector_sports_visible'), false))
  and is_active
  and exists (
    select 1
    from public.sports_facilities f
    where f.id=facility_id
      and f.is_active
      and f.is_approved
  )
);

drop policy if exists sports_hours_public_read on public.sports_court_hours;
create policy sports_hours_public_read on public.sports_court_hours
for select to anon,authenticated
using (
  (public.platform_feature_is_enabled('sports_bookings') and coalesce((select enabled from public.platform_feature_controls where feature_key='sector_sports_visible'), false))
  and exists (
    select 1
    from public.sports_courts c
    join public.sports_facilities f on f.id=c.facility_id
    where c.id=court_id
      and c.is_active
      and f.is_active
      and f.is_approved
  )
);

drop policy if exists sports_pricing_public_read on public.sports_court_pricing;
create policy sports_pricing_public_read on public.sports_court_pricing
for select to anon,authenticated
using (
  (public.platform_feature_is_enabled('sports_bookings') and coalesce((select enabled from public.platform_feature_controls where feature_key='sector_sports_visible'), false))
  and is_active
  and exists (
    select 1
    from public.sports_courts c
    join public.sports_facilities f on f.id=c.facility_id
    where c.id=court_id
      and c.is_active
      and f.is_active
      and f.is_approved
  )
);
