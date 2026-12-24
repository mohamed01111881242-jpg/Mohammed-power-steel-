-- Disposable replay fixture for the RECOVERED historical candidate only.
-- It is intentionally not a production schema export and must never be applied to Supabase.
\set ON_ERROR_STOP on
create extension if not exists pgcrypto;
do $roles$ begin
  if not exists(select 1 from pg_roles where rolname='anon') then create role anon nologin; end if;
  if not exists(select 1 from pg_roles where rolname='authenticated') then create role authenticated nologin; end if;
end $roles$;
create schema auth;
create schema private;
create schema commercial;

create table auth.users(id uuid primary key);
create function auth.uid() returns uuid language sql stable as $$
  select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid
$$;

create table public.organizations(
  id uuid primary key,
  account_type text not null,
  is_listed boolean not null default true
);
create table public.memberships(
  user_id uuid not null references auth.users(id),
  organization_id uuid not null references public.organizations(id),
  member_role text not null default 'owner',
  primary key(user_id,organization_id)
);
create function private.is_org_member(p_org_id uuid) returns boolean
language sql stable security definer set search_path=''
as $$
  select exists(select 1 from public.memberships m where m.organization_id=p_org_id and m.user_id=auth.uid())
$$;
create function public.platform_feature_is_enabled(p_feature text) returns boolean
language sql stable as $$ select p_feature='delivery_orders' $$;

create table public.service_requests(
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id),
  created_by uuid not null references auth.users(id),
  request_type text not null check(request_type in ('food_order','delivery')),
  targeted_provider_organization_id uuid references public.organizations(id),
  title text not null,
  details text not null,
  city text,
  budget_min numeric,
  budget_max numeric,
  status text not null default 'open',
  is_public boolean not null default true,
  delivery_priority text not null default 'standard'
);
create table public.restaurant_menu_items(
  id uuid primary key,
  organization_id uuid not null references public.organizations(id),
  name text not null,
  price_egp numeric not null check(price_egp>=0),
  price_options jsonb not null default '[]'::jsonb,
  addons jsonb not null default '[]'::jsonb,
  is_available boolean not null default true
);
create table public.restaurant_order_items(
  id uuid primary key default gen_random_uuid(),
  request_id uuid not null references public.service_requests(id),
  restaurant_organization_id uuid not null references public.organizations(id),
  menu_item_id uuid references public.restaurant_menu_items(id),
  item_name text not null,
  variant_name text not null default 'السعر الأساسي',
  quantity integer not null check(quantity between 1 and 50),
  unit_price_egp numeric not null check(unit_price_egp>=0),
  addons jsonb not null default '[]'::jsonb check(jsonb_typeof(addons)='array' and jsonb_array_length(addons)<=20),
  extras_total_egp numeric not null default 0,
  line_total_egp numeric not null check(line_total_egp>=0)
);
create table public.delivery_handoff_details(
  request_id uuid primary key references public.service_requests(id),
  contact_name text not null,
  contact_phone text not null,
  dropoff_address text not null,
  dropoff_latitude double precision not null,
  dropoff_longitude double precision not null,
  dropoff_city text
);
create function public.save_food_order_handoff(
  uuid,uuid,text,text,text,double precision,double precision,text
) returns void language sql security definer set search_path=''
as $$
  insert into public.delivery_handoff_details
  values($1,$3,$4,$5,$6,$7,$8)
$$;

-- Commercial tables deliberately exist but contain no eligible tenant, branch or license.
create table commercial.business_tenants(id uuid primary key,status text not null);
create table commercial.tenant_organization_links(tenant_id uuid,organization_id uuid,status text);
create table commercial.tenant_licenses(id uuid primary key,tenant_id uuid,status text,starts_at timestamptz,ends_at timestamptz);
create table commercial.license_entitlements(license_id uuid,entitlement_key text,entitlement_value jsonb);
create table commercial.products(id uuid primary key,code text,lifecycle_status text);

insert into auth.users values('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa');
insert into public.organizations values
 ('11111111-1111-4111-8111-111111111111','customer',true),
 ('22222222-2222-4222-8222-222222222222','restaurant',true),
 ('33333333-3333-4333-8333-333333333333','restaurant',true);
insert into public.memberships values
 ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','11111111-1111-4111-8111-111111111111','owner');
insert into public.restaurant_menu_items(id,organization_id,name,price_egp) values
 ('44444444-4444-4444-8444-444444444444','22222222-2222-4222-8222-222222222222','وجبة اختبار',75),
 ('55555555-5555-4555-8555-555555555555','33333333-3333-4333-8333-333333333333','مطعم بلا ربط تجاري',120);

create function public.test_fail_order_item_insert() returns trigger language plpgsql as $$
begin
  if current_setting('test.fail_item_insert',true)='on' then
    raise exception 'injected item-write failure for rollback verification';
  end if;
  return new;
end $$;
create trigger test_fail_order_item_insert before insert on public.restaurant_order_items
for each row execute function public.test_fail_order_item_insert();

create function public.test_delay_order_insert() returns trigger language plpgsql as $$
begin
  if current_setting('test.delay_order_insert',true)='on' then perform pg_sleep(0.8); end if;
  return new;
end $$;
create trigger test_delay_order_insert before insert on public.service_requests
for each row execute function public.test_delay_order_insert();
