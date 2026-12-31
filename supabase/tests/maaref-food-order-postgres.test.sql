-- Full isolated PostgreSQL integration fixture for the Maaref food-order domain.
-- CI-only disposable database. Never run against a connected Supabase project.

do $roles$ begin create role anon nologin; exception when duplicate_object then null; end $roles$;
do $roles$ begin create role authenticated nologin; exception when duplicate_object then null; end $roles$;
do $roles$ begin create role service_role nologin; exception when duplicate_object then null; end $roles$;
create schema auth;
create schema private;

create table auth.users (id uuid primary key);
create or replace function auth.uid()
returns uuid language sql stable
as $auth$ select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $auth$;
grant usage on schema auth to anon, authenticated;
grant execute on function auth.uid() to public;

create table public.organizations (
  id uuid primary key,
  name text not null,
  account_type text not null,
  is_listed boolean not null default true,
  city text,
  created_at timestamptz not null default now()
);
create table private.test_org_memberships (
  user_id uuid not null,
  organization_id uuid not null,
  member_role text not null,
  primary key (user_id, organization_id, member_role)
);
create or replace function private.is_org_member(p_org uuid)
returns boolean language sql stable security definer set search_path=''
as $block$
  select exists (
    select 1 from private.test_org_memberships m
    where m.organization_id=p_org and m.user_id=(select auth.uid())
  )
$block$;
create or replace function private.has_org_role(p_org uuid,p_roles text[])
returns boolean language sql stable security definer set search_path=''
as $block$
  select exists (
    select 1 from private.test_org_memberships m
    where m.organization_id=p_org and m.user_id=(select auth.uid())
      and m.member_role=any(p_roles)
  )
$block$;
create or replace function public.platform_feature_is_enabled(p_key text)
returns boolean language sql stable as $block$ select p_key='delivery_orders' $block$;
create or replace function public.set_updated_at()
returns trigger language plpgsql as $block$
begin new.updated_at=now(); return new; end $block$;

create table public.service_requests (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  created_by uuid not null,
  request_type text not null,
  title text not null,
  details text,
  city text,
  status text not null,
  is_public boolean not null default false,
  targeted_provider_organization_id uuid,
  parent_request_id uuid,
  delivery_fee_egp numeric(12,2),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create table public.delivery_handoff_details (
  request_id uuid primary key references public.service_requests(id) on delete cascade,
  contact_name text not null,
  contact_phone text not null,
  dropoff_address text not null,
  dropoff_latitude double precision not null,
  dropoff_longitude double precision not null,
  dropoff_city text,
  updated_at timestamptz not null default now()
);
create table public.restaurant_menu_items (
  id uuid primary key,
  organization_id uuid not null references public.organizations(id),
  name text not null,
  price_egp numeric(12,2) not null,
  is_available boolean not null default true,
  addons jsonb not null default '[]',
  price_options jsonb not null default '[]',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create table public.restaurant_order_items (
  id uuid primary key default gen_random_uuid(),
  request_id uuid not null references public.service_requests(id) on delete cascade,
  restaurant_organization_id uuid not null,
  menu_item_id uuid not null,
  item_name text not null,
  variant_name text not null,
  quantity integer not null,
  unit_price_egp numeric(12,2) not null,
  addons jsonb not null,
  extras_total_egp numeric(12,2) not null,
  line_total_egp numeric(12,2) not null,
  created_at timestamptz not null default now()
);
create table public.restaurant_order_operations (
  request_id uuid primary key references public.service_requests(id) on delete cascade,
  restaurant_organization_id uuid not null,
  status text not null,
  prep_minutes integer not null default 20,
  kitchen_note text not null default '',
  updated_by uuid,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- Supporting relations referenced by the atomic order progress SQL contract.
create table public.restaurant_external_delivery_dispatch (
  delivery_request_id uuid not null,
  restaurant_organization_id uuid,
  delivery_organization_id uuid,
  partner_priority integer,
  status text not null,
  responded_at timestamptz,
  response_notes text,
  updated_at timestamptz not null default now(),
  primary key(delivery_request_id,delivery_organization_id)
);
create table public.delivery_coverage_areas (
  organization_id uuid not null, city text not null, is_active boolean not null default true
);
create table public.restaurant_delivery_partners (
  restaurant_organization_id uuid not null, delivery_organization_id uuid not null,
  priority integer not null default 1, is_active boolean not null default true
);
create table public.delivery_route_details (
  delivery_request_id uuid primary key,
  created_by uuid,
  trip_type text not null,
  pickup_address text not null,
  pickup_latitude double precision not null,
  pickup_longitude double precision not null,
  dropoff_address text not null,
  dropoff_latitude double precision not null,
  dropoff_longitude double precision not null,
  dropoff_city text,
  road_distance_meters bigint,
  road_duration_seconds integer,
  route_geometry jsonb,
  route_provider text,
  quoted_delivery_fee_egp numeric,
  pricing_rule_id uuid,
  quote_created_at timestamptz,
  quote_expires_at timestamptz,
  customer_approved_quote_id uuid,
  updated_at timestamptz not null default now()
);
create table public.delivery_route_quotes (
  id uuid primary key default gen_random_uuid(),
  delivery_request_id uuid not null,
  organization_id uuid,
  pricing_rule_id uuid not null,
  road_distance_km numeric not null,
  delivery_fee_egp numeric not null,
  quote_created_at timestamptz not null default now(),
  quote_expires_at timestamptz not null,
  approval_token uuid not null default gen_random_uuid(),
  updated_at timestamptz not null default now()
);
create unique index delivery_route_quotes_global_uidx on public.delivery_route_quotes(delivery_request_id) where organization_id is null;
create unique index delivery_route_quotes_company_uidx on public.delivery_route_quotes(delivery_request_id,organization_id) where organization_id is not null;
create table public.delivery_pricing_rules (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid,
  trip_type text not null,
  base_fee_egp numeric not null default 0,
  price_per_km_egp numeric not null,
  minimum_fee_egp numeric not null default 0,
  is_active boolean not null default true,
  effective_from timestamptz not null default now(),
  created_by uuid,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create table public.test_food_dispatch_calls (
  delivery_request_id uuid primary key,
  dispatch_count integer not null default 1
);
create or replace function private.dispatch_ready_restaurant_food_order(p_delivery_request_id uuid)
returns jsonb language plpgsql security definer set search_path=''
as $dispatch_test$
begin
 insert into public.test_food_dispatch_calls(delivery_request_id,dispatch_count)
 values(p_delivery_request_id,1)
 on conflict(delivery_request_id) do nothing;
 return jsonb_build_object('state',case when found then 'offered' else 'waiting' end);
end;
$dispatch_test$;
create table public.platform_delivery_assignments (
  delivery_request_id uuid not null, courier_user_id uuid not null,
  status text not null, updated_at timestamptz not null default now()
);
create table public.platform_courier_profiles (user_id uuid, display_name text);
create table public.profiles (id uuid primary key, full_name text);
create table public.delivery_courier_assignments (
  delivery_request_id uuid not null, provider_organization_id uuid not null,
  courier_user_id uuid not null, status text not null,
  updated_at timestamptz not null default now()
);
create table public.delivery_courier_profiles (
  organization_id uuid, courier_user_id uuid, display_name text
);

\i supabase/migrations/20261231180000_maaref_food_order_domain_foundation.sql
create table public.test_dispatch_invocations (
  food_order_request_id uuid primary key,
  delivery_request_id uuid not null
);
create or replace function public.create_restaurant_food_order_delivery_request(
  p_restaurant_organization_id uuid,p_food_order_request_id uuid,p_title text,
  p_pickup_address text,p_pickup_latitude double precision,p_pickup_longitude double precision,
  p_pickup_accuracy_m double precision,p_ready_at timestamptz,p_dropoff_city text,p_notes text default null
)
returns uuid language plpgsql security definer set search_path=''
as $test_dispatch$
declare v_delivery_id uuid;
begin
 if (select auth.uid()) is null or not private.has_org_role(p_restaurant_organization_id,array['owner','admin','manager']) then
  raise exception 'Restaurant manager access required';
 end if;
 if p_pickup_accuracy_m is null or p_pickup_accuracy_m<0 or p_pickup_accuracy_m>100 then
  raise exception 'Complete pickup address, accurate GPS (100m or better), ready time and customer delivery city are required';
 end if;
 select delivery_request_id into v_delivery_id from public.test_dispatch_invocations where food_order_request_id=p_food_order_request_id;
 if v_delivery_id is null then
  insert into public.service_requests(organization_id,created_by,request_type,title,details,city,status,is_public,parent_request_id)
  values(p_restaurant_organization_id,(select auth.uid()),'delivery',p_title,coalesce(p_notes,''),p_dropoff_city,'open',false,p_food_order_request_id)
  returning id into v_delivery_id;
  insert into public.test_dispatch_invocations values(p_food_order_request_id,v_delivery_id);
  insert into public.delivery_route_details(
   delivery_request_id,created_by,trip_type,pickup_address,pickup_latitude,pickup_longitude,
   dropoff_address,dropoff_latitude,dropoff_longitude,dropoff_city
  )
  select v_delivery_id,(select auth.uid()),'in_city','المطعم',30.1,31.1,
   h.dropoff_address,h.dropoff_latitude,h.dropoff_longitude,h.dropoff_city
  from public.delivery_handoff_details h where h.request_id=p_food_order_request_id
  on conflict(delivery_request_id) do nothing;
 end if;
 return v_delivery_id;
end;
$test_dispatch$;

\i supabase/migrations/20261231210000_maaref_food_order_ready_dispatch_atomic.sql
\i supabase/migrations/20261231220000_maaref_food_order_delivery_quote_approval.sql

-- Test-only SECURITY DEFINER inspectors keep assertions privileged without granting
-- customers broad SELECT access to restaurant items or private reservation ledgers.
create or replace function public.test_food_order_request_id(p_key uuid)
returns uuid language sql stable security definer set search_path=''
as $inspect$
 select request_id from private.food_order_idempotency
 where idempotency_key=p_key order by created_at desc limit 1
$inspect$;
create or replace function public.test_food_order_metrics(
 p_request_id uuid,p_menu_item_id uuid,p_variant_name text
)
returns table(order_count bigint,food_total numeric,stock integer,reservation_count bigint)
language sql stable security definer set search_path=''
as $inspect$
 select
  (select count(*) from public.service_requests where request_type='food_order'),
  (select coalesce(sum(i.line_total_egp),0)::numeric from public.restaurant_order_items i where i.request_id=p_request_id),
  (select i.quantity_on_hand from public.restaurant_menu_item_inventory i where i.menu_item_id=p_menu_item_id and i.variant_name=p_variant_name),
  (select count(*) from private.restaurant_order_inventory_reservations r where r.request_id=p_request_id)
$inspect$;
create or replace function public.test_food_order_rejection_audited(p_request_id uuid)
returns boolean language sql stable security definer set search_path=''
as $inspect$
 select exists(
  select 1 from public.restaurant_order_stage_events
  where request_id=p_request_id and to_status='rejected' and reason='المطعم مغلق'
 )
$inspect$;

create or replace function public.test_food_delivery_quote_id(p_order_id uuid)
returns uuid language sql stable security definer set search_path=''
as $inspect$
 select q.id from public.delivery_route_quotes q
 join public.service_requests d on d.id=q.delivery_request_id
 where d.parent_request_id=p_order_id and d.request_type='delivery'
 order by q.updated_at desc limit 1
$inspect$;

create or replace function public.test_food_delivery_quote_token(p_order_id uuid)
returns uuid language sql stable security definer set search_path=''
as $inspect$
 select q.approval_token from public.delivery_route_quotes q
 join public.service_requests d on d.id=q.delivery_request_id
 where d.parent_request_id=p_order_id and d.request_type='delivery'
 order by q.updated_at desc limit 1
$inspect$;

create or replace function public.test_food_delivery_quote_metrics(p_order_id uuid)
returns table(delivery_fee numeric,approved_quote_id uuid,dispatch_count bigint,partner_count bigint)
language sql stable security definer set search_path=''
as $inspect$
 select
  (select d.delivery_fee_egp from public.service_requests d where d.parent_request_id=p_order_id and d.request_type='delivery' order by d.created_at desc limit 1),
  (select rd.customer_approved_quote_id from public.delivery_route_details rd join public.service_requests d on d.id=rd.delivery_request_id where d.parent_request_id=p_order_id and d.request_type='delivery' order by d.created_at desc limit 1),
  (select count(*) from public.test_food_dispatch_calls x join public.service_requests d on d.id=x.delivery_request_id where d.parent_request_id=p_order_id),
  (select count(*) from public.restaurant_external_delivery_dispatch x join public.service_requests d on d.id=x.delivery_request_id where d.parent_request_id=p_order_id)
$inspect$;

create or replace function public.test_food_order_dispatch_metrics(p_request_id uuid)
returns table(stage_status text,dispatch_count bigint,delivery_count bigint)
language sql stable security definer set search_path=''
as $inspect$
 select
  (select status from public.restaurant_order_operations where request_id=p_request_id),
  (select count(*) from public.test_dispatch_invocations where food_order_request_id=p_request_id),
  (select count(*) from public.service_requests where parent_request_id=p_request_id and request_type='delivery')
$inspect$;


insert into auth.users(id) values
 ('00000000-0000-4000-8000-000000000001'),
 ('00000000-0000-4000-8000-000000000002'),
 ('00000000-0000-4000-8000-000000000003');
insert into public.organizations(id,name,account_type,is_listed,city) values
 ('00000000-0000-4000-8000-000000000101','عميل الاختبار الأول','customer',true,'العبور'),
 ('00000000-0000-4000-8000-000000000102','عميل الاختبار الثاني','customer',true,'العبور'),
 ('00000000-0000-4000-8000-000000000201','مطعم الاختبار','restaurant',true,'العبور');
insert into private.test_org_memberships values
 ('00000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000101','owner'),
 ('00000000-0000-4000-8000-000000000002','00000000-0000-4000-8000-000000000102','owner'),
 ('00000000-0000-4000-8000-000000000003','00000000-0000-4000-8000-000000000201','owner'),
 ('00000000-0000-4000-8000-000000000003','00000000-0000-4000-8000-000000000201','admin'),
 ('00000000-0000-4000-8000-000000000003','00000000-0000-4000-8000-000000000201','manager');

insert into public.restaurant_menu_items(id,organization_id,name,price_egp,is_available,addons,price_options)
values (
 '00000000-0000-4000-8000-000000000301','00000000-0000-4000-8000-000000000201',
 'وجبة اختبار',85,true,
 '[{"name":"صوص","price":10},{"name":"جبنة","price":15}]'::jsonb,
 '[{"name":"كبير","price":100},{"name":"صغير","price":70}]'::jsonb
);
insert into public.restaurant_menu_item_inventory(
 menu_item_id,restaurant_organization_id,variant_name,track_inventory,quantity_on_hand,is_available
) values (
 '00000000-0000-4000-8000-000000000301','00000000-0000-4000-8000-000000000201',
 'كبير',true,10,true
);

-- Customer creates an order; all prices are recalculated from the restaurant menu.
set role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000001',false);
do $block$
declare
 v_order uuid;
 v_repeat uuid;
 v_metrics record;
begin
 v_order:=public.create_food_order_atomic_v2(
  '10000000-0000-4000-8000-000000000001',
  '00000000-0000-4000-8000-000000000101',
  '00000000-0000-4000-8000-000000000201',
  'عميل الاختبار','01012345678','شارع الاختبار، عمارة 1',30.123,31.456,'العبور',
  '[{"menu_item_id":"00000000-0000-4000-8000-000000000301","quantity":2,"variant_name":"كبير","addons":["صوص"]}]'::jsonb,
  'بدون بصل'
 );
 v_repeat:=public.create_food_order_atomic_v2(
  '10000000-0000-4000-8000-000000000001',
  '00000000-0000-4000-8000-000000000101',
  '00000000-0000-4000-8000-000000000201',
  'عميل الاختبار','01012345678','شارع الاختبار، عمارة 1',30.123,31.456,'العبور',
  '[{"menu_item_id":"00000000-0000-4000-8000-000000000301","quantity":2,"variant_name":"كبير","addons":["صوص"]}]'::jsonb,
  'بدون بصل'
 );
 if v_order<>v_repeat then raise exception 'Idempotent retry returned a different request'; end if;
 select * into v_metrics from public.test_food_order_metrics(v_order,'00000000-0000-4000-8000-000000000301','كبير');
 if v_metrics.food_total<>220 then raise exception 'Server price calculation mismatch: %',v_metrics.food_total; end if;
 if v_metrics.stock<>8 then raise exception 'Inventory was not reserved exactly once: %',v_metrics.stock; end if;
 if v_metrics.order_count<>1 then raise exception 'Idempotent retry created a duplicate food order'; end if;
 if v_metrics.reservation_count<>1 then raise exception 'Inventory reservation was not recorded exactly once'; end if;
end $block$;

-- A reused idempotency key with a different payload must fail closed.
do $block$
begin
 begin
  perform public.create_food_order_atomic_v2(
   '10000000-0000-4000-8000-000000000001',
   '00000000-0000-4000-8000-000000000101',
   '00000000-0000-4000-8000-000000000201',
   'عميل الاختبار','01012345678','شارع الاختبار، عمارة 1',30.123,31.456,'العبور',
   '[{"menu_item_id":"00000000-0000-4000-8000-000000000301","quantity":3,"variant_name":"كبير","addons":["صوص"]}]'::jsonb,
   'بدون بصل'
  );
  raise exception 'Changed payload unexpectedly reused an idempotency key';
 exception when others then
  if sqlerrm='Changed payload unexpectedly reused an idempotency key' then raise; end if;
  if position('idempotency key' in sqlerrm)=0 then raise; end if;
 end;
end $block$;

-- Malformed UUID, invalid quantity, invalid add-on and insufficient stock roll back every write.
do $block$
declare v_before record; v_after record;
begin
 select * into v_before from public.test_food_order_metrics(null,'00000000-0000-4000-8000-000000000301','كبير');
 begin
  perform public.create_food_order_atomic_v2(
   '10000000-0000-4000-8000-000000000002',
   '00000000-0000-4000-8000-000000000101','00000000-0000-4000-8000-000000000201',
   'عميل الاختبار','01012345678','عنوان',30,31,'العبور',
   '[{"menu_item_id":"not-a-uuid","quantity":1}]'::jsonb,null);
  raise exception 'Malformed UUID unexpectedly accepted';
 exception when others then
  if sqlerrm='Malformed UUID unexpectedly accepted' then raise; end if;
 end;
 begin
  perform public.create_food_order_atomic_v2(
   '10000000-0000-4000-8000-000000000003',
   '00000000-0000-4000-8000-000000000101','00000000-0000-4000-8000-000000000201',
   'عميل الاختبار','01012345678','عنوان',30,31,'العبور',
   '[{"menu_item_id":"00000000-0000-4000-8000-000000000301","quantity":0}]'::jsonb,null);
  raise exception 'Zero quantity unexpectedly accepted';
 exception when others then
  if sqlerrm='Zero quantity unexpectedly accepted' then raise; end if;
 end;
 begin
  perform public.create_food_order_atomic_v2(
   '10000000-0000-4000-8000-000000000004',
   '00000000-0000-4000-8000-000000000101','00000000-0000-4000-8000-000000000201',
   'عميل الاختبار','01012345678','عنوان',30,31,'العبور',
   '[{"menu_item_id":"00000000-0000-4000-8000-000000000301","quantity":1,"variant_name":"كبير","addons":["غير موجود"]}]'::jsonb,null);
  raise exception 'Unknown add-on unexpectedly accepted';
 exception when others then
  if sqlerrm='Unknown add-on unexpectedly accepted' then raise; end if;
 end;
 select * into v_after from public.test_food_order_metrics(null,'00000000-0000-4000-8000-000000000301','كبير');
 if v_after.order_count<>v_before.order_count then raise exception 'Invalid order payload left partial order rows'; end if;
 if v_after.stock<>8 then raise exception 'Invalid order payload changed inventory'; end if;
end $block$;

-- Stock exhaustion must reject the order without leaving parent rows or a reservation.
reset role;
update public.restaurant_menu_item_inventory
set quantity_on_hand=1
where menu_item_id='00000000-0000-4000-8000-000000000301' and variant_name='كبير';
set role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000001',false);
do $block$
declare v_before record; v_after record;
begin
 select * into v_before from public.test_food_order_metrics(null,'00000000-0000-4000-8000-000000000301','كبير');
 begin
  perform public.create_food_order_atomic_v2(
   '10000000-0000-4000-8000-000000000005',
   '00000000-0000-4000-8000-000000000101','00000000-0000-4000-8000-000000000201',
   'عميل الاختبار','01012345678','عنوان',30,31,'العبور',
   '[{"menu_item_id":"00000000-0000-4000-8000-000000000301","quantity":2,"variant_name":"كبير"}]'::jsonb,null);
  raise exception 'Insufficient stock unexpectedly accepted';
 exception when others then
  if sqlerrm='Insufficient stock unexpectedly accepted' then raise; end if;
  if position('Insufficient stock' in sqlerrm)=0 then raise; end if;
 end;
 select * into v_after from public.test_food_order_metrics(null,'00000000-0000-4000-8000-000000000301','كبير');
 if v_after.order_count<>v_before.order_count then raise exception 'Insufficient stock left a partial order'; end if;
end $block$;
reset role;
update public.restaurant_menu_item_inventory
set quantity_on_hand=8
where menu_item_id='00000000-0000-4000-8000-000000000301' and variant_name='كبير';
set role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000001',false);

-- Customer cancels before acceptance: inventory is restored exactly once.
do $block$
declare v_order uuid; v_metrics record;
begin
 v_order:=public.test_food_order_request_id('10000000-0000-4000-8000-000000000001');
 if not public.customer_cancel_pending_food_order(v_order,'تغيير العنوان') then
  raise exception 'Customer cancellation did not return success';
 end if;
 select * into v_metrics from public.test_food_order_metrics(v_order,'00000000-0000-4000-8000-000000000301','كبير');
 if v_metrics.stock<>10 then raise exception 'Customer cancellation did not restore stock: %',v_metrics.stock; end if;
 if v_metrics.reservation_count<>0 then raise exception 'Customer cancellation left a stock reservation'; end if;
end $block$;

-- A second customer cannot cancel the first customer's order.
reset role;
set role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000002',false);
do $block$
declare v_order uuid;
begin
 v_order:=public.test_food_order_request_id('10000000-0000-4000-8000-000000000001');
 begin
  perform public.customer_cancel_pending_food_order(v_order,'محاولة غير مصرح بها');
  raise exception 'Cross-customer cancellation unexpectedly succeeded';
 exception when others then
  if sqlerrm='Cross-customer cancellation unexpectedly succeeded' then raise; end if;
 end;
end $block$;

-- Customer address book: max 8, one default, owner isolation and default promotion.
reset role;
set role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000001',false);
do $block$
declare v_id uuid; v_second uuid; i integer; v_count integer;
begin
 v_id:=public.save_customer_delivery_address(null,'المنزل','عميل الاختبار','01012345678','العبور','شارع 1','1','2',30.1,31.1,true);
 v_second:=public.save_customer_delivery_address(null,'العمل','عميل الاختبار','01012345678','العبور','شارع 2','2','3',30.2,31.2,true);
 if (select count(*) from public.customer_delivery_addresses where user_id=auth.uid() and is_default)<>1 then
  raise exception 'Address book must maintain exactly one default address';
 end if;
 for i in 3..8 loop
  perform public.save_customer_delivery_address(null,'عنوان '||i,'عميل الاختبار','01012345678','العبور','شارع '||i,i::text,'',30.0+i/1000.0,31.0+i/1000.0,false);
 end loop;
 select count(*) into v_count from public.customer_delivery_addresses where user_id=auth.uid();
 if v_count<>8 then raise exception 'Address book did not save eight addresses'; end if;
 begin
  perform public.save_customer_delivery_address(null,'عنوان إضافي','عميل الاختبار','01012345678','العبور','شارع 9','9','',30.3,31.3,false);
  raise exception 'Ninth saved address unexpectedly accepted';
 exception when others then
  if sqlerrm='Ninth saved address unexpectedly accepted' then raise; end if;
  if position('maximum of eight' in sqlerrm)=0 then raise; end if;
 end;
 if not public.delete_customer_delivery_address(v_second) then raise exception 'Default address deletion failed'; end if;
 if (select count(*) from public.customer_delivery_addresses where user_id=auth.uid() and is_default)<>1 then
  raise exception 'Deleting the default address did not promote another address';
 end if;
end $block$;

-- A different account sees no saved addresses and cannot delete another account's address.
reset role;
set role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000002',false);
do $block$
declare v_count integer; v_other_id uuid;
begin
 select count(*) into v_count from public.customer_delivery_addresses;
 if v_count<>0 then raise exception 'RLS exposed another customer address'; end if;
 select id into v_other_id from public.customer_delivery_addresses limit 1;
 if public.delete_customer_delivery_address(v_other_id) then
  raise exception 'Cross-customer address deletion unexpectedly succeeded';
 end if;
end $block$;

-- Restaurant manager workflow and inventory release on rejection.
reset role;
set role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000001',false);
do $block$
declare v_order uuid;
begin
 v_order:=public.create_food_order_atomic_v2(
  '10000000-0000-4000-8000-000000000005',
  '00000000-0000-4000-8000-000000000101','00000000-0000-4000-8000-000000000201',
  'عميل الاختبار','01012345678','شارع الاختبار',30.123,31.456,'العبور',
  '[{"menu_item_id":"00000000-0000-4000-8000-000000000301","quantity":1,"variant_name":"كبير"}]'::jsonb,null
 );
end $block$;
reset role;
set role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000003',false);
do $block$
declare v_order uuid; v_delivery uuid; v_metrics record; v_dispatch_metrics record; v_state text;
begin
 v_order:=public.test_food_order_request_id('10000000-0000-4000-8000-000000000005');
 v_state:=public.update_restaurant_order_stage_v2('00000000-0000-4000-8000-000000000201',v_order,'confirmed',25,null,null);
 if v_state<>'confirmed' then raise exception 'Restaurant acceptance failed'; end if;
 v_state:=public.update_restaurant_order_stage_v2('00000000-0000-4000-8000-000000000201',v_order,'preparing',null,null,null);
 if v_state<>'preparing' then raise exception 'Restaurant preparation transition failed'; end if;
 -- Invalid pickup GPS must roll back the stage transition and keep its stock reservation.
 begin
  perform public.mark_restaurant_food_order_ready_and_prepare_delivery_v2(
   '00000000-0000-4000-8000-000000000201',v_order,null,null,
   'المطعم',30.1,31.1,101,now(),'العبور','اختبار فشل GPS');
  raise exception 'Invalid pickup GPS unexpectedly finalized ready state';
 exception when others then
  if sqlerrm='Invalid pickup GPS unexpectedly finalized ready state' then raise; end if;
  if position('accurate GPS' in sqlerrm)=0 then raise; end if;
 end;
 select * into v_dispatch_metrics from public.test_food_order_dispatch_metrics(v_order);
 if v_dispatch_metrics.stage_status<>'preparing' then
  raise exception 'Failed delivery creation left the food order in ready state';
 end if;
 select * into v_metrics from public.test_food_order_metrics(v_order,'00000000-0000-4000-8000-000000000301','كبير');
 if v_metrics.reservation_count<>1 or v_metrics.stock<>9 then
  raise exception 'Failed delivery creation did not roll back inventory commitment';
 end if;
 v_delivery:=public.mark_restaurant_food_order_ready_and_prepare_delivery_v2(
  '00000000-0000-4000-8000-000000000201',v_order,null,null,
  'المطعم',30.1,31.1,10,now(),'العبور','اختبار إنشاء المهمة');
 if v_delivery is null then raise exception 'Atomic ready-and-dispatch returned no delivery task'; end if;
 if public.mark_restaurant_food_order_ready_and_prepare_delivery_v2(
  '00000000-0000-4000-8000-000000000201',v_order,null,null,
  'المطعم',30.1,31.1,10,now(),'العبور','إعادة المحاولة')<>v_delivery then
  raise exception 'Retry created a second delivery task';
 end if;
 select * into v_dispatch_metrics from public.test_food_order_dispatch_metrics(v_order);
 if v_dispatch_metrics.dispatch_count<>1 then
  raise exception 'Courier dispatch was not idempotent';
 end if;
 if v_dispatch_metrics.delivery_count<>1 then
  raise exception 'Duplicate delivery task was created';
 end if;
 select * into v_dispatch_metrics from public.test_food_order_dispatch_metrics(v_order);
 if v_dispatch_metrics.stage_status<>'ready' then raise exception 'Atomic ready-and-dispatch did not persist the ready stage'; end if;
 select * into v_metrics from public.test_food_order_metrics(v_order,'00000000-0000-4000-8000-000000000301','كبير');
 if v_metrics.reservation_count<>0 then raise exception 'Ready order retained a stock reservation'; end if;
 if v_metrics.stock<>9 then raise exception 'Ready order did not commit inventory deduction: %',v_metrics.stock; end if;
 if (select count(*) from public.list_restaurant_orders_v2('00000000-0000-4000-8000-000000000201',80) where request_id=v_order)<>1 then
  raise exception 'Restaurant order queue did not return the order';
 end if;
 begin
  perform public.update_restaurant_order_stage_v2('00000000-0000-4000-8000-000000000201',v_order,'confirmed',null,null,null);
  raise exception 'Invalid backward order transition unexpectedly accepted';
 exception when others then
  if sqlerrm='Invalid backward order transition unexpectedly accepted' then raise; end if;
 end;
end $block$;

-- A ready food order must remain undispatched until the customer approves a server route quote.
reset role;
set role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000001',false);
do $block$
declare v_order uuid; v_metrics record;
begin
 v_order:=public.test_food_order_request_id('10000000-0000-4000-8000-000000000005');
 select * into v_metrics from public.test_food_delivery_quote_metrics(v_order);
 if v_metrics.delivery_fee is not null or v_metrics.dispatch_count<>0 then
  raise exception 'Food delivery dispatched or charged before customer quote approval';
 end if;
end $block$;

-- Simulate a trusted server route quote and prove recalculation rotates the quote identity.
reset role;
do $quote$
declare v_order uuid; v_delivery uuid; v_first uuid; v_current uuid; v_expiry timestamptz:=now()+interval '15 minutes';
begin
 v_order:=public.test_food_order_request_id('10000000-0000-4000-8000-000000000005');
 select d.id into v_delivery from public.service_requests d where d.parent_request_id=v_order and d.request_type='delivery' limit 1;
 insert into public.delivery_pricing_rules(id,organization_id,trip_type,base_fee_egp,price_per_km_egp,minimum_fee_egp,is_active)
 values('30000000-0000-4000-8000-000000000001',null,'in_city',0,8,0,true);
 v_first:=public.save_customer_food_delivery_route_quote(v_delivery,null,'30000000-0000-4000-8000-000000000001',3.5,28,v_expiry);
 v_current:=public.save_customer_food_delivery_route_quote(v_delivery,null,'30000000-0000-4000-8000-000000000001',3.5,28,v_expiry);
 if v_first=v_current then raise exception 'Recalculated delivery quote reused a stale quote id'; end if;
 perform set_config('test.old_delivery_quote_token',v_first::text,false);
 perform set_config('test.current_delivery_quote_token',v_current::text,false);
 update public.delivery_route_details
 set road_distance_meters=3500,road_duration_seconds=600,route_provider='osrm',
  route_geometry='{"type":"LineString","coordinates":[]}'::jsonb,
  quoted_delivery_fee_egp=28,pricing_rule_id='30000000-0000-4000-8000-000000000001',
  quote_created_at=now(),quote_expires_at=v_expiry
 where delivery_request_id=v_delivery;
end
$quote$;

-- The customer must not be able to approve a quote token from before recalculation.
set role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000001',false);
do $assert$
declare v_order uuid; v_old_token uuid;
begin
 v_order:=public.test_food_order_request_id('10000000-0000-4000-8000-000000000005');
 v_old_token:=current_setting('test.old_delivery_quote_token')::uuid;
 begin
  perform public.approve_restaurant_food_order_delivery_quote_v2(v_order,v_old_token);
  raise exception 'Stale delivery quote token unexpectedly approved';
 exception when others then
  if sqlerrm='Stale delivery quote token unexpectedly approved' then raise; end if;
 end;
end
$assert$;

-- A stale token from before route recalculation must not approve the latest amount.
set role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000001',false);
do $assert$
declare v_order uuid; v_old_token uuid;
begin
 v_order:=public.test_food_order_request_id('10000000-0000-4000-8000-000000000005');
 v_old_token:=current_setting('test.old_delivery_quote_token')::uuid;
 begin
  perform public.approve_restaurant_food_order_delivery_quote_v2(v_order,v_old_token);
  raise exception 'Stale delivery quote token unexpectedly approved';
 exception when others then
  if sqlerrm='Stale delivery quote token unexpectedly approved' then raise; end if;
 end;
end
$assert$;

-- A different customer cannot approve this quote.
set role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000002',false);
do $block$
declare v_order uuid; v_quote_token uuid;
begin
 v_order:=public.test_food_order_request_id('10000000-0000-4000-8000-000000000005');
 v_quote_token:=public.test_food_delivery_quote_token(v_order);
 begin
  perform public.approve_restaurant_food_order_delivery_quote_v2(v_order,v_quote_token);
  raise exception 'Another customer approved a food delivery quote';
 exception when others then
  if sqlerrm='Another customer approved a food delivery quote' then raise; end if;
 end;
end $block$;

-- The order owner approves once; retries reuse the same approved quote and dispatch task.
reset role;
set role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000001',false);
do $block$
declare v_order uuid; v_quote_token uuid; v_quote_id uuid; v_result jsonb; v_metrics record;
begin
 v_order:=public.test_food_order_request_id('10000000-0000-4000-8000-000000000005');
 v_quote_token:=public.test_food_delivery_quote_token(v_order);
 v_quote_id:=public.test_food_delivery_quote_id(v_order);
 v_result:=public.approve_restaurant_food_order_delivery_quote_v2(v_order,v_quote_token);
 if coalesce((v_result->>'success')::boolean,false) is not true then
  raise exception 'Customer quote approval did not succeed';
 end if;
 select * into v_metrics from public.test_food_delivery_quote_metrics(v_order);
 if v_metrics.delivery_fee<>28 then raise exception 'Approved road fee was not saved: %',v_metrics.delivery_fee; end if;
 if v_metrics.approved_quote_id is distinct from v_quote_id then
  raise exception 'Approved quote identity was not persisted';
 end if;
 if v_metrics.dispatch_count<>1 then raise exception 'Courier dispatch did not start exactly once'; end if;
 perform public.approve_restaurant_food_order_delivery_quote_v2(v_order,v_quote_token);
 select * into v_metrics from public.test_food_delivery_quote_metrics(v_order);
 if v_metrics.dispatch_count<>1 then raise exception 'Quote approval retry duplicated courier dispatch'; end if;
end $block$;

-- A pending order rejected by the restaurant restores its inventory and records a reason.
reset role;
set role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000001',false);
do $block$
declare v_order uuid;
begin
 v_order:=public.create_food_order_atomic_v2(
  '10000000-0000-4000-8000-000000000006',
  '00000000-0000-4000-8000-000000000101','00000000-0000-4000-8000-000000000201',
  'عميل الاختبار','01012345678','شارع الاختبار',30.123,31.456,'العبور',
  '[{"menu_item_id":"00000000-0000-4000-8000-000000000301","quantity":1,"variant_name":"كبير"}]'::jsonb,null
 );
end $block$;
reset role;
set role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000003',false);
do $block$
declare v_order uuid; v_metrics record;
begin
 v_order:=public.test_food_order_request_id('10000000-0000-4000-8000-000000000006');
 if public.update_restaurant_order_stage_v2('00000000-0000-4000-8000-000000000201',v_order,'rejected',null,null,'المطعم مغلق')<>'rejected' then
  raise exception 'Restaurant rejection failed';
 end if;
 select * into v_metrics from public.test_food_order_metrics(v_order,'00000000-0000-4000-8000-000000000301','كبير');
 if v_metrics.stock<>9 then raise exception 'Restaurant rejection did not restore stock: %',v_metrics.stock; end if;
 if not public.test_food_order_rejection_audited(v_order) then
  raise exception 'Restaurant rejection reason was not audited';
 end if;
end $block$;

-- Anonymous clients cannot execute privileged RPCs; authenticated customers cannot list restaurant orders.
reset role;
do $block$
begin
 if has_function_privilege('anon','public.create_food_order_atomic_v2(uuid,uuid,uuid,text,text,text,double precision,double precision,text,jsonb,text)','EXECUTE') then
  raise exception 'Anonymous role can execute atomic food order RPC';
 end if;
 if has_function_privilege('anon','public.mark_restaurant_food_order_ready_and_prepare_delivery_v2(uuid,uuid,integer,text,text,double precision,double precision,double precision,timestamp with time zone,text,text)','EXECUTE') then
  raise exception 'Anonymous role can execute atomic ready-and-dispatch RPC';
 end if;
 if has_function_privilege('anon','public.approve_restaurant_food_order_delivery_quote_v2(uuid,uuid)','EXECUTE') then
  raise exception 'Anonymous role can approve a customer delivery quote';
 end if;
 if has_function_privilege('anon','public.save_customer_food_delivery_route_quote(uuid,uuid,uuid,numeric,numeric,timestamp with time zone)','EXECUTE')
  or has_function_privilege('authenticated','public.save_customer_food_delivery_route_quote(uuid,uuid,uuid,numeric,numeric,timestamp with time zone)','EXECUTE') then
  raise exception 'Untrusted role can issue a customer delivery quote token';
 end if;
 if not has_function_privilege('service_role','public.save_customer_food_delivery_route_quote(uuid,uuid,uuid,numeric,numeric,timestamp with time zone)','EXECUTE') then
  raise exception 'Service role cannot issue a customer delivery quote token';
 end if;
 if not has_function_privilege('authenticated','public.approve_restaurant_food_order_delivery_quote_v2(uuid,uuid)','EXECUTE') then
  raise exception 'Authenticated customer cannot approve a delivery quote';
 end if;
 if not has_function_privilege('authenticated','public.mark_restaurant_food_order_ready_and_prepare_delivery_v2(uuid,uuid,integer,text,text,double precision,double precision,double precision,timestamp with time zone,text,text)','EXECUTE') then
  raise exception 'Authenticated restaurant role cannot execute atomic ready-and-dispatch RPC';
 end if;
 if has_function_privilege('authenticated','public.list_restaurant_orders_v2(uuid,integer)','EXECUTE') is false then
  raise exception 'Authenticated role must reach manager-guarded restaurant list RPC';
 end if;
end $block$;

\echo 'Maaref full food-order PostgreSQL integration tests passed.'
