create extension if not exists pgcrypto;
do $roles$ begin
 if not exists(select 1 from pg_roles where rolname='anon') then create role anon nologin; end if;
 if not exists(select 1 from pg_roles where rolname='authenticated') then create role authenticated nologin; end if;
end $roles$;
create schema auth; create schema commercial;
create function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid $$;
grant usage on schema auth to anon,authenticated; grant execute on function auth.uid() to anon,authenticated;
create table public.organizations(id uuid primary key,account_type text not null,is_listed boolean not null default true,name text not null,description text,city text,phone text);
create table public.memberships(user_id uuid not null,organization_id uuid not null references public.organizations(id),member_role text not null,primary key(user_id,organization_id));
create table public.restaurant_menu_items(id uuid primary key default gen_random_uuid(),organization_id uuid not null references public.organizations(id),name text not null,description text,category text,price_egp numeric not null default 0,image_url text,price_options jsonb not null default '[]',addons jsonb not null default '[]',is_available boolean not null default true,display_order integer not null default 0);
grant select on public.organizations,public.memberships to authenticated; grant select,insert,update,delete on public.restaurant_menu_items to authenticated;
create table commercial.business_tenants(id uuid primary key,status text not null,display_name text not null);
create table commercial.tenant_branding(tenant_id uuid primary key references commercial.business_tenants(id),brand_name text,logo_url text,primary_color text,accent_color text,public_slug text,public_enabled boolean not null default false,custom_domain_status text,custom_domain text);
create table commercial.tenant_organization_links(tenant_id uuid not null references commercial.business_tenants(id),organization_id uuid not null references public.organizations(id),unit_type text not null,status text not null,primary key(tenant_id,organization_id));
create table commercial.tenant_branches(tenant_id uuid not null references commercial.business_tenants(id),branch_organization_id uuid not null references public.organizations(id),branch_status text not null);
create table commercial.products(id uuid primary key,code text not null,lifecycle_status text not null);
create table commercial.tenant_licenses(id uuid primary key,tenant_id uuid not null references commercial.business_tenants(id),product_id uuid not null references commercial.products(id),status text not null,starts_at timestamptz,ends_at timestamptz,grace_ends_at timestamptz);
create table commercial.license_entitlements(id uuid primary key,license_id uuid not null references commercial.tenant_licenses(id),entitlement_key text not null,entitlement_value jsonb not null);
insert into public.organizations values
('11111111-1111-4111-8111-111111111111','restaurant',true,'مطعم ألف','وصف','القاهرة','01000000000'),
('22222222-2222-4222-8222-222222222222','restaurant',true,'مطعم باء','وصف','الجيزة','01100000000');
insert into public.memberships values
('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','11111111-1111-4111-8111-111111111111','owner'),
('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','11111111-1111-4111-8111-111111111111','staff'),
 ('dddddddd-dddd-4ddd-8ddd-dddddddddddd','11111111-1111-4111-8111-111111111111','manager'),
('cccccccc-cccc-4ccc-8ccc-cccccccccccc','22222222-2222-4222-8222-222222222222','owner');
insert into public.restaurant_menu_items(id,organization_id,name,category,price_egp) values
('33333333-3333-4333-8333-333333333333','11111111-1111-4111-8111-111111111111','ساندوتش اختبار','وجبات',75),
('44444444-4444-4444-8444-444444444444','22222222-2222-4222-8222-222222222222','وجبة خاصة','سندوتشات',90);
insert into commercial.business_tenants values
('55555555-5555-4555-8555-555555555555','active','معارف ألف'),
('66666666-6666-4666-8666-666666666666','active','معارف باء');
insert into commercial.tenant_branding(tenant_id,brand_name,public_slug,public_enabled) values
('55555555-5555-4555-8555-555555555555','معارف ألف','tenant-alpha',true),
('66666666-6666-4666-8666-666666666666','معارف باء','tenant-beta',false);
insert into commercial.tenant_organization_links values
('55555555-5555-4555-8555-555555555555','11111111-1111-4111-8111-111111111111','restaurant','active'),
('66666666-6666-4666-8666-666666666666','22222222-2222-4222-8222-222222222222','restaurant','active');
insert into commercial.products values('77777777-7777-4777-8777-777777777777','digital_menu','available');
insert into commercial.tenant_licenses(id,tenant_id,product_id,status) values
('88888888-8888-4888-8888-888888888888','55555555-5555-4555-8555-555555555555','77777777-7777-4777-8777-777777777777','active'),
('99999999-9999-4999-8999-999999999999','66666666-6666-4666-8666-666666666666','77777777-7777-4777-8777-777777777777','active');
insert into commercial.license_entitlements values
('abababab-abab-4bab-8bab-abababababab','88888888-8888-4888-8888-888888888888','restaurants.max','3'),
('bcbcbcbc-bcbc-4cbc-8cbc-bcbcbcbcbcbc','99999999-9999-4999-8999-999999999999','restaurants.max','3');
