\set ON_ERROR_STOP on
create extension if not exists pgcrypto;
create schema if not exists auth;
create schema if not exists private;
do $$ begin
 if not exists(select 1 from pg_roles where rolname='anon') then create role anon nologin; end if;
 if not exists(select 1 from pg_roles where rolname='authenticated') then create role authenticated nologin; end if;
 if not exists(select 1 from pg_roles where rolname='service_role') then create role service_role nologin; end if;
end $$;
create table auth.users(id uuid primary key);
create or replace function auth.uid() returns uuid language sql stable as $$
 select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid
$$;
create table public.organizations(
 id uuid primary key,name text not null,account_type text not null,city text,is_listed boolean not null default true
);
create table public.memberships(
 organization_id uuid not null,user_id uuid not null,member_role text not null,
 primary key(organization_id,user_id)
);
create or replace function private.has_org_role(p_org uuid,p_roles text[])
returns boolean language sql stable security definer set search_path=''
as $$ select exists(select 1 from public.memberships m
 where m.organization_id=p_org and m.user_id=(select auth.uid()) and m.member_role=any(p_roles)) $$;
create table public.service_requests(
 id uuid primary key default gen_random_uuid(),
 organization_id uuid not null references public.organizations(id),
 created_by uuid not null references auth.users(id),
 request_type text not null,status text not null default 'open',
 title text not null,details text not null,city text,is_public boolean not null default false,
 parent_request_id uuid references public.service_requests(id)
);
create unique index service_requests_one_delivery_child_idx
 on public.service_requests(parent_request_id)
 where parent_request_id is not null and request_type='delivery';
create table public.offers(
 id uuid primary key default gen_random_uuid(),request_id uuid not null references public.service_requests(id),
 provider_organization_id uuid not null references public.organizations(id),status text not null
);
create table public.delivery_handoff_details(
 request_id uuid primary key references public.service_requests(id),
 contact_name text not null,contact_phone text not null,dropoff_address text not null,
 dropoff_latitude double precision not null,dropoff_longitude double precision not null,
 dropoff_city text,updated_at timestamptz not null default now()
);
create table public.delivery_request_pickup_locations(
 delivery_request_id uuid primary key references public.service_requests(id),
 restaurant_organization_id uuid not null references public.organizations(id),
 pickup_address text not null,pickup_latitude double precision not null,
 pickup_longitude double precision not null,pickup_gps_accuracy_m double precision,
 ready_at timestamptz not null
);
create table public.delivery_route_details(
 delivery_request_id uuid primary key references public.service_requests(id),
 created_by uuid not null references auth.users(id),trip_type text not null,
 pickup_address text not null,pickup_latitude double precision not null,pickup_longitude double precision not null,
 dropoff_address text not null,dropoff_latitude double precision not null,dropoff_longitude double precision not null,
 dropoff_city text not null,updated_at timestamptz not null default now()
);
create table public.restaurant_delivery_partners(
 id uuid primary key default gen_random_uuid(),restaurant_organization_id uuid not null,
 delivery_organization_id uuid not null,priority integer not null default 1,is_active boolean not null default true
);
create table public.restaurant_external_delivery_dispatch(
 id uuid primary key default gen_random_uuid(),delivery_request_id uuid not null,
 restaurant_organization_id uuid not null,delivery_organization_id uuid not null,
 partner_priority integer not null,status text not null default 'pending',
 unique(delivery_request_id,delivery_organization_id)
);
create or replace function private.create_delivery_request_for_food_order()
returns trigger language plpgsql security definer set search_path=''
as $$
begin
 if new.request_type='food_order' then
  insert into public.service_requests(organization_id,created_by,request_type,status,title,details,city,is_public,parent_request_id)
  values(new.organization_id,new.created_by,'delivery','open','legacy child','legacy early child',new.city,true,new.id)
  on conflict(parent_request_id) where parent_request_id is not null and request_type='delivery' do nothing;
 end if;
 return new;
end $$;
create trigger create_delivery_request_after_food_order
after insert on public.service_requests for each row
execute function private.create_delivery_request_for_food_order();
create or replace function public.enqueue_restaurant_external_delivery_partners()
returns trigger language plpgsql security definer set search_path=''
as $$
begin
 if new.request_type<>'delivery' or new.title not like 'طلب توصيل خارجي:%'
  or not exists(select 1 from public.organizations o where o.id=new.organization_id and o.account_type='restaurant') then
  return new;
 end if;
 insert into public.restaurant_external_delivery_dispatch(
  delivery_request_id,restaurant_organization_id,delivery_organization_id,partner_priority,status)
 select new.id,p.restaurant_organization_id,p.delivery_organization_id,p.priority,'pending'
 from public.restaurant_delivery_partners p join public.organizations d on d.id=p.delivery_organization_id
  and d.account_type='delivery_company' and d.is_listed=true
 where p.restaurant_organization_id=new.organization_id and p.is_active
 on conflict(delivery_request_id,delivery_organization_id) do nothing;
 return new;
end $$;
create trigger enqueue_restaurant_external_delivery_partners
after insert on public.service_requests for each row
execute function public.enqueue_restaurant_external_delivery_partners();
-- Minimal courier/status relations required by the restaurant delivery status RPC.
create table public.profiles(
 id uuid primary key,
 full_name text
);
create table public.platform_courier_profiles(
 user_id uuid primary key,
 display_name text not null
);
create table public.platform_delivery_assignments(
 id uuid primary key default gen_random_uuid(),
 delivery_request_id uuid not null,
 courier_user_id uuid not null,
 status text not null,
 updated_at timestamptz not null default now()
);
create table public.delivery_courier_assignments(
 id uuid primary key default gen_random_uuid(),
 delivery_request_id uuid not null,
 courier_user_id uuid not null,
 status text not null,
 updated_at timestamptz not null default now()
);
create table public.platform_delivery_dispatch_attempts(
 id uuid primary key default gen_random_uuid(),
 delivery_request_id uuid not null
);
create table public.delivery_dispatch_attempts(
 id uuid primary key default gen_random_uuid(),
 delivery_request_id uuid not null
);
insert into auth.users(id) values
 ('90000000-0000-4000-8000-000000000001'),
 ('90000000-0000-4000-8000-000000000002'),
 ('90000000-0000-4000-8000-000000000003');
insert into public.organizations(id,name,account_type,city,is_listed) values
 ('20000000-0000-4000-8000-000000000001','Fixture Restaurant','restaurant','القاهرة',true),
 ('30000000-0000-4000-8000-000000000001','Fixture Delivery Co','delivery_company','القاهرة',true),
 ('10000000-0000-4000-8000-000000000001','Fixture Customer','customer','القاهرة',true);
insert into public.memberships values
 ('20000000-0000-4000-8000-000000000001','90000000-0000-4000-8000-000000000001','manager');
insert into public.restaurant_delivery_partners(restaurant_organization_id,delivery_organization_id,priority)
 values('20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001',1);
select set_config('request.jwt.claim.sub','90000000-0000-4000-8000-000000000001',false);
-- Seed a pre-existing food order and its legacy premature delivery child.
insert into public.service_requests(id,organization_id,created_by,request_type,status,title,details,city,is_public)
values('40000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001',
 '90000000-0000-4000-8000-000000000002','food_order','in_progress','Legacy food order','Meal','القاهرة',false);
insert into public.offers(request_id,provider_organization_id,status)
values('40000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001','accepted');
insert into public.delivery_handoff_details(request_id,contact_name,contact_phone,dropoff_address,
 dropoff_latitude,dropoff_longitude,dropoff_city)
values('40000000-0000-4000-8000-000000000001','Customer','01000000000','شارع الاختبار 1',30.05,31.20,'القاهرة');
