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
create table public.platform_feature_controls(feature_key text primary key,enabled boolean not null);
insert into public.platform_feature_controls(feature_key,enabled) values
 ('maintenance_mode',false),('delivery_orders',true);
create function public.platform_feature_is_enabled(p_feature text) returns boolean
language sql stable set search_path=''
as $$
 select case
  when p_feature='maintenance_mode'
   then coalesce((select enabled from public.platform_feature_controls where feature_key='maintenance_mode'),false)
  when coalesce((select enabled from public.platform_feature_controls where feature_key='maintenance_mode'),false)
   then false
  else coalesce((select enabled from public.platform_feature_controls where feature_key=p_feature),true)
 end
$$;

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
alter table public.service_requests add column created_at timestamptz not null default now();
create table public.test_subscription_access(organization_id uuid primary key,features jsonb not null default '{}'::jsonb);
create function public.get_organization_subscription_access(p_org_id uuid) returns jsonb
language sql stable set search_path=''
as $$ select jsonb_build_object('features',coalesce((select features from public.test_subscription_access where organization_id=p_org_id),'{}'::jsonb)) $$;
create function private.enforce_subscription_limits() returns trigger
language plpgsql security definer set search_path=''
as $$
declare v_org_id uuid;v_limit integer;v_used integer;v_features jsonb;
begin
 if (select auth.uid()) is null then return new; end if;
 if tg_table_name<>'service_requests' then raise exception 'Unsupported quota table'; end if;
 v_org_id:=new.organization_id;
 perform pg_advisory_xact_lock(hashtextextended(v_org_id::text,0));
 v_features:=coalesce(public.get_organization_subscription_access(v_org_id)->'features','{}'::jsonb);
 v_limit:=coalesce(nullif(v_features->>'monthly_requests','')::integer,2147483647);
 select count(*)::integer into v_used from public.service_requests r
 where r.organization_id=v_org_id and r.created_at>=date_trunc('month',now());
 if v_used>=v_limit then
  raise exception using errcode='P0001',message='Monthly request limit reached';
 end if;
 return new;
end $$;
create trigger enforce_request_plan_limit before insert on public.service_requests
for each row execute function private.enforce_subscription_limits();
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
 p_request_id uuid,p_restaurant_organization_id uuid,p_contact_name text,
 p_contact_phone text,p_dropoff_address text,p_dropoff_latitude double precision,
 p_dropoff_longitude double precision,p_dropoff_city text
) returns void language plpgsql security definer set search_path=''
as $$
declare v_request public.service_requests%rowtype;
begin
 if auth.uid() is null then
  raise exception 'Sign in is required' using errcode='42501';
 end if;
 select r.* into v_request from public.service_requests r
 where r.id=p_request_id and r.request_type='food_order'
  and r.targeted_provider_organization_id=p_restaurant_organization_id
 for update;
 if v_request.id is null then
  raise exception 'Food order for the selected restaurant was not found';
 end if;
 if v_request.created_by is distinct from auth.uid()
  and not private.is_org_member(v_request.organization_id) then
  raise exception 'Customer access required' using errcode='42501';
 end if;
 if not exists(select 1 from public.organizations o
  where o.id=p_restaurant_organization_id and o.account_type='restaurant') then
  raise exception 'Selected provider is not a restaurant';
 end if;
 if nullif(trim(p_contact_name),'') is null
  or length(regexp_replace(coalesce(p_contact_phone,''),'[^0-9]','','g')) not between 8 and 15
  or nullif(trim(p_dropoff_address),'') is null
  or nullif(trim(p_dropoff_city),'') is null
  or p_dropoff_latitude is null or p_dropoff_latitude not between -90 and 90
  or p_dropoff_longitude is null or p_dropoff_longitude not between -180 and 180 then
  raise exception 'Complete contact, city, address and valid map coordinates are required';
 end if;
 insert into public.delivery_handoff_details(
  request_id,contact_name,contact_phone,dropoff_address,
  dropoff_latitude,dropoff_longitude,dropoff_city,updated_at
 ) values(
  p_request_id,trim(p_contact_name),trim(p_contact_phone),trim(p_dropoff_address),
  p_dropoff_latitude,p_dropoff_longitude,trim(p_dropoff_city),now()
 ) on conflict(request_id) do update set
  contact_name=excluded.contact_name,contact_phone=excluded.contact_phone,
  dropoff_address=excluded.dropoff_address,dropoff_latitude=excluded.dropoff_latitude,
  dropoff_longitude=excluded.dropoff_longitude,dropoff_city=excluded.dropoff_city,
  updated_at=now();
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


-- Mirror the live constraints relevant to the proposal's write path.
alter table public.service_requests
 add constraint service_requests_created_by_fkey foreign key(created_by) references auth.users(id),
 add constraint service_requests_organization_id_fkey foreign key(organization_id) references public.organizations(id) on delete cascade,
 add constraint service_requests_targeted_provider_organization_id_fkey foreign key(targeted_provider_organization_id) references public.organizations(id) on delete restrict,
 add constraint service_requests_parent_request_id_fkey foreign key(parent_request_id) references public.service_requests(id) on delete cascade,
 add constraint service_requests_request_type_check check(request_type in ('execution','contracting','manufacturing','materials','worker','product','other','food_order','delivery')),
 add constraint service_requests_status_check check(status in ('draft','open','in_progress','completed','cancelled')),
 add constraint service_requests_delivery_priority_check check(delivery_priority in ('standard','urgent')),
 add constraint service_requests_targeted_provider_food_order_check check(targeted_provider_organization_id is null or request_type='food_order'),
 add constraint service_requests_budget_min_check check(budget_min is null or budget_min>=0),
 add constraint service_requests_budget_max_check check(budget_max is null or budget_max>=0),
 add constraint service_requests_budget_order_check check(budget_min is null or budget_max is null or budget_max>=budget_min);
alter table public.restaurant_menu_items
 add constraint restaurant_menu_items_organization_id_fkey foreign key(organization_id) references public.organizations(id),
 add constraint restaurant_menu_items_price_check check(price_egp>=0);
alter table public.restaurant_order_items
 add constraint restaurant_order_items_request_id_fkey foreign key(request_id) references public.service_requests(id) on delete cascade,
 add constraint restaurant_order_items_restaurant_organization_id_fkey foreign key(restaurant_organization_id) references public.organizations(id) on delete restrict,
 add constraint restaurant_order_items_menu_item_id_fkey foreign key(menu_item_id) references public.restaurant_menu_items(id) on delete set null,
 add constraint restaurant_order_items_quantity_check check(quantity between 1 and 50),
 add constraint restaurant_order_items_unit_price_egp_check check(unit_price_egp>=0),
 add constraint restaurant_order_items_extras_total_egp_check check(extras_total_egp>=0),
 add constraint restaurant_order_items_line_total_egp_check check(line_total_egp>=0),
 add constraint restaurant_order_items_total_check check(line_total_egp=round((unit_price_egp+extras_total_egp)*quantity,2)),
 add constraint restaurant_order_items_item_name_check check(length(trim(item_name)) between 1 and 160),
 add constraint restaurant_order_items_variant_name_check check(length(variant_name)<=120),
 add constraint restaurant_order_items_addons_check check(jsonb_typeof(addons)='array' and jsonb_array_length(addons)<=20);
alter table public.delivery_handoff_details
 add constraint delivery_handoff_details_request_id_fkey foreign key(request_id) references public.service_requests(id) on delete cascade,
 add constraint delivery_handoff_details_contact_name_check check(length(trim(contact_name)) between 2 and 120),
 add constraint delivery_handoff_details_contact_phone_check check(length(regexp_replace(contact_phone,'[^0-9]','','g')) between 8 and 15),
 add constraint delivery_handoff_details_dropoff_address_check check(length(trim(dropoff_address)) between 5 and 500),
 add constraint delivery_handoff_details_dropoff_latitude_check check(dropoff_latitude between -90 and 90),
 add constraint delivery_handoff_details_dropoff_longitude_check check(dropoff_longitude between -180 and 180);
create unique index service_requests_one_delivery_child_idx on public.service_requests(parent_request_id)
 where parent_request_id is not null and request_type='delivery';

insert into auth.users values
 ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'),
 ('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb');
insert into public.organizations values
 ('11111111-1111-4111-8111-111111111111','customer',true),
 ('22222222-2222-4222-8222-222222222222','restaurant',true),
 ('33333333-3333-4333-8333-333333333333','restaurant',true),
 ('44444444-4444-4444-8444-444444444444','restaurant',true),
 ('eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee','restaurant',true);
insert into public.memberships values
 ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','11111111-1111-4111-8111-111111111111','owner'),
 ('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','11111111-1111-4111-8111-111111111111','owner');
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
