\set ON_ERROR_STOP on
do $$ begin create role authenticated nologin; exception when duplicate_object then null; end $$;
do $$ begin create role anon nologin; exception when duplicate_object then null; end $$;
create schema if not exists auth;
create schema if not exists private;
create table auth.users(id uuid primary key);
create or replace function auth.uid() returns uuid language sql stable as $$
 select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid
$$;
create table public.organizations(id uuid primary key,account_type text);
create table public.memberships(organization_id uuid,user_id uuid,primary key(organization_id,user_id));
create or replace function private.is_org_member(p_org uuid)
returns boolean language sql stable as $$
 select exists(select 1 from public.memberships m where m.organization_id=p_org and m.user_id=auth.uid())
$$;
create table public.platform_courier_profiles(user_id uuid primary key,approval_status text);
create table public.service_requests(id uuid primary key,parent_request_id uuid);
create table public.delivery_route_details(
 delivery_request_id uuid primary key,trip_type text,pickup_address text,
 pickup_latitude double precision,pickup_longitude double precision,
 dropoff_address text,dropoff_latitude double precision,dropoff_longitude double precision
);
create table public.delivery_request_pickup_locations(
 delivery_request_id uuid primary key,pickup_address text,pickup_latitude double precision,pickup_longitude double precision
);
create table public.delivery_handoff_details(
 request_id uuid primary key,dropoff_address text,dropoff_latitude double precision,dropoff_longitude double precision
);
create table public.platform_delivery_assignments(
 id uuid primary key,delivery_request_id uuid unique,courier_user_id uuid,status text
);
create table public.delivery_courier_assignments(
 id uuid primary key,delivery_request_id uuid unique,courier_user_id uuid,provider_organization_id uuid,status text
);

\i supabase/migrations/20270101140000_courier_route_batch_lifecycle.sql

create or replace function public.test_route_batch_status_for_assignment(p_assignment_id uuid)
returns text language sql security definer set search_path=''
as $$ select b.status from public.courier_route_batches b
 join public.courier_route_batch_items i on i.batch_id=b.id
 where i.assignment_id=p_assignment_id order by b.created_at desc limit 1 $$;
create or replace function public.test_route_batch_stop_type(p_batch_id uuid,p_request_id uuid)
returns text language sql security definer set search_path=''
as $$ select i.stop_type from public.courier_route_batch_items i
 where i.batch_id=p_batch_id and i.delivery_request_id=p_request_id limit 1 $$;

insert into auth.users values
 ('00000000-0000-4000-8000-000000000001'),
 ('00000000-0000-4000-8000-000000000002'),
 ('00000000-0000-4000-8000-000000000003');
insert into public.organizations values('10000000-0000-4000-8000-000000000001','delivery_company');
insert into public.memberships values('10000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000002');
insert into public.platform_courier_profiles values('00000000-0000-4000-8000-000000000001','approved');
insert into public.service_requests values
 ('20000000-0000-4000-8000-000000000001',null),
 ('20000000-0000-4000-8000-000000000002',null),
 ('20000000-0000-4000-8000-000000000003',null),
 ('20000000-0000-4000-8000-000000000004',null);
insert into public.delivery_route_details values
 ('20000000-0000-4000-8000-000000000001','in_city','استلام 1',30.1,31.1,'تسليم 1',30.2,31.2),
 ('20000000-0000-4000-8000-000000000002','in_city','استلام 2',30.3,31.3,'تسليم 2',30.4,31.4),
 ('20000000-0000-4000-8000-000000000003','in_city','استلام 3',30.5,31.5,'تسليم 3',30.6,31.6),
 ('20000000-0000-4000-8000-000000000004','in_city','استلام 4',30.7,31.7,'تسليم 4',30.8,31.8);
insert into public.platform_delivery_assignments values
 ('30000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000001','accepted'),
 ('30000000-0000-4000-8000-000000000002','20000000-0000-4000-8000-000000000002','00000000-0000-4000-8000-000000000001','accepted');
insert into public.delivery_courier_assignments values
 ('40000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000003','00000000-0000-4000-8000-000000000002','10000000-0000-4000-8000-000000000001','accepted'),
 ('40000000-0000-4000-8000-000000000002','20000000-0000-4000-8000-000000000004','00000000-0000-4000-8000-000000000002','10000000-0000-4000-8000-000000000001','accepted');

set role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000001',false);
do $$
declare x jsonb;v_batch uuid;
begin
 x:=public.create_courier_route_batch(
  'platform',null,
  array['20000000-0000-4000-8000-000000000001'::uuid,'20000000-0000-4000-8000-000000000002'::uuid],
  '[{"delivery_request_id":"20000000-0000-4000-8000-000000000001","stop_type":"pickup"},{"delivery_request_id":"20000000-0000-4000-8000-000000000002","stop_type":"pickup"}]'::jsonb,
  4.25,900,'{"type":"LineString","coordinates":[[31.1,30.1],[31.3,30.3]]}'::jsonb,'platform-batch-key-0001'
 );
 v_batch:=(x->>'batch_id')::uuid;
 if x->>'status'<>'active' or jsonb_array_length(x->'stop_snapshot')<>2 then
  raise exception 'platform route batch was not created with both tasks';
 end if;
 if ((x->'stop_snapshot'->0->>'latitude')::numeric)<>30.1 then
  raise exception 'route batch must store server-verified pickup coordinates';
 end if;
 x:=public.create_courier_route_batch(
  'platform',null,
  array['20000000-0000-4000-8000-000000000001'::uuid,'20000000-0000-4000-8000-000000000002'::uuid],
  '[{"delivery_request_id":"20000000-0000-4000-8000-000000000001","stop_type":"pickup"},{"delivery_request_id":"20000000-0000-4000-8000-000000000002","stop_type":"pickup"}]'::jsonb,
  4.25,900,'{"type":"LineString","coordinates":[[31.1,30.1],[31.3,30.3]]}'::jsonb,'platform-batch-key-0001'
 );
 if (x->>'batch_id')::uuid<>v_batch or x->>'idempotent_replay'<>'true' then
  raise exception 'same idempotency key should return the original route batch';
 end if;
 begin
  perform public.create_courier_route_batch(
   'platform',null,
   array['20000000-0000-4000-8000-000000000001'::uuid,'20000000-0000-4000-8000-000000000002'::uuid],
   '[{"delivery_request_id":"20000000-0000-4000-8000-000000000001","stop_type":"dropoff"},{"delivery_request_id":"20000000-0000-4000-8000-000000000002","stop_type":"pickup"}]'::jsonb,
   4.25,900,'{"type":"LineString","coordinates":[[31.1,30.1],[31.3,30.3]]}'::jsonb,'platform-batch-key-0002'
  );
  raise exception 'customer dropoff was unexpectedly allowed before pickup';
 exception when sqlstate '42501' then null;
 end;
end $$;

reset role;
update public.platform_delivery_assignments set status='picked_up'
where id='30000000-0000-4000-8000-000000000001';
set role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000001',false);
do $$
declare x jsonb;v_batch uuid;
begin
 if public.test_route_batch_status_for_assignment('30000000-0000-4000-8000-000000000001')<>'needs_replan' then
  raise exception 'route batch should require recalculation after pickup';
 end if;

 x:=public.create_courier_route_batch(
  'platform',null,
  array['20000000-0000-4000-8000-000000000001'::uuid,'20000000-0000-4000-8000-000000000002'::uuid],
  '[{"delivery_request_id":"20000000-0000-4000-8000-000000000001","stop_type":"dropoff"},{"delivery_request_id":"20000000-0000-4000-8000-000000000002","stop_type":"pickup"}]'::jsonb,
  5.50,1000,'{"type":"LineString","coordinates":[[31.2,30.2],[31.3,30.3]]}'::jsonb,'platform-batch-key-0003'
 );
 v_batch:=(x->>'batch_id')::uuid;
 if public.test_route_batch_stop_type(v_batch,'20000000-0000-4000-8000-000000000001')<>'dropoff' then
  raise exception 'replanned route must use customer dropoff after pickup';
 end if;
end $$;

reset role;
update public.platform_delivery_assignments set status='delivered'
where id='30000000-0000-4000-8000-000000000001';
update public.platform_delivery_assignments set status='picked_up'
where id='30000000-0000-4000-8000-000000000002';
update public.platform_delivery_assignments set status='delivered'
where id='30000000-0000-4000-8000-000000000002';

set role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000001',false);
do $$
begin
 if public.test_route_batch_status_for_assignment('30000000-0000-4000-8000-000000000001')<>'completed' then
  raise exception 'route batch must complete when both tasks are delivered';
 end if;
end $$;

select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000002',false);
do $$
begin
 begin
  perform public.create_courier_route_batch(
   'platform',null,
   array['20000000-0000-4000-8000-000000000001'::uuid,'20000000-0000-4000-8000-000000000002'::uuid],
   '[{"delivery_request_id":"20000000-0000-4000-8000-000000000001","stop_type":"dropoff"},{"delivery_request_id":"20000000-0000-4000-8000-000000000002","stop_type":"dropoff"}]'::jsonb,
   5.50,1000,'{"type":"LineString","coordinates":[[31.2,30.2],[31.3,30.3]]}'::jsonb,'other-user-batch-001'
  );
  raise exception 'different courier unexpectedly created a route batch for another courier tasks';
 exception when insufficient_privilege then null;
 end;
end $$;

reset role;
set role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000002',false);
do $$
declare x jsonb;
begin
 x:=public.create_courier_route_batch(
  'company','10000000-0000-4000-8000-000000000001',
  array['20000000-0000-4000-8000-000000000003'::uuid,'20000000-0000-4000-8000-000000000004'::uuid],
  '[{"delivery_request_id":"20000000-0000-4000-8000-000000000003","stop_type":"pickup"},{"delivery_request_id":"20000000-0000-4000-8000-000000000004","stop_type":"pickup"}]'::jsonb,
  8.2,1200,'{"type":"LineString","coordinates":[[31.5,30.5],[31.7,30.7]]}'::jsonb,'company-batch-key-001'
 );
 if x->>'status'<>'active' then raise exception 'company courier route batch creation failed'; end if;
end $$;
\echo 'Courier route batch lifecycle tests passed.'
