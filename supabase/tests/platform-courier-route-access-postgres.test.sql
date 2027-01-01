\set ON_ERROR_STOP on
do $$ begin create role authenticated nologin; exception when duplicate_object then null; end $$;
do $$ begin create role anon nologin; exception when duplicate_object then null; end $$;
create schema if not exists auth;
create table auth.users(id uuid primary key);
create or replace function auth.uid() returns uuid language sql stable as $$
 select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid
$$;
create table public.service_requests(
 id uuid primary key,parent_request_id uuid
);
create table public.delivery_route_details(
 delivery_request_id uuid primary key,trip_type text,pickup_address text,
 pickup_latitude double precision,pickup_longitude double precision,
 dropoff_address text,dropoff_latitude double precision,dropoff_longitude double precision
);
create table public.delivery_request_pickup_locations(
 delivery_request_id uuid primary key,pickup_address text,
 pickup_latitude double precision,pickup_longitude double precision
);
create table public.delivery_handoff_details(
 request_id uuid primary key,dropoff_address text,dropoff_latitude double precision,dropoff_longitude double precision
);
create table public.platform_delivery_assignments(
 id uuid primary key,delivery_request_id uuid,courier_user_id uuid,status text,offered_at timestamptz default now()
);
\i supabase/migrations/20270101145000_platform_courier_route_read_rpc.sql

insert into auth.users values
 ('00000000-0000-4000-8000-000000000001'),
 ('00000000-0000-4000-8000-000000000002');
insert into public.service_requests values('10000000-0000-4000-8000-000000000001',null);
insert into public.delivery_route_details values(
 '10000000-0000-4000-8000-000000000001','in_city','المطعم',30.1,31.2,'عنوان العميل',30.2,31.3
);
insert into public.platform_delivery_assignments(id,delivery_request_id,courier_user_id,status)
values('20000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001',
 '00000000-0000-4000-8000-000000000001','accepted');

set role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000001',false);
do $$
declare x record;
begin
 select * into x from public.get_platform_courier_delivery_route('10000000-0000-4000-8000-000000000001');
 if x.pickup_latitude<>30.1 or x.destination_visible or x.dropoff_latitude is not null then
  raise exception 'platform courier route exposed destination before pickup';
 end if;
end $$;

reset role;
update public.platform_delivery_assignments set status='picked_up'
where id='20000000-0000-4000-8000-000000000001';
set role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000001',false);
do $$
declare x record;
begin
 select * into x from public.get_platform_courier_delivery_route('10000000-0000-4000-8000-000000000001');
 if not x.destination_visible or x.dropoff_latitude<>30.2 then
  raise exception 'platform courier route did not reveal destination after pickup';
 end if;
end $$;

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000002',false);
do $$
begin
 begin
  perform * from public.get_platform_courier_delivery_route('10000000-0000-4000-8000-000000000001');
  raise exception 'unassigned user unexpectedly accessed courier route';
 exception when insufficient_privilege then null;
 end;
end $$;
\echo 'Platform courier route access tests passed.'
