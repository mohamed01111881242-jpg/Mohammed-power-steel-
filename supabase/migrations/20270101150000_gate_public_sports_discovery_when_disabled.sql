-- Hide public sports discovery while the sports bookings sector is disabled.
-- Owners retain access to their own setup and platform admins retain the facility
-- review path. Customer booking history/lifecycle RPCs are intentionally unchanged.

drop policy if exists sports_facilities_public_read on public.sports_facilities;
create policy sports_facilities_public_read on public.sports_facilities
for select to anon,authenticated
using (
  (public.platform_feature_is_enabled('sports_bookings') and public.platform_feature_is_enabled('sector_sports_visible'))
  and is_active
  and is_approved
);

drop policy if exists sports_courts_public_read on public.sports_courts;
create policy sports_courts_public_read on public.sports_courts
for select to anon,authenticated
using (
  (public.platform_feature_is_enabled('sports_bookings') and public.platform_feature_is_enabled('sector_sports_visible'))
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
  (public.platform_feature_is_enabled('sports_bookings') and public.platform_feature_is_enabled('sector_sports_visible'))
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
  (public.platform_feature_is_enabled('sports_bookings') and public.platform_feature_is_enabled('sector_sports_visible'))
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
