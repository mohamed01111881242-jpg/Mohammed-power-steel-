-- Isolated contract test for Maaref platform-owned deals.
\set ON_ERROR_STOP on
create extension if not exists pgcrypto;
do $roles$ begin
 if not exists (select 1 from pg_roles where rolname='anon') then execute 'create role anon nologin'; end if;
 if not exists (select 1 from pg_roles where rolname='authenticated') then execute 'create role authenticated nologin'; end if;
end $roles$;
create schema auth;
create schema private;
grant usage on schema private to authenticated;
create table auth.users(id uuid primary key);
create or replace function auth.uid() returns uuid language sql stable as $$
 select nullif(current_setting('request.jwt.claim.sub', true),'')::uuid
$$;
create table public.platform_admins(user_id uuid primary key references auth.users(id));
create table public.organizations(
 id uuid primary key default gen_random_uuid(), name text not null,
 account_type text not null, city text, is_listed boolean not null default true
);
create table public.memberships(
 organization_id uuid not null references public.organizations(id),
 user_id uuid not null references auth.users(id),
 member_role text not null,
 primary key(organization_id,user_id)
);
create or replace function private.has_org_role(p_org uuid,p_roles text[])
returns boolean language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.memberships m
  where m.organization_id=p_org and m.user_id=(select auth.uid())
    and m.member_role=any(p_roles))
$$;
create or replace function private.is_platform_admin()
returns boolean language sql stable security definer set search_path='' as $isadmin$
 select exists(select 1 from public.platform_admins a where a.user_id=(select auth.uid()))
$isadmin$;

create table public.service_requests(
 id uuid primary key,
 created_by uuid not null references auth.users(id),
 title text not null,
 details text,
 city text,
 request_type text not null,
 parent_request_id uuid references public.service_requests(id),
 updated_at timestamptz not null default now()
);
create table public.restaurant_menu_items(
 id uuid primary key,
 organization_id uuid not null references public.organizations(id),
 name text not null,
 is_available boolean not null default true,
 price_options jsonb not null default '[]'::jsonb
);
create table public.restaurant_order_items(
 request_id uuid not null references public.service_requests(id),
 line_total_egp numeric(12,2) not null
);
create or replace function public.create_food_order_atomic_v2(
 p_idempotency_key uuid,p_customer_organization_id uuid,p_restaurant_organization_id uuid,
 p_contact_name text,p_contact_phone text,p_dropoff_address text,
 p_dropoff_latitude double precision,p_dropoff_longitude double precision,
 p_dropoff_city text,p_items jsonb,p_order_note text default null
) returns uuid language plpgsql security definer set search_path=''
as $function$
declare v_id uuid:=pg_catalog.gen_random_uuid();
begin
 insert into public.service_requests(id,created_by,title,details,city,request_type)
 values(v_id,(select auth.uid()),'طلب طعام من مطعم ألف',p_order_note,p_dropoff_city,'food_order');
 insert into public.service_requests(id,created_by,title,details,city,request_type,parent_request_id)
 values(pg_catalog.gen_random_uuid(),(select auth.uid()),'توصيل طلب مطعم',p_order_note,p_dropoff_city,'delivery',v_id);
 insert into public.restaurant_order_items(request_id,line_total_egp) values(v_id,150);
 return v_id;
end;
$function$;

\ir ../migrations/20270101120000_maaref_platform_deals_and_restaurant_participation.sql

insert into auth.users(id) values
 ('10000000-0000-4000-8000-000000000001'),
 ('10000000-0000-4000-8000-000000000002'),
 ('10000000-0000-4000-8000-000000000003');
insert into public.organizations(id,name,account_type,city) values
 ('20000000-0000-4000-8000-000000000001','مطعم ألف','restaurant','العبور'),
 ('20000000-0000-4000-8000-000000000002','مطعم باء','restaurant','العبور'),
 ('20000000-0000-4000-8000-000000000003','شركة نقل','delivery_company','العبور'),
 ('20000000-0000-4000-8000-000000000004','عميل تجريبي','customer','العبور');
insert into public.memberships(organization_id,user_id,member_role) values
 ('20000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001','owner'),
 ('20000000-0000-4000-8000-000000000002','10000000-0000-4000-8000-000000000002','manager'),
 ('20000000-0000-4000-8000-000000000003','10000000-0000-4000-8000-000000000003','owner'),
 ('20000000-0000-4000-8000-000000000004','10000000-0000-4000-8000-000000000001','owner');
insert into public.restaurant_menu_items(id,organization_id,name) values
 ('40000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001','شاورما'),
 ('40000000-0000-4000-8000-000000000002','20000000-0000-4000-8000-000000000001','أرز'),
 ('40000000-0000-4000-8000-000000000003','20000000-0000-4000-8000-000000000001','خضار');

insert into public.platform_deals(
 id,title,description,deal_type,components,customer_price_egp,original_price_egp,
 restaurant_target_price_egp,duration_hours,status,created_by
) values (
 '30000000-0000-4000-8000-000000000001','وجبة العائلة','وجبة مجمعة','meal_bundle',
 '[{"name":"شاورما"},{"name":"أرز"},{"name":"خضار"}]'::jsonb,
 150,190,110,48,'active','10000000-0000-4000-8000-000000000001'
);
do $$
declare v_start timestamptz; v_end timestamptz;
begin
 select starts_at,ends_at into v_start,v_end from public.platform_deals
 where id='30000000-0000-4000-8000-000000000001';
 if abs(extract(epoch from (v_end-v_start))-172800)>0.01 then
  raise exception 'deal expiry must be exactly 48 hours';
 end if;
end $$;

set role authenticated;
select set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000001',false);
select public.submit_platform_deal_participation(
 '30000000-0000-4000-8000-000000000001',
 '20000000-0000-4000-8000-000000000001',108,'جاهزون للتنفيذ'
);
select set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000002',false);
select public.submit_platform_deal_participation(
 '30000000-0000-4000-8000-000000000001',
 '20000000-0000-4000-8000-000000000002',112,'وردية كاملة'
);
do $tenant$
begin
 if (select count(*) from public.platform_deal_participations
     where deal_id='30000000-0000-4000-8000-000000000001')<>1 then
  raise exception 'restaurant participation leaked across tenants';
 end if;
end $tenant$;

reset role;
do $multi$
begin
 if (select count(*) from public.platform_deal_participations
     where deal_id='30000000-0000-4000-8000-000000000001')<>2 then
  raise exception 'two restaurants must be able to participate';
 end if;
end $multi$;

set role authenticated;
select set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000003',false);
do $$
begin
 begin
  perform public.submit_platform_deal_participation(
   '30000000-0000-4000-8000-000000000001',
   '20000000-0000-4000-8000-000000000003',99,'غير مطعم'
  );
  raise exception 'non-restaurant organization joined a meal deal';
 exception when others then
  if sqlerrm='non-restaurant organization joined a meal deal' then raise; end if;
 end;
end $$;

reset role;
insert into public.platform_admins(user_id) values ('10000000-0000-4000-8000-000000000003');
select set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000003',false);
select public.admin_review_platform_deal_participation(
 (select id from public.platform_deal_participations
  where organization_id='20000000-0000-4000-8000-000000000001'),'approved'
);
update public.platform_deal_participations
set status='approved'
where organization_id='20000000-0000-4000-8000-000000000001';
select set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000001',false);
select public.create_food_order_from_platform_deal_atomic_v1(
 '30000000-0000-4000-8000-000000000001',
 '50000000-0000-4000-8000-000000000001',
 '20000000-0000-4000-8000-000000000004',
 '20000000-0000-4000-8000-000000000001',
 'عميل تجريبي','01000000000','عنوان التسليم',30.1,31.2,'العبور',
 '[{"menu_item_id":"40000000-0000-4000-8000-000000000001","quantity":1,"variant_name":"السعر الأساسي","addons":[]},{"menu_item_id":"40000000-0000-4000-8000-000000000002","quantity":1,"variant_name":"السعر الأساسي","addons":[]},{"menu_item_id":"40000000-0000-4000-8000-000000000003","quantity":1,"variant_name":"السعر الأساسي","addons":[]}]'::jsonb,
 'اختبار طلب الصفقة'
);
reset role;
do $deal_order$
begin
 if (select count(*) from public.platform_deal_orders
     where deal_id='30000000-0000-4000-8000-000000000001')<>1 then
  raise exception 'deal checkout did not create its order relationship';
 end if;
 if not exists (
  select 1 from public.service_requests r
  where r.parent_request_id=(select request_id from public.platform_deal_orders
   where deal_id='30000000-0000-4000-8000-000000000001')
   and r.request_type='delivery'
   and r.title like '[صفقة معارف]%'
   and r.details like 'صفقة معارف:%'
 ) then
  raise exception 'deal identity was not carried into the courier delivery request';
 end if;
end $deal_order$;

set role anon;
do $anon_read$
begin
 if (select count(*) from public.platform_deal_participations
     where deal_id='30000000-0000-4000-8000-000000000001')<>1 then
  raise exception 'pending participation leaked to customer';
 end if;
end $anon_read$;
reset role;
\echo 'Maaref platform deals PostgreSQL contracts passed.'
