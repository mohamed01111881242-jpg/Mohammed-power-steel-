-- Isolated PostgreSQL contract tests for customer live delivery tracking.
-- This fixture is disposable CI-only and never connects to Supabase production.

create role anon nologin;
create role authenticated nologin;
create schema auth;
create schema private;

create or replace function auth.uid()
returns uuid
language sql
stable
as $$
  select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid
$$;

create table public.organizations (
  id uuid primary key,
  name text not null,
  account_type text not null
);
create table public.service_requests (
  id uuid primary key,
  request_type text not null,
  created_by uuid not null,
  targeted_provider_organization_id uuid,
  parent_request_id uuid,
  delivery_fee_egp numeric(12,2),
  status text not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create table public.restaurant_order_operations (
  request_id uuid not null,
  restaurant_organization_id uuid not null,
  status text not null,
  prep_minutes integer,
  stage_started_at timestamptz
);
create table public.restaurant_external_delivery_dispatch (
  delivery_request_id uuid not null,
  status text not null
);
create table public.platform_delivery_assignments (
  delivery_request_id uuid not null,
  courier_user_id uuid not null,
  status text not null,
  updated_at timestamptz not null default now()
);
create table public.delivery_courier_assignments (
  delivery_request_id uuid not null,
  provider_organization_id uuid not null,
  courier_user_id uuid not null,
  status text not null,
  updated_at timestamptz not null default now()
);
create table public.platform_courier_profiles (
  user_id uuid not null,
  display_name text
);
create table public.delivery_courier_profiles (
  organization_id uuid not null,
  courier_user_id uuid not null,
  display_name text
);
create table public.profiles (
  id uuid primary key,
  full_name text
);
create table public.platform_courier_presence (
  user_id uuid not null,
  current_latitude double precision,
  current_longitude double precision,
  last_seen_at timestamptz
);
create table public.delivery_courier_presence (
  organization_id uuid not null,
  user_id uuid not null,
  current_latitude double precision,
  current_longitude double precision,
  last_seen_at timestamptz
);

\i supabase/migrations/20261231190000_maaref_customer_live_delivery_tracking.sql

insert into public.organizations(id,name,account_type) values
 ('00000000-0000-0000-0000-000000000101','مطعم اختبار','restaurant'),
 ('00000000-0000-0000-0000-000000000102','شركة توصيل اختبار','delivery_company');

insert into public.service_requests(id,request_type,created_by,targeted_provider_organization_id,status)
values
 ('00000000-0000-0000-0000-000000000201','food_order','00000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000101','open'),
 ('00000000-0000-0000-0000-000000000202','food_order','00000000-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000101','open');

insert into public.restaurant_order_operations(request_id,restaurant_organization_id,status,prep_minutes,stage_started_at)
values ('00000000-0000-0000-0000-000000000201','00000000-0000-0000-0000-000000000101','preparing',20,now());

insert into public.service_requests(id,request_type,created_by,parent_request_id,delivery_fee_egp,status)
values
 ('00000000-0000-0000-0000-000000000301','delivery','00000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000201',28,'open'),
 ('00000000-0000-0000-0000-000000000302','delivery','00000000-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000202',null,'open');

-- An offered assignment must not reveal the courier's position.
insert into public.platform_delivery_assignments(delivery_request_id,courier_user_id,status)
values ('00000000-0000-0000-0000-000000000301','00000000-0000-0000-0000-000000000401','offered');
insert into public.platform_courier_presence(user_id,current_latitude,current_longitude,last_seen_at)
values ('00000000-0000-0000-0000-000000000401',30.123,31.456,now());

set role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',false);

do $assert$
declare
  v record;
begin
  select * into v from public.list_customer_food_order_delivery_progress_v2(array['00000000-0000-0000-0000-000000000201'::uuid]);
  if v.request_id is null then raise exception 'owner cannot see own food order'; end if;
  if v.courier_latitude is not null or v.courier_longitude is not null then
    raise exception 'location leaked before courier acceptance';
  end if;
  if v.delivery_state <> 'offered' then raise exception 'unexpected pre-acceptance state: %',v.delivery_state; end if;

  if exists(select 1 from public.list_customer_food_order_delivery_progress_v2(array['00000000-0000-0000-0000-000000000202'::uuid])) then
    raise exception 'customer can read another customer order';
  end if;
end $assert$;

-- A food order without an approved delivery quote must show the approval gate, not an offer.
do $assert$
declare v record;
begin
 select * into v from public.list_customer_food_order_delivery_progress_v2(array['00000000-0000-0000-0000-000000000202'::uuid]);
 if v.delivery_state <> 'awaiting_customer_quote' then
  raise exception 'unapproved food delivery must await customer quote, got %',v.delivery_state;
 end if;
end $assert$;

-- Fixture mutations run as the database owner, never as the authenticated customer.
reset role;
-- Acceptance unlocks only a fresh, valid location from the matching platform presence source.
update public.platform_delivery_assignments
set status='accepted',updated_at=now()
where delivery_request_id='00000000-0000-0000-0000-000000000301';
set role authenticated;
do $assert$
declare v record;
begin
  select * into v from public.list_customer_food_order_delivery_progress_v2(array['00000000-0000-0000-0000-000000000201'::uuid]);
  if v.courier_source <> 'platform' or v.courier_latitude <> 30.123 or v.courier_longitude <> 31.456 then
    raise exception 'accepted platform courier location not exposed correctly';
  end if;
end $assert$;

-- Stale and future timestamps must be hidden.
reset role;
update public.platform_courier_presence set last_seen_at=now()-interval '3 minutes';
set role authenticated;
do $assert$
declare v record;
begin
  select * into v from public.list_customer_food_order_delivery_progress_v2(array['00000000-0000-0000-0000-000000000201'::uuid]);
  if v.courier_latitude is not null then raise exception 'stale courier location was exposed'; end if;
end $assert$;
reset role;
update public.platform_courier_presence set last_seen_at=now()+interval '1 minute';
set role authenticated;
do $assert$
declare v record;
begin
  select * into v from public.list_customer_food_order_delivery_progress_v2(array['00000000-0000-0000-0000-000000000201'::uuid]);
  if v.courier_latitude is not null then raise exception 'future courier location was exposed'; end if;
end $assert$;

-- Terminal delivery states must hide location even when presence is fresh.
reset role;
update public.platform_courier_presence set last_seen_at=now();
update public.service_requests set status='completed',updated_at=now()
where id='00000000-0000-0000-0000-000000000301';
set role authenticated;
do $assert$
declare v record;
begin
  select * into v from public.list_customer_food_order_delivery_progress_v2(array['00000000-0000-0000-0000-000000000201'::uuid]);
  if v.courier_latitude is not null then raise exception 'location exposed after delivery completion'; end if;
  if v.delivery_state <> 'delivered' then raise exception 'terminal delivery state not returned'; end if;
end $assert$;

-- A company courier must read only company presence, never a platform courier's point.
reset role;
update public.service_requests set status='open' where id='00000000-0000-0000-0000-000000000301';
delete from public.platform_delivery_assignments where delivery_request_id='00000000-0000-0000-0000-000000000301';
insert into public.delivery_courier_assignments(delivery_request_id,provider_organization_id,courier_user_id,status)
values ('00000000-0000-0000-0000-000000000301','00000000-0000-0000-0000-000000000102','00000000-0000-0000-0000-000000000402','accepted');
insert into public.delivery_courier_profiles(organization_id,courier_user_id,display_name)
values ('00000000-0000-0000-0000-000000000102','00000000-0000-0000-0000-000000000402','مندوب الشركة');
insert into public.delivery_courier_presence(organization_id,user_id,current_latitude,current_longitude,last_seen_at)
values ('00000000-0000-0000-0000-000000000102','00000000-0000-0000-0000-000000000402',30.222,31.555,now());
set role authenticated;
do $assert$
declare v record;
begin
  select * into v from public.list_customer_food_order_delivery_progress_v2(array['00000000-0000-0000-0000-000000000201'::uuid]);
  if v.courier_source <> 'company' or v.courier_latitude <> 30.222 or v.courier_longitude <> 31.555 then
    raise exception 'company courier source isolation failed';
  end if;
end $assert$;

set role anon;
do $assert$
begin
  begin
    perform * from public.list_customer_food_order_delivery_progress_v2(array['00000000-0000-0000-0000-000000000201'::uuid]);
    raise exception 'anonymous call unexpectedly succeeded';
  exception when insufficient_privilege then
    null;
  end;
end $assert$;
reset role;

\echo 'Maaref live tracking PostgreSQL integration contract tests passed.'
