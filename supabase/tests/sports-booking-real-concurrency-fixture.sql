-- Disposable-only fixture for a real two-session sports booking race.
\set ON_ERROR_STOP on
begin;

insert into auth.users(id) values
 ('c1000000-0000-4000-8000-000000000001'),
 ('c1000000-0000-4000-8000-000000000002'),
 ('c1000000-0000-4000-8000-000000000003')
on conflict (id) do nothing;

insert into public.platform_admins(user_id)
values ('c1000000-0000-4000-8000-000000000001')
on conflict (user_id) do nothing;

update public.platform_feature_controls
set enabled=true where feature_key='sports_bookings';

-- The facility trigger requires its owner identity in the request JWT context.
select set_config('request.jwt.claim.sub','c1000000-0000-4000-8000-000000000001',false);

insert into public.sports_facilities(
 id,owner_user_id,name,address,city,is_active,is_approved
) values (
 'c2000000-0000-4000-8000-000000000001',
 'c1000000-0000-4000-8000-000000000001',
 'Concurrent Booking Test Center','123 Test Street','Cairo',true,false
)
on conflict (id) do update set is_active=true,is_approved=false;

select set_config('request.jwt.claim.sub','c1000000-0000-4000-8000-000000000001',false);
select public.sports_admin_set_facility_approval(
 'c2000000-0000-4000-8000-000000000001',true
);

insert into public.sports_courts(
 id,facility_id,name,sport_type,surface_type,capacity,is_active
) values (
 'c3000000-0000-4000-8000-000000000001',
 'c2000000-0000-4000-8000-000000000001',
 'Concurrent Test Court','football','artificial grass',10,true
)
on conflict (id) do update set is_active=true;

insert into public.sports_court_hours(court_id,weekday,opens_at,closes_at,is_closed)
select 'c3000000-0000-4000-8000-000000000001',d,'00:00','23:59',false
from generate_series(0,6) d
on conflict (court_id,weekday) do update
set opens_at='00:00',closes_at='23:59',is_closed=false;

insert into public.sports_court_pricing(
 court_id,weekday,starts_at,ends_at,duration_minutes,price,currency,is_active
)
select 'c3000000-0000-4000-8000-000000000001',d,'00:00','23:59',60,100,'EGP',true
from generate_series(0,6) d;

delete from public.sports_bookings
where court_id='c3000000-0000-4000-8000-000000000001';

commit;
