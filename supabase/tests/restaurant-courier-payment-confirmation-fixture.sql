-- Disposable PostgreSQL fixture only. Never run against production.
create schema if not exists auth;
create schema if not exists private;
do $roles$
begin
  if not exists(select 1 from pg_roles where rolname='anon') then
    create role anon nologin;
  end if;
  if not exists(select 1 from pg_roles where rolname='authenticated') then
    create role authenticated nologin;
  end if;
end
$roles$;

create table auth.users(id uuid primary key);
create or replace function auth.uid() returns uuid
language sql stable as $$
  select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid
$$;

create table public.profiles(id uuid primary key references auth.users(id),full_name text);

create table public.organizations(
  id uuid primary key,
  name text not null,
  account_type text not null
);

create table public.memberships(
 organization_id uuid not null references public.organizations(id),
 user_id uuid not null references auth.users(id),
 primary key(organization_id,user_id)
);

create table public.courier_wallet_ledger(
 id uuid primary key default gen_random_uuid(),
 organization_id uuid not null references public.organizations(id),
 courier_user_id uuid not null references auth.users(id),
 entry_type text not null,
 amount_egp numeric(12,2) not null,
 status text not null,
 description text not null default '',
 created_at timestamptz not null default now()
);

create table public.courier_payout_requests(
 id uuid primary key default gen_random_uuid(),
 organization_id uuid not null references public.organizations(id),
 courier_user_id uuid not null references auth.users(id),
 amount_egp numeric(12,2) not null,
 status text not null
);


create table public.service_requests(
  id uuid primary key,
  organization_id uuid not null references public.organizations(id),
  created_by uuid not null references auth.users(id),
  request_type text not null,
  title text not null,
  details text not null,
  status text not null default 'open',
  parent_request_id uuid references public.service_requests(id),
  targeted_provider_organization_id uuid references public.organizations(id),
  budget_max numeric(12,2),
  check (request_type in ('food_order','delivery')),
  check (status in ('draft','open','in_progress','completed','cancelled'))
);

create table public.delivery_handoff_details(
 request_id uuid primary key references public.service_requests(id),
 contact_name text not null,
 contact_phone text not null,
 dropoff_address text not null,
 dropoff_latitude double precision not null,
 dropoff_longitude double precision not null,
 dropoff_city text,
 updated_at timestamptz not null default now()
);

create table public.restaurant_order_items(
  id uuid primary key,
  request_id uuid not null references public.service_requests(id),
  restaurant_organization_id uuid not null references public.organizations(id),
  item_name text not null,
  variant_name text not null default 'السعر الأساسي',
  quantity integer not null,
  line_total_egp numeric(12,2) not null,
  created_at timestamptz not null default now()
);

create table public.delivery_courier_assignments(
  id uuid primary key,
  delivery_request_id uuid not null unique references public.service_requests(id),
  provider_organization_id uuid not null references public.organizations(id),
  courier_user_id uuid not null references auth.users(id),
  assigned_by uuid not null references auth.users(id),
  status text not null check(status in ('offered','accepted','declined','heading_to_pickup','picked_up','heading_to_customer','delivered','failed'))
);

create table private.test_org_roles(
  organization_id uuid not null,
  user_id uuid not null,
  role_name text not null,
  primary key(organization_id,user_id,role_name)
);

create or replace function private.has_org_role(p_organization_id uuid,p_roles text[])
returns boolean language sql stable security definer set search_path=''
as $fn$
  select exists(
    select 1 from private.test_org_roles r
    where r.organization_id=p_organization_id
      and r.user_id=auth.uid()
      and r.role_name=any(p_roles)
  )
$fn$;

create or replace function private.is_org_member(p_organization_id uuid)
returns boolean language sql stable security definer set search_path=''
as $fn$
  select exists(
    select 1 from public.memberships m
    where m.organization_id=p_organization_id and m.user_id=auth.uid()
  ) or exists(
    select 1 from private.test_org_roles r
    where r.organization_id=p_organization_id and r.user_id=auth.uid()
  )
$fn$;

create or replace function private.is_platform_admin()
returns boolean language sql stable security definer set search_path=''
as $fn$
  select auth.uid()='20000000-0000-0000-0000-000000000004'::uuid
$fn$;


insert into auth.users(id) values
 ('10000000-0000-0000-0000-000000000001'), -- courier A
 ('10000000-0000-0000-0000-000000000002'), -- courier B
 ('10000000-0000-0000-0000-000000000003'), -- courier C
 ('20000000-0000-0000-0000-000000000001'), -- restaurant manager
 ('20000000-0000-0000-0000-000000000002'), -- unrelated user
 ('20000000-0000-0000-0000-000000000003'), -- restaurant cashier
 ('20000000-0000-0000-0000-000000000004'), -- platform finance admin
 ('90000000-0000-0000-0000-000000000001'), -- customer A
 ('90000000-0000-0000-0000-000000000002'), -- customer B
 ('90000000-0000-0000-0000-000000000003'); -- customer C

insert into public.profiles(id,full_name) values
 ('10000000-0000-0000-0000-000000000001','Courier A'),
 ('10000000-0000-0000-0000-000000000002','Courier B'),
 ('10000000-0000-0000-0000-000000000003','Courier C');

insert into public.organizations(id,name,account_type) values
 ('30000000-0000-0000-0000-000000000001','Test Restaurant','restaurant'),
 ('30000000-0000-0000-0000-000000000002','Test Delivery Company','delivery_company'),
 ('30000000-0000-0000-0000-000000000003','Test Customer Organization','customer');

insert into public.memberships(organization_id,user_id) values
 ('30000000-0000-0000-0000-000000000002','10000000-0000-0000-0000-000000000001'),
 ('30000000-0000-0000-0000-000000000002','10000000-0000-0000-0000-000000000002'),
 ('30000000-0000-0000-0000-000000000002','10000000-0000-0000-0000-000000000003');

insert into private.test_org_roles values
 ('30000000-0000-0000-0000-000000000001','20000000-0000-0000-0000-000000000001','owner'),
 ('30000000-0000-0000-0000-000000000001','20000000-0000-0000-0000-000000000003','cashier'),
 ('30000000-0000-0000-0000-000000000002','20000000-0000-0000-0000-000000000001','owner');

-- Three separate orders isolate success, restaurant rejection, and insufficient custody.
insert into public.service_requests(
 id,organization_id,created_by,request_type,title,details,status,targeted_provider_organization_id,budget_max
) values
 ('40000000-0000-0000-0000-000000000001','30000000-0000-0000-0000-000000000003','90000000-0000-0000-0000-000000000001','food_order','Order A','fixture','in_progress','30000000-0000-0000-0000-000000000001',300),
 ('40000000-0000-0000-0000-000000000002','30000000-0000-0000-0000-000000000003','90000000-0000-0000-0000-000000000002','food_order','Order B','fixture','in_progress','30000000-0000-0000-0000-000000000001',300),
 ('40000000-0000-0000-0000-000000000003','30000000-0000-0000-0000-000000000003','90000000-0000-0000-0000-000000000003','food_order','Order C','fixture','in_progress','30000000-0000-0000-0000-000000000001',300);

insert into public.service_requests(
 id,organization_id,created_by,request_type,title,details,status,parent_request_id
) values
 ('50000000-0000-0000-0000-000000000001','30000000-0000-0000-0000-000000000002','10000000-0000-0000-0000-000000000001','delivery','Delivery A','fixture','in_progress','40000000-0000-0000-0000-000000000001'),
 ('50000000-0000-0000-0000-000000000002','30000000-0000-0000-0000-000000000002','10000000-0000-0000-0000-000000000002','delivery','Delivery B','fixture','in_progress','40000000-0000-0000-0000-000000000002'),
 ('50000000-0000-0000-0000-000000000003','30000000-0000-0000-0000-000000000002','10000000-0000-0000-0000-000000000003','delivery','Delivery C','fixture','in_progress','40000000-0000-0000-0000-000000000003');

insert into public.delivery_handoff_details(
 request_id,contact_name,contact_phone,dropoff_address,dropoff_latitude,dropoff_longitude,dropoff_city
) values
 ('40000000-0000-0000-0000-000000000001','Customer A','01000000001','Private address A',30.1,31.2,'Cairo'),
 ('40000000-0000-0000-0000-000000000002','Customer B','01000000002','Private address B',30.2,31.3,'Cairo'),
 ('40000000-0000-0000-0000-000000000003','Customer C','01000000003','Private address C',30.3,31.4,'Cairo');

insert into public.restaurant_order_items(id,request_id,restaurant_organization_id,item_name,quantity,line_total_egp) values
 ('60000000-0000-0000-0000-000000000001','40000000-0000-0000-0000-000000000001','30000000-0000-0000-0000-000000000001','Meal A',2,300),
 ('60000000-0000-0000-0000-000000000002','40000000-0000-0000-0000-000000000002','30000000-0000-0000-0000-000000000001','Meal B',2,300),
 ('60000000-0000-0000-0000-000000000003','40000000-0000-0000-0000-000000000001','30000000-0000-0000-0000-000000000001','Extra A',1,0),
 ('60000000-0000-0000-0000-000000000004','40000000-0000-0000-0000-000000000003','30000000-0000-0000-0000-000000000001','Meal C',2,300);

insert into public.delivery_courier_assignments(
 id,delivery_request_id,provider_organization_id,courier_user_id,assigned_by,status
) values
 ('70000000-0000-0000-0000-000000000001','50000000-0000-0000-0000-000000000001','30000000-0000-0000-0000-000000000002','10000000-0000-0000-0000-000000000001','20000000-0000-0000-0000-000000000001','accepted'),
 ('70000000-0000-0000-0000-000000000002','50000000-0000-0000-0000-000000000002','30000000-0000-0000-0000-000000000002','10000000-0000-0000-0000-000000000002','20000000-0000-0000-0000-000000000001','accepted'),
 ('70000000-0000-0000-0000-000000000003','50000000-0000-0000-0000-000000000003','30000000-0000-0000-0000-000000000002','10000000-0000-0000-0000-000000000003','20000000-0000-0000-0000-000000000001','accepted');
