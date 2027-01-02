-- Disposable full-chain CI fixture for real concurrent bus-seat booking.
\set ON_ERROR_STOP on

insert into auth.users(id,aud,role,email,encrypted_password,email_confirmed_at,raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
values
 ('00000000-0000-0000-0000-000000000101','authenticated','authenticated','bus-driver-ci@example.invalid','',now(),'{}'::jsonb,'{}'::jsonb,now(),now()),
 ('00000000-0000-0000-0000-000000000102','authenticated','authenticated','bus-customer-a-ci@example.invalid','',now(),'{}'::jsonb,'{}'::jsonb,now(),now()),
 ('00000000-0000-0000-0000-000000000103','authenticated','authenticated','bus-customer-b-ci@example.invalid','',now(),'{}'::jsonb,'{}'::jsonb,now(),now()),
 ('00000000-0000-0000-0000-000000000104','authenticated','authenticated','bus-customer-c-ci@example.invalid','',now(),'{}'::jsonb,'{}'::jsonb,now(),now()),
 ('00000000-0000-0000-0000-000000000105','authenticated','authenticated','bus-customer-d-ci@example.invalid','',now(),'{}'::jsonb,'{}'::jsonb,now(),now())
on conflict(id) do nothing;

insert into public.bus_fare_rules(id,service_area,route_label,vehicle_type,fare_per_seat,booking_fee,is_active)
values('00000000-0000-0000-0000-000000000201','CI Bus Area','CI Bus Route','ميكروباص',20,0,true)
on conflict(id) do nothing;

insert into public.bus_routes(id,fare_rule_id,service_area,route_name,is_active)
values('00000000-0000-0000-0000-000000000202','00000000-0000-0000-0000-000000000201','CI Bus Area','CI Bus Route',true)
on conflict(id) do nothing;

insert into public.bus_route_stops(id,route_id,stop_order,stop_name,district_name,stop_type,lat,lng,expected_minutes_from_start,is_active)
values
 ('00000000-0000-0000-0000-000000000203','00000000-0000-0000-0000-000000000202',1,'CI Boarding','CI','boarding',30.000000,31.000000,0,true),
 ('00000000-0000-0000-0000-000000000204','00000000-0000-0000-0000-000000000202',2,'CI Alighting','CI','alighting',30.001000,31.001000,5,true)
on conflict(id) do nothing;

insert into public.bus_route_segment_fares(id,route_id,from_stop_id,to_stop_id,fare_per_seat)
values('00000000-0000-0000-0000-000000000205','00000000-0000-0000-0000-000000000202','00000000-0000-0000-0000-000000000203','00000000-0000-0000-0000-000000000204',20)
on conflict(id) do nothing;

insert into public.bus_trips(
 id,driver_id,driver_name,service_area,route_label,vehicle_type,plate_number,
 total_seats,available_seats,status,fare_rule_id,fare_per_seat,booking_fee,
 route_id,route_capacity_seats
)
values(
 '00000000-0000-0000-0000-000000000206',
 '00000000-0000-0000-0000-000000000101',
 'CI Bus Driver','CI Bus Area','CI Bus Route','ميكروباص','CI-TEST',
 1,1,'open','00000000-0000-0000-0000-000000000201',20,0,
 '00000000-0000-0000-0000-000000000202',1
)
on conflict(id) do nothing;

-- The test intentionally starts from one free seat and two distinct customers.
delete from public.bus_bookings where trip_id='00000000-0000-0000-0000-000000000206';
delete from public.bus_waitlist where trip_id='00000000-0000-0000-0000-000000000206';
update public.bus_trips set available_seats=1,status='open' where id='00000000-0000-0000-0000-000000000206';
