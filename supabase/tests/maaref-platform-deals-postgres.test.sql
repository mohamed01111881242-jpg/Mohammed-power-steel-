-- Isolated PostgreSQL contract for Maaref-owned wholesale and retail deal sales.
\set ON_ERROR_STOP on
create extension if not exists pgcrypto;
do $roles$ begin
 if not exists(select 1 from pg_roles where rolname='anon') then execute 'create role anon nologin'; end if;
 if not exists(select 1 from pg_roles where rolname='authenticated') then execute 'create role authenticated nologin'; end if;
end $roles$;
create schema auth;
create schema private;
grant usage on schema private to authenticated;
create table auth.users(id uuid primary key);
create or replace function auth.uid() returns uuid language sql stable as $$
 select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid
$$;
create table public.platform_admins(user_id uuid primary key references auth.users(id));
create table public.organizations(
 id uuid primary key default gen_random_uuid(),name text not null,account_type text not null,
 city text,is_listed boolean not null default true
);
create table public.memberships(
 organization_id uuid not null references public.organizations(id),
 user_id uuid not null references auth.users(id),member_role text not null,
 primary key(organization_id,user_id)
);
create or replace function private.has_org_role(p_org uuid,p_roles text[])
returns boolean language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.memberships m where m.organization_id=p_org
  and m.user_id=(select auth.uid()) and m.member_role=any(p_roles))
$$;
create or replace function private.is_platform_admin()
returns boolean language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.platform_admins a where a.user_id=(select auth.uid()))
$$;
create table public.service_requests(
 id uuid primary key,created_by uuid not null references auth.users(id),title text not null,
 details text,city text,request_type text not null,parent_request_id uuid references public.service_requests(id),
 updated_at timestamptz not null default now()
);
create table public.restaurant_menu_items(id uuid primary key,organization_id uuid not null references public.organizations(id),name text not null,is_available boolean not null default true,price_options jsonb not null default '[]'::jsonb);
create table public.restaurant_order_items(request_id uuid not null references public.service_requests(id),line_total_egp numeric(12,2) not null);
create or replace function public.create_food_order_atomic_v2(
 p_idempotency_key uuid,p_customer_organization_id uuid,p_restaurant_organization_id uuid,
 p_contact_name text,p_contact_phone text,p_dropoff_address text,
 p_dropoff_latitude double precision,p_dropoff_longitude double precision,
 p_dropoff_city text,p_items jsonb,p_order_note text default null
) returns uuid language plpgsql security definer set search_path=''
as $$ begin raise exception 'Restaurant food-order flow must not be called by a Maaref deal'; end $$;

\ir ../migrations/20270101120000_maaref_platform_deals_and_restaurant_participation.sql
\ir ../migrations/20270101130000_maaref_wholesale_deal_buyer_orders.sql
\ir ../migrations/20270101133000_maaref_wholesale_deal_direct_sales.sql
\ir ../migrations/20270101190000_maaref_deal_terms_and_delivery_linkage.sql

insert into auth.users(id) values
 ('10000000-0000-4000-8000-000000000001'),
 ('10000000-0000-4000-8000-000000000002'),
 ('10000000-0000-4000-8000-000000000003');
insert into public.organizations(id,name,account_type,city) values
 ('20000000-0000-4000-8000-000000000001','مطعم مشتري معتمد','restaurant','العبور'),
 ('20000000-0000-4000-8000-000000000002','عميل تجريبي','customer','العبور'),
 ('20000000-0000-4000-8000-000000000003','مطعم غير معتمد','restaurant','العبور');
insert into public.memberships(organization_id,user_id,member_role) values
 ('20000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000002','owner'),
 ('20000000-0000-4000-8000-000000000003','10000000-0000-4000-8000-000000000002','owner');
insert into public.platform_wholesale_buyers(organization_id,is_approved,approved_by,approved_at)
 values('20000000-0000-4000-8000-000000000001',true,'10000000-0000-4000-8000-000000000003',now());

insert into public.platform_deals(
 id,title,description,deal_type,components,customer_price_egp,original_price_egp,
 duration_hours,status,created_by,wholesale_price_egp,
 stock_quantity,max_quantity_per_order,quantity_unit
) values(
 '30000000-0000-4000-8000-000000000001','صفقة أرز بالجملة','بيع مباشر من معارف','bulk_goods',
 '[{"name":"أرز"}]'::jsonb,120,150,48,'active',
 '10000000-0000-4000-8000-000000000003',85,25,10,'كجم'
);
do $expiry$
declare s timestamptz;e timestamptz;
begin
 select starts_at,ends_at into s,e from public.platform_deals where id='30000000-0000-4000-8000-000000000001';
 if abs(extract(epoch from(e-s))-172800)>0.01 then raise exception 'deal expiry must be exactly 48 hours'; end if;
end $expiry$;

-- The base deal table must not reveal wholesale price to ordinary authenticated users.
set role authenticated;
select set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000001',false);
do $price_secrecy$
begin
 begin
  perform wholesale_price_egp from public.platform_deals
   where id='30000000-0000-4000-8000-000000000001';
  raise exception 'customer read the wholesale price directly';
 exception when insufficient_privilege then
  null;
 end;
 if not exists(select 1 from public.platform_deal_public_catalog
   where id='30000000-0000-4000-8000-000000000001' and customer_price_egp=120) then
  raise exception 'public retail catalog did not expose the customer price';
 end if;
end $price_secrecy$;
reset role;

-- Intermediate purchase RPC and legacy participant RLS policy must not survive the final migration.
do $retired_intermediate$
begin
 if to_regprocedure('public.create_platform_deal_purchase_atomic_v1(uuid,uuid,uuid,integer,text,text)') is not null then
  raise exception 'intermediate deal purchase RPC remains callable';
 end if;
 if exists(select 1 from pg_policies
   where schemaname='public' and tablename='platform_deal_orders'
     and policyname='platform_deal_orders_parties_read') then
  raise exception 'legacy restaurant-participation RLS policy remains';
 end if;
end $retired_intermediate$;

-- A customer buys at the retail price. The RPC derives buyer type from the caller's selected path
-- but validates the organization path server-side; the caller cannot claim restaurant pricing.
set role authenticated;
select set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000001',false);
select public.create_maaref_deal_order_atomic_v2(
 '30000000-0000-4000-8000-000000000001','50000000-0000-4000-8000-000000000001',
 'customer',null,2,'عميل تجريبي','01000000000','عنوان التسليم','العبور',30.1,31.2,'طلب عميل'
);
reset role;
do $retail$
declare o public.platform_deal_orders%rowtype;
begin
 select * into o from public.platform_deal_orders where buyer_user_id='10000000-0000-4000-8000-000000000001';
 if o.unit_price_egp<>120 or o.total_egp<>240 or o.buyer_type<>'customer' then
  raise exception 'customer did not receive Maaref retail price';
 end if;
 if not exists(select 1 from public.platform_deal_invoices i where i.order_id=o.id and i.total_egp=240) then
  raise exception 'customer invoice missing or incorrect';
 end if;
 if not exists(select 1 from public.platform_deal_fulfillment f where f.order_id=o.id and f.status='awaiting_dispatch') then
  raise exception 'Maaref fulfillment record was not created';
 end if;
 if (select count(*) from public.service_requests)<>0 then
  raise exception 'Maaref deal unexpectedly created a restaurant food order';
 end if;
end $retail$;

-- Restaurant purchases the same Maaref offer at the same price and terms as a customer.
set role authenticated;
select set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000002',false);
select public.create_maaref_deal_order_atomic_v2(
 '30000000-0000-4000-8000-000000000001','50000000-0000-4000-8000-000000000003',
 'restaurant','20000000-0000-4000-8000-000000000001',3,'مطعم مشتري','01000000001',
 'عنوان المطعم','العبور',null,null,'شراء مخزون للمطعم'
);
reset role;
do $wholesale$
declare o public.platform_deal_orders%rowtype;
begin
 select * into o from public.platform_deal_orders where idempotency_key='50000000-0000-4000-8000-000000000003';
 if o.unit_price_egp<>120 or o.total_egp<>360 or o.buyer_type<>'restaurant' then
  raise exception 'restaurant did not receive the same Maaref price and terms as a customer';
 end if;
 if (select stock_quantity-reserved_quantity-sold_quantity from public.platform_deals
     where id='30000000-0000-4000-8000-000000000001')<>20 then
  raise exception 'Maaref stock was not reserved atomically for both buyer paths';
 end if;
end $wholesale$;

-- A restaurant with a valid owner role but no Maaref buyer approval cannot bypass the catalog gate.
set role authenticated;
select set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000002',false);
do $unapproved_restaurant$
begin
 begin
  perform public.create_maaref_deal_order_atomic_v2(
   '30000000-0000-4000-8000-000000000001','50000000-0000-4000-8000-000000000006',
   'restaurant','20000000-0000-4000-8000-000000000003',1,'مطعم غير معتمد','01000000009',
   'عنوان المطعم','العبور',null,null,'محاولة شراء قبل الاعتماد');
  raise exception 'unapproved restaurant obtained wholesale access';
 exception when others then
  if sqlerrm='unapproved restaurant obtained wholesale access' then raise; end if;
  if sqlerrm not like 'Restaurant wholesale purchasing is not approved%' then raise; end if;
 end;
 begin
  perform * from public.list_my_maaref_wholesale_deals_v1('20000000-0000-4000-8000-000000000003');
  raise exception 'unapproved restaurant read wholesale catalog';
 exception when others then
  if sqlerrm='unapproved restaurant read wholesale catalog' then raise; end if;
  if sqlerrm not like 'Restaurant buyer permission required%' then raise; end if;
 end;
end $unapproved_restaurant$;
reset role;

-- Idempotent retry returns the same order and cannot reserve stock twice.
set role authenticated;
select set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000002',false);
do $retry$
declare first_id uuid;second_id uuid;
begin
 select id into first_id from public.platform_deal_orders where idempotency_key='50000000-0000-4000-8000-000000000003';
 second_id:=public.create_maaref_deal_order_atomic_v2(
  '30000000-0000-4000-8000-000000000001','50000000-0000-4000-8000-000000000003',
  'restaurant','20000000-0000-4000-8000-000000000001',3,'مطعم مشتري','01000000001',
  'عنوان المطعم','العبور',null,null,'شراء مخزون للمطعم');
 if first_id is distinct from second_id then raise exception 'idempotent retry created a duplicate order'; end if;
end $retry$;
reset role;

-- An ordinary customer cannot spoof a restaurant account, and no restaurant participation APIs survive.
set role authenticated;
select set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000001',false);
do $spoof$
begin
 begin
  perform public.create_maaref_deal_order_atomic_v2(
   '30000000-0000-4000-8000-000000000001','50000000-0000-4000-8000-000000000004',
   'restaurant','20000000-0000-4000-8000-000000000001',1,'محتال','01000000002',
   'عنوان','العبور',null,null,'محاولة تزوير');
  raise exception 'customer spoofed restaurant wholesale identity';
 exception when others then
  if sqlerrm='customer spoofed restaurant wholesale identity' then raise; end if;
 end;
end $spoof$;
reset role;
do $legacy$
begin
 if to_regclass('public.platform_deal_participations') is not null then
  raise exception 'legacy restaurant participation table still exists';
 end if;
 if to_regprocedure('public.submit_platform_deal_participation(uuid,uuid,numeric,text)') is not null then
  raise exception 'legacy restaurant participation RPC still exists';
 end if;
end $legacy$;

-- Reject overselling and reject reusing an idempotency key with changed order data.
set role authenticated;
select set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000001',false);
do $stock_guard$
begin
 begin
  perform public.create_maaref_deal_order_atomic_v2(
   '30000000-0000-4000-8000-000000000001','50000000-0000-4000-8000-000000000005',
   'customer',null,21,'عميل آخر','01000000003','عنوان آخر','العبور',null,null,'طلب يتجاوز المخزون');
  raise exception 'oversell unexpectedly succeeded';
 exception when others then
  if sqlerrm='oversell unexpectedly succeeded' then raise; end if;
 end;
end $stock_guard$;
reset role;
set role authenticated;
select set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000002',false);
do $idempotency_guard$
begin
 begin
  perform public.create_maaref_deal_order_atomic_v2(
   '30000000-0000-4000-8000-000000000001','50000000-0000-4000-8000-000000000003',
   'restaurant','20000000-0000-4000-8000-000000000001',4,'مطعم مشتري','01000000001',
   'عنوان المطعم','العبور',null,null,'طلب معدل');
  raise exception 'changed idempotency payload unexpectedly succeeded';
 exception when others then
  if sqlerrm='changed idempotency payload unexpectedly succeeded' then raise; end if;
 end;
end $idempotency_guard$;
reset role;

-- Prove the approved restaurant can retrieve its wholesale catalog, while admin reporting is guarded.
insert into public.platform_admins(user_id) values('10000000-0000-4000-8000-000000000003');
set role authenticated;
select set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000002',false);
do $buyer_catalog$
declare v_price numeric;
begin
 select wholesale_price_egp into v_price
 from public.list_my_maaref_wholesale_deals_v1('20000000-0000-4000-8000-000000000001')
 where id='30000000-0000-4000-8000-000000000001';
 if v_price<>120 then raise exception 'restaurant catalog did not return the same Maaref price as the customer catalog'; end if;
end $buyer_catalog$;
reset role;

-- Maaref admin can review deals and orders; non-admins cannot use the reporting RPC.
set role authenticated;
select set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000003',false);
do $admin_reports$
begin
 if (select count(*) from public.admin_list_maaref_deals_v1())<>1 then
  raise exception 'admin deal inventory report did not return the Maaref deal';
 end if;
 if (select count(*) from public.admin_list_maaref_deal_orders_v1())<>2 then
  raise exception 'admin order report did not return both buyer orders';
 end if;
end $admin_reports$;
select public.admin_update_maaref_deal_fulfillment_v2(
 (select id from public.platform_deal_orders where buyer_type='customer'),
 'cancelled',null,null,null
);
reset role;
do $cancel_stock$
begin
 if (select reserved_quantity from public.platform_deals
     where id='30000000-0000-4000-8000-000000000001')<>3 then
  raise exception 'cancelling a Maaref deal order did not release its stock reservation';
 end if;
end $cancel_stock$;

-- A ready order cannot be marked as dispatched without a linked delivery task and courier source.
set role authenticated;
select set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000003',false);
select public.admin_update_maaref_deal_fulfillment_v2(
 (select id from public.platform_deal_orders where buyer_type='restaurant'),
 'preparing',null,null,null
);
select public.admin_update_maaref_deal_fulfillment_v2(
 (select id from public.platform_deal_orders where buyer_type='restaurant'),
 'ready',null,null,null
);
do $dispatch_guard$
declare v_id uuid;
begin
 select id into v_id from public.platform_deal_orders where buyer_type='restaurant';
 begin
  perform public.admin_update_maaref_deal_fulfillment_v2(v_id,'out_for_delivery',null,null,null);
  raise exception 'Maaref order was dispatched without a linked delivery task';
 exception when others then
  if sqlerrm='Maaref order was dispatched without a linked delivery task' then raise; end if;
 end;
 begin
  perform public.admin_update_maaref_deal_fulfillment_v2(
   v_id,'out_for_delivery','90000000-0000-4000-8000-000000000099','marsoul_free','TEST');
  raise exception 'Maaref order accepted a nonexistent delivery task';
 exception when others then
  if sqlerrm='Maaref order accepted a nonexistent delivery task' then raise; end if;
  if sqlerrm not like 'Delivery task must be a valid, unlinked delivery request%' then raise; end if;
 end;
end $dispatch_guard$;
reset role;


-- Complete a valid dispatch and delivery, then prove stock is converted exactly once.
insert into public.service_requests(
 id,created_by,title,details,city,request_type
) values(
 '90000000-0000-4000-8000-000000000098',
 '10000000-0000-4000-8000-000000000003',
 'مهمة توصيل اختبارية','اختبار ربط مهمة التوصيل','العبور','delivery'
);
set role authenticated;
select set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000003',false);
select public.admin_update_maaref_deal_fulfillment_v2(
 (select id from public.platform_deal_orders where buyer_type='restaurant'),
 'out_for_delivery','90000000-0000-4000-8000-000000000098','marsoul_free','TEST-DELIVERY'
);
select public.admin_update_maaref_deal_fulfillment_v2(
 (select id from public.platform_deal_orders where buyer_type='restaurant'),
 'delivered',null,null,null
);
select public.admin_update_maaref_deal_fulfillment_v2(
 (select id from public.platform_deal_orders where buyer_type='restaurant'),
 'delivered',null,null,null
);
reset role;
do $delivered_stock$
begin
 if (select reserved_quantity from public.platform_deals
     where id='30000000-0000-4000-8000-000000000001')<>0 then
  raise exception 'delivered order left reserved stock behind';
 end if;
 if (select sold_quantity from public.platform_deals
     where id='30000000-0000-4000-8000-000000000001')<>3 then
  raise exception 'delivered retry duplicated sold stock movement';
 end if;
 if not exists(select 1 from public.platform_deal_fulfillment f
   join public.platform_deal_orders o on o.id=f.order_id
   join public.service_requests r on r.id=f.delivery_task_id
   where o.buyer_type='restaurant' and f.status='delivered'
     and f.delivery_task_id='90000000-0000-4000-8000-000000000098'
     and f.assigned_courier_source='marsoul_free'
     and r.platform_deal_order_id=o.id) then
  raise exception 'delivery task/source/order linkage was not persisted';
 end if;
end $delivered_stock$;

-- A non-admin buyer cannot mutate fulfillment or inspect administrative order reports.
set role authenticated;
select set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000002',false);
do $buyer_admin_guard$
begin
 begin
  perform public.admin_update_maaref_deal_fulfillment_v2(
   (select id from public.platform_deal_orders where buyer_type='restaurant'),
   'delivered',null,null,null);
  raise exception 'non-admin buyer changed fulfillment';
 exception when others then
  if sqlerrm='non-admin buyer changed fulfillment' then raise; end if;
 end;
 begin
  perform * from public.admin_list_maaref_deal_orders_v1();
  raise exception 'non-admin buyer accessed admin order report';
 exception when others then
  if sqlerrm='non-admin buyer accessed admin order report' then raise; end if;
 end;
end $buyer_admin_guard$;
reset role;

\echo 'Maaref direct wholesale and retail deal PostgreSQL contracts passed.'
