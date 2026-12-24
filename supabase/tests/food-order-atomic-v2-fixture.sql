-- Isolated, disposable fixture for atomic v2 proposal validation only.
-- Not a production schema dump. Never apply to Supabase.
\set ON_ERROR_STOP on
create schema extensions;
create extension pgcrypto with schema extensions;
create schema auth;
create schema private;
create schema commercial;
do $roles$ begin
  if not exists(select 1 from pg_roles where rolname='anon') then create role anon nologin; end if;
  if not exists(select 1 from pg_roles where rolname='authenticated') then create role authenticated nologin; end if;
end $roles$;
create table auth.users(id uuid primary key);
create function auth.uid() returns uuid language sql stable as $$
 select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid
$$;
create table public.organizations(id uuid primary key,account_type text not null,is_listed boolean not null default true);
create table public.memberships(user_id uuid not null,organization_id uuid not null,member_role text not null default 'owner',primary key(user_id,organization_id));
create function private.is_org_member(p_org_id uuid) returns boolean
language sql stable security definer set search_path=''
as $$ select exists(select 1 from public.memberships m where m.organization_id=p_org_id and m.user_id=auth.uid()) $$;
create function public.platform_feature_is_enabled(p_feature text) returns boolean
language sql stable as $$ select p_feature='delivery_orders' $$;

create table public.service_requests(
 id uuid primary key default gen_random_uuid(),
 organization_id uuid not null,
 created_by uuid not null,
 request_type text not null,
 targeted_provider_organization_id uuid,
 title text not null,details text not null,city text,
 budget_min numeric,budget_max numeric,status text not null default 'open',
 is_public boolean not null default true,delivery_priority text not null default 'standard',
 parent_request_id uuid,delivery_fee_egp numeric
);
create table public.restaurant_menu_items(
 id uuid primary key,organization_id uuid not null,name text not null,
 price_egp numeric not null,price_options jsonb not null default '[]',
 addons jsonb not null default '[]',is_available boolean not null default true
);
create table public.restaurant_order_items(
 id uuid primary key default gen_random_uuid(),request_id uuid not null,
 restaurant_organization_id uuid not null,menu_item_id uuid,item_name text not null,
 variant_name text not null default 'السعر الأساسي',quantity integer not null,
 unit_price_egp numeric not null,addons jsonb not null default '[]',
 extras_total_egp numeric not null default 0,line_total_egp numeric not null
);
create table public.delivery_handoff_details(
 request_id uuid primary key,contact_name text not null,contact_phone text not null,
 dropoff_address text not null,dropoff_latitude double precision not null,
 dropoff_longitude double precision not null,dropoff_city text,
 updated_at timestamptz not null default now()
);
create function public.save_food_order_handoff(
 uuid,uuid,text,text,text,double precision,double precision,text
) returns void language plpgsql security definer set search_path=''
as $$
begin
 insert into public.delivery_handoff_details(request_id,contact_name,contact_phone,dropoff_address,dropoff_latitude,dropoff_longitude,dropoff_city)
 values($1,$3,$4,$5,$6,$7,$8);
end $$;

create table commercial.business_tenants(id uuid primary key,status text not null);
create table commercial.tenant_organization_links(
 tenant_id uuid not null,organization_id uuid not null,unit_type text not null,status text not null
);
create table commercial.tenant_branches(
 tenant_id uuid not null,brand_organization_id uuid not null,branch_organization_id uuid not null,branch_status text not null
);
create table commercial.products(id uuid primary key,code text not null,lifecycle_status text not null);
create table commercial.tenant_branding(
 tenant_id uuid primary key,public_enabled boolean not null,public_slug text,
 custom_domain text,custom_domain_status text not null default 'not_requested'
);
create table commercial.tenant_licenses(
 id uuid primary key,tenant_id uuid not null,product_id uuid not null,status text not null,
 starts_at timestamptz,ends_at timestamptz,grace_ends_at timestamptz
);
create table commercial.license_entitlements(
 license_id uuid not null,entitlement_key text not null,entitlement_value jsonb not null
);
create table commercial.owner_access_policies(
 scope_type text not null,scope_id uuid not null,capability_key text not null,is_allowed boolean not null
);
create function private.commercial_scope_access_allowed(p_scope_type text,p_scope_id uuid,p_capability_key text)
returns boolean language sql stable security definer set search_path=''
as $$
 select coalesce((select p.is_allowed from commercial.owner_access_policies p
 where p.scope_type=p_scope_type and p.scope_id=p_scope_id and p.capability_key=p_capability_key),false)
$$;

insert into auth.users values('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa');
insert into public.organizations values
 ('11111111-1111-4111-8111-111111111111','customer',true),
 ('22222222-2222-4222-8222-222222222222','restaurant',true),
 ('33333333-3333-4333-8333-333333333333','restaurant',true),
 ('44444444-4444-4444-8444-444444444444','restaurant',true),
 ('eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee','restaurant',true);
insert into public.memberships values
 ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','11111111-1111-4111-8111-111111111111','owner');
insert into public.restaurant_menu_items(id,organization_id,name,price_egp,addons) values
 ('55555555-5555-4555-8555-555555555555','22222222-2222-4222-8222-222222222222','وجبة أساسية',75,'[{"name":"جبنة إضافية","price":10}]'),
 ('66666666-6666-4666-8666-666666666666','33333333-3333-4333-8333-333333333333','وجبة فرع',80,'[]'),
 ('77777777-7777-4777-8777-777777777777','44444444-4444-4444-8444-444444444444','مطعم بلا ربط',90,'[]'),
 ('ffffffff-ffff-4fff-8fff-ffffffffffff','eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee','منتج قيد التطوير',95,'[]');

insert into commercial.business_tenants values
 ('88888888-8888-4888-8888-888888888888','active'),
 ('99999999-9999-4999-8999-999999999999','active');
insert into commercial.tenant_organization_links values
 ('88888888-8888-4888-8888-888888888888','22222222-2222-4222-8222-222222222222','restaurant','active'),
 ('99999999-9999-4999-8999-999999999999','eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee','restaurant','active');
insert into commercial.tenant_branches values
 ('88888888-8888-4888-8888-888888888888','22222222-2222-4222-8222-222222222222','33333333-3333-4333-8333-333333333333','active');
insert into commercial.products values
 ('aaaaaaaa-1111-4111-8111-111111111111','digital_menu','available'),
 ('bbbbbbbb-1111-4111-8111-111111111111','maaref_core','in_development');
insert into commercial.tenant_branding values
 ('88888888-8888-4888-8888-888888888888',true,'test-menu',null,'not_requested'),
 ('99999999-9999-4999-8999-999999999999',true,'dev-menu',null,'not_requested');
insert into commercial.tenant_licenses values
 ('cccccccc-1111-4111-8111-111111111111','88888888-8888-4888-8888-888888888888','aaaaaaaa-1111-4111-8111-111111111111','active',now()-interval '1 day',now()+interval '30 days',null),
 ('dddddddd-1111-4111-8111-111111111111','99999999-9999-4999-8999-999999999999','bbbbbbbb-1111-4111-8111-111111111111','active',now()-interval '1 day',now()+interval '30 days',null);
insert into commercial.license_entitlements values
 ('cccccccc-1111-4111-8111-111111111111','restaurants.max','3'::jsonb),
 ('dddddddd-1111-4111-8111-111111111111','restaurants.max','2'::jsonb);
insert into commercial.owner_access_policies values
 ('tenant','88888888-8888-4888-8888-888888888888','tenant.manage_restaurants',true),
 ('tenant','99999999-9999-4999-8999-999999999999','tenant.manage_restaurants',true);

create function public.test_fail_order_item_insert() returns trigger language plpgsql as $$
begin
 if current_setting('test.fail_item_insert',true)='on' then
  raise exception 'injected item insert failure';
 end if;
 return new;
end $$;
create trigger test_fail_order_item_insert before insert on public.restaurant_order_items
for each row execute function public.test_fail_order_item_insert();

create function public.test_delay_order_insert_v2() returns trigger language plpgsql as $$
begin
 if current_setting('test.delay_order_insert_v2',true)='on' then perform pg_sleep(0.8); end if;
 return new;
end $$;
create trigger test_delay_order_insert_v2 before insert on public.service_requests
for each row execute function public.test_delay_order_insert_v2();
