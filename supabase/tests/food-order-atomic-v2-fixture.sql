-- Disposable PostgreSQL fixture only. Mirrors the live columns/constraints used by the proposal.
\set ON_ERROR_STOP on
create schema if not exists extensions;
create extension if not exists pgcrypto with schema extensions;
create schema if not exists auth;
create schema if not exists private;
create table if not exists auth.users(id uuid primary key);
alter table auth.users add column if not exists email text;
alter table auth.users add column if not exists raw_user_meta_data jsonb not null default '{}'::jsonb;
create schema if not exists commercial;

-- Minimal exact-column commercial authorization fixture for the checkout gate.
create table commercial.products(
 id uuid primary key, code text not null, lifecycle_status text not null
);
create table commercial.business_tenants(
 id uuid primary key, display_name text not null default 'Fixture tenant',
 source_type text not null, reseller_id uuid,
 status text not null, mapped_organization_id uuid not null
);
create table commercial.resellers(
 id uuid primary key, status text not null,
 contract_starts_at timestamptz, contract_ends_at timestamptz
);
create table commercial.reseller_product_grants(
 reseller_id uuid not null, product_id uuid not null,
 valid_from timestamptz not null, valid_until timestamptz, revoked_at timestamptz
);
create table commercial.tenant_organization_links(
 tenant_id uuid not null, organization_id uuid not null,
 unit_type text not null, status text not null
);
create table commercial.tenant_branches(
 tenant_id uuid not null, brand_organization_id uuid not null,
 branch_organization_id uuid not null, branch_status text not null
);
create table commercial.tenant_licenses(
 id uuid primary key, tenant_id uuid not null, product_id uuid not null,
 reseller_id uuid, status text not null, starts_at timestamptz,
 ends_at timestamptz, grace_ends_at timestamptz
);
create table commercial.license_entitlements(
 license_id uuid not null, entitlement_key text not null, entitlement_value jsonb not null
);
create table commercial.owner_access_policies(
 scope_type text not null, scope_id uuid not null, capability_key text not null,
 is_allowed boolean not null, primary key(scope_type,scope_id,capability_key)
);
create table commercial.tenant_branding(
 tenant_id uuid primary key, brand_name text, logo_url text,
 primary_color text not null default '#123456', accent_color text not null default '#abcdef',
 public_slug text, custom_domain text, custom_domain_status text not null default 'not_configured',
 public_enabled boolean not null default false,
 created_at timestamptz not null default now(), updated_at timestamptz not null default now()
);
create table commercial.tenant_memberships(
 tenant_id uuid not null, user_id uuid not null,
 member_role text not null, membership_status text not null
);
create table commercial.audit_log(
 actor_user_id uuid, action text not null, entity_table text not null,
 entity_id uuid not null, metadata jsonb not null default '{}'::jsonb
);
create or replace function private.commercial_scope_access_allowed(
 p_scope_type text,p_scope_id uuid,p_capability_key text
) returns boolean language sql stable security definer set search_path='' as $scope$
 select exists(select 1 from commercial.owner_access_policies p
  where p.scope_type=p_scope_type and p.scope_id=p_scope_id
   and p.capability_key=p_capability_key and p.is_allowed)
$scope$;
do $$ begin
  if not exists(select 1 from pg_roles where rolname='anon') then create role anon nologin; end if;
  if not exists(select 1 from pg_roles where rolname='authenticated') then create role authenticated nologin; end if;
  if not exists(select 1 from pg_roles where rolname='service_role') then create role service_role nologin bypassrls; end if;
end $$;
create or replace function auth.uid() returns uuid language sql stable as $$
  select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid
$$;
create table public.organizations(
 id uuid primary key,
 name text not null,
 account_type text not null,
 is_listed boolean not null default true,
 description text not null default '',
 city text,
 phone text
);
create table public.restaurant_pickup_locations(
 restaurant_organization_id uuid primary key references public.organizations(id) on delete cascade,
 pickup_address text not null check(char_length(trim(pickup_address)) between 3 and 300),
 pickup_latitude double precision not null check(pickup_latitude between -90 and 90),
 pickup_longitude double precision not null check(pickup_longitude between -180 and 180),
 gps_accuracy_m double precision not null check(gps_accuracy_m between 0 and 100),
 updated_by uuid references auth.users(id),
 updated_at timestamptz not null default now()
);
alter table public.restaurant_pickup_locations enable row level security;
revoke all on public.restaurant_pickup_locations from anon,authenticated;

create table public.restaurant_operating_hours(
 id uuid primary key default gen_random_uuid(),
 restaurant_organization_id uuid not null references public.organizations(id) on delete cascade,
 weekday smallint not null check(weekday>=0 and weekday<=6),
 opens_at time not null,
 closes_at time not null,
 is_closed boolean not null default false,
 timezone text not null default 'Africa/Cairo',
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 unique(restaurant_organization_id,weekday)
);
alter table public.restaurant_operating_hours enable row level security;
revoke all on public.restaurant_operating_hours from anon,authenticated;

create table public.profiles(
 id uuid primary key,
 full_name text not null default '',
 phone text
);
create table public.platform_admins(
 user_id uuid primary key,
 granted_at timestamptz not null default now(),
 note text
);
create table public.platform_admin_staff(
 user_id uuid primary key,
 permissions text[] not null default '{}',
 is_active boolean not null default true
);
create table public.platform_courier_profiles(user_id uuid primary key);
create table public.delivery_courier_profiles(courier_user_id uuid primary key);
create table public.maaref_notification_preferences(
 user_id uuid primary key,
 push_enabled boolean not null default false,
 whatsapp_enabled boolean not null default false,
 whatsapp_phone text,
 whatsapp_consent_at timestamptz
);

-- Match the deployed baseline grants before the anon guard and owner-only send proposals run.
create or replace function public.admin_list_notification_batches()
returns table(batch_id uuid,title text,body text,target_type text,sector text,created_at timestamptz,
 recipient_count bigint,read_count bigint,push_sent bigint,push_pending bigint,
 whatsapp_sent bigint,whatsapp_pending bigint,whatsapp_failed bigint)
language sql as $stub$ select null::uuid,null::text,null::text,null::text,null::text,null::timestamptz,
 0::bigint,0::bigint,0::bigint,0::bigint,0::bigint,0::bigint,0::bigint where false $stub$;
create or replace function public.admin_search_notification_recipients(p_query text)
returns table(user_id uuid,display_name text,email text,phone text,account_type text)
language sql as $stub$ select null::uuid,null::text,null::text,null::text,null::text where false $stub$;
create or replace function public.admin_send_platform_notification(
 p_target_type text,p_user_id uuid,p_sector text,p_title text,p_body text,
 p_target_path text default '/'::text,p_channels text[] default array['in_app'::text]
)
returns jsonb language sql as $stub$ select '{}'::jsonb $stub$;
revoke all on function public.admin_list_notification_batches() from public;
revoke all on function public.admin_search_notification_recipients(text) from public;
revoke all on function public.admin_send_platform_notification(text,uuid,text,text,text,text,text[]) from public;
grant execute on function public.admin_list_notification_batches() to anon,authenticated,service_role;
grant execute on function public.admin_search_notification_recipients(text) to anon,authenticated,service_role;
grant execute on function public.admin_send_platform_notification(text,uuid,text,text,text,text,text[]) to anon,authenticated,service_role;

create table public.memberships(
 id uuid primary key default gen_random_uuid(),
 organization_id uuid not null references public.organizations(id),
 user_id uuid not null,
 member_role text not null default 'owner'
);
create or replace function private.is_org_member(p_org uuid) returns boolean
language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.memberships m where m.organization_id=p_org and m.user_id=(select auth.uid()))
$$;
create or replace function public.platform_feature_is_enabled(p_feature_key text) returns boolean
language sql stable set search_path='' as $feature$
 select case when p_feature_key='delivery_orders'
   then coalesce(nullif(current_setting('maaref.delivery_orders_enabled',true),''),'true')::boolean
   else true end
$feature$;

create table public.service_requests(
 id uuid primary key default gen_random_uuid(),
 organization_id uuid not null references public.organizations(id) on delete cascade,
 created_by uuid not null,
 request_type text not null check(request_type in ('execution','contracting','manufacturing','materials','worker','product','other','food_order','delivery')),
 title text not null,
 details text not null,
 city text,
 budget_min numeric,
 budget_max numeric check(budget_max is null or budget_max>=0),
 status text not null default 'open' check(status in ('draft','open','in_progress','completed','cancelled')),
 is_public boolean not null default true,
 parent_request_id uuid references public.service_requests(id) on delete cascade,
 delivery_fee_egp numeric check(delivery_fee_egp is null or delivery_fee_egp>=0),
 delivery_priority text not null default 'standard' check(delivery_priority in ('standard','urgent')),
 targeted_provider_organization_id uuid references public.organizations(id) on delete restrict,
 created_at timestamptz not null default now()
);
create table public.restaurant_menu_items(
 id uuid primary key default gen_random_uuid(),
 organization_id uuid not null references public.organizations(id) on delete cascade,
 name text not null check(length(trim(name))>0),
 description text not null default '',
 category text not null default 'عام',
 price_egp numeric not null check(price_egp>=0),
 image_url text,
 is_available boolean not null default true,
 display_order integer not null default 0,
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 addons jsonb not null default '[]'::jsonb check(jsonb_typeof(addons)='array' and jsonb_array_length(addons)<=20),
 price_options jsonb not null default '[]'::jsonb check(jsonb_typeof(price_options)='array')
);
create table public.restaurant_order_items(
 id uuid primary key default gen_random_uuid(),
 request_id uuid not null references public.service_requests(id) on delete cascade,
 restaurant_organization_id uuid not null references public.organizations(id) on delete restrict,
 menu_item_id uuid references public.restaurant_menu_items(id) on delete set null,
 item_name text not null check(length(trim(item_name)) between 1 and 160),
 variant_name text not null default 'السعر الأساسي' check(length(variant_name)<=120),
 quantity integer not null check(quantity between 1 and 50),
 unit_price_egp numeric not null check(unit_price_egp>=0),
 addons jsonb not null default '[]'::jsonb check(jsonb_typeof(addons)='array' and jsonb_array_length(addons)<=20),
 extras_total_egp numeric not null default 0 check(extras_total_egp>=0),
 line_total_egp numeric not null check(line_total_egp>=0),
 check(line_total_egp=round((unit_price_egp+extras_total_egp)*quantity,2))
);
create table public.delivery_handoff_details(
 request_id uuid primary key references public.service_requests(id) on delete cascade,
 contact_name text not null check(length(trim(contact_name)) between 2 and 120),
 contact_phone text not null check(length(regexp_replace(contact_phone,'[^0-9]','','g')) between 8 and 15),
 dropoff_address text not null check(length(trim(dropoff_address)) between 5 and 500),
 dropoff_latitude double precision not null check(dropoff_latitude between -90 and 90),
 dropoff_longitude double precision not null check(dropoff_longitude between -180 and 180),
 updated_at timestamptz not null default now(),
 dropoff_city text
);

-- Test-only SECURITY DEFINER probes preserve production-like denial of direct handoff SELECT.
create or replace function private.fixture_handoff_count() returns integer
language sql security definer set search_path='' as $probe$
 select count(*)::integer from public.delivery_handoff_details;
$probe$;
create or replace function private.fixture_handoff_matches(
 p_request_id uuid,p_city text,p_latitude double precision,p_longitude double precision
) returns boolean
language sql security definer set search_path='' as $probe$
 select exists(
  select 1 from public.delivery_handoff_details
  where request_id=p_request_id and dropoff_city=p_city
    and dropoff_latitude=p_latitude and dropoff_longitude=p_longitude
 );
$probe$;
revoke all on function private.fixture_handoff_count() from public;
revoke all on function private.fixture_handoff_matches(uuid,text,double precision,double precision) from public;
grant execute on function private.fixture_handoff_count() to authenticated;
grant execute on function private.fixture_handoff_matches(uuid,text,double precision,double precision) to authenticated;

-- Failure injection proves that a late handoff-write error rolls back all parent/child rows.
create or replace function private.fixture_fail_handoff_insert() returns trigger
language plpgsql set search_path='' as $fixture$
begin
 if coalesce(current_setting('maaref.fail_handoff_insert',true),'false')='true' then
  raise exception 'fixture injected handoff failure' using errcode='55000';
 end if;
 return new;
end
$fixture$;
create trigger fixture_fail_handoff_insert
before insert on public.delivery_handoff_details
for each row execute function private.fixture_fail_handoff_insert();
grant usage on schema public,private,auth,extensions to anon,authenticated;
grant execute on function auth.uid() to anon,authenticated;
grant execute on function private.is_org_member(uuid) to anon,authenticated;
grant execute on function public.platform_feature_is_enabled(text) to anon,authenticated;

insert into public.organizations(id,name,account_type,is_listed) values
('10000000-0000-4000-8000-000000000001','Fixture Customer','customer',true),
('20000000-0000-4000-8000-000000000001','Fixture Restaurant','restaurant',true),
('30000000-0000-4000-8000-000000000001','Other Customer','customer',true),
('20000000-0000-4000-8000-000000000002','Unlicensed Restaurant','restaurant',true),
('20000000-0000-4000-8000-000000000003','Reseller Restaurant','restaurant',true),
('20000000-0000-4000-8000-000000000004','Expired License Restaurant','restaurant',true),
('20000000-0000-4000-8000-000000000005','Development Product Restaurant','restaurant',true),
('20000000-0000-4000-8000-000000000006','Missing Checkout Permission Restaurant','restaurant',true),
('20000000-0000-4000-8000-000000000007','Standalone Marketplace Restaurant','restaurant',true),
('20000000-0000-4000-8000-000000000008','Tenant Branch Restaurant','restaurant',true),
('20000000-0000-4000-8000-000000000009','Missing Menu Pilot Permission Restaurant','restaurant',true);
insert into public.memberships(organization_id,user_id,member_role) values
('10000000-0000-4000-8000-000000000001','90000000-0000-4000-8000-000000000001','owner');
insert into public.memberships(organization_id,user_id,member_role) values
('20000000-0000-4000-8000-000000000006','90000000-0000-4000-8000-000000000005','manager'),
('20000000-0000-4000-8000-000000000003','90000000-0000-4000-8000-000000000006','admin');
insert into public.memberships(organization_id,user_id,member_role) values
('20000000-0000-4000-8000-000000000001','90000000-0000-4000-8000-000000000014','employee');
insert into commercial.products(id,code,lifecycle_status) values
('a0000000-0000-4000-8000-000000000001','digital_menu','pilot'),
('a0000000-0000-4000-8000-000000000002','maaref_core','in_development');
insert into commercial.business_tenants(id,source_type,reseller_id,status,mapped_organization_id) values
('a1000000-0000-4000-8000-000000000001','direct',null,'active','20000000-0000-4000-8000-000000000001'),
('a1000000-0000-4000-8000-000000000002','reseller','a3000000-0000-4000-8000-000000000001','active','20000000-0000-4000-8000-000000000003'),
('a1000000-0000-4000-8000-000000000003','direct',null,'active','20000000-0000-4000-8000-000000000002'),
('a1000000-0000-4000-8000-000000000004','direct',null,'active','20000000-0000-4000-8000-000000000004'),
('a1000000-0000-4000-8000-000000000005','direct',null,'active','20000000-0000-4000-8000-000000000005'),
('a1000000-0000-4000-8000-000000000006','direct',null,'active','20000000-0000-4000-8000-000000000006'),
('a1000000-0000-4000-8000-000000000007','direct',null,'active','20000000-0000-4000-8000-000000000009');
insert into commercial.resellers(id,status,contract_starts_at,contract_ends_at) values
('a3000000-0000-4000-8000-000000000001','active',now()-interval '1 day',now()+interval '30 days');
insert into commercial.reseller_product_grants(reseller_id,product_id,valid_from,valid_until,revoked_at) values
('a3000000-0000-4000-8000-000000000001','a0000000-0000-4000-8000-000000000001',now()-interval '1 day',now()+interval '30 days',null);
insert into commercial.tenant_organization_links(tenant_id,organization_id,unit_type,status) values
('a1000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001','restaurant','active'),
('a1000000-0000-4000-8000-000000000002','20000000-0000-4000-8000-000000000003','restaurant','active'),
('a1000000-0000-4000-8000-000000000003','20000000-0000-4000-8000-000000000002','restaurant','active'),
('a1000000-0000-4000-8000-000000000004','20000000-0000-4000-8000-000000000004','restaurant','active'),
('a1000000-0000-4000-8000-000000000005','20000000-0000-4000-8000-000000000005','restaurant','active'),
('a1000000-0000-4000-8000-000000000006','20000000-0000-4000-8000-000000000006','restaurant','active'),
('a1000000-0000-4000-8000-000000000007','20000000-0000-4000-8000-000000000009','restaurant','active');
insert into commercial.tenant_branches(tenant_id,brand_organization_id,branch_organization_id,branch_status) values
('a1000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001','active'),
('a1000000-0000-4000-8000-000000000002','20000000-0000-4000-8000-000000000003','20000000-0000-4000-8000-000000000003','active'),
('a1000000-0000-4000-8000-000000000003','20000000-0000-4000-8000-000000000002','20000000-0000-4000-8000-000000000002','active'),
('a1000000-0000-4000-8000-000000000004','20000000-0000-4000-8000-000000000004','20000000-0000-4000-8000-000000000004','active'),
('a1000000-0000-4000-8000-000000000005','20000000-0000-4000-8000-000000000005','20000000-0000-4000-8000-000000000005','active'),
('a1000000-0000-4000-8000-000000000006','20000000-0000-4000-8000-000000000006','20000000-0000-4000-8000-000000000006','active'),
('a1000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000008','active'),
('a1000000-0000-4000-8000-000000000007','20000000-0000-4000-8000-000000000009','20000000-0000-4000-8000-000000000009','active');
insert into commercial.tenant_licenses(id,tenant_id,product_id,reseller_id,status,starts_at,ends_at,grace_ends_at) values
('a2000000-0000-4000-8000-000000000001','a1000000-0000-4000-8000-000000000001','a0000000-0000-4000-8000-000000000001',null,'active',now()-interval '1 day',now()+interval '30 days',null),
('a2000000-0000-4000-8000-000000000002','a1000000-0000-4000-8000-000000000002','a0000000-0000-4000-8000-000000000001','a3000000-0000-4000-8000-000000000001','grace',now()-interval '30 days',now()-interval '1 day',now()+interval '7 days'),
('a2000000-0000-4000-8000-000000000004','a1000000-0000-4000-8000-000000000004','a0000000-0000-4000-8000-000000000001',null,'active',now()-interval '30 days',now()-interval '1 day',null),
('a2000000-0000-4000-8000-000000000005','a1000000-0000-4000-8000-000000000005','a0000000-0000-4000-8000-000000000002',null,'active',now()-interval '1 day',now()+interval '30 days',null),
('a2000000-0000-4000-8000-000000000006','a1000000-0000-4000-8000-000000000006','a0000000-0000-4000-8000-000000000001',null,'trialing',now()-interval '1 day',now()+interval '30 days',null),
('a2000000-0000-4000-8000-000000000007','a1000000-0000-4000-8000-000000000007','a0000000-0000-4000-8000-000000000001',null,'active',now()-interval '1 day',now()+interval '30 days',null);
insert into commercial.license_entitlements(license_id,entitlement_key,entitlement_value) values
('a2000000-0000-4000-8000-000000000001','restaurants.max','10'::jsonb),
('a2000000-0000-4000-8000-000000000002','restaurants.max','10'::jsonb),
('a2000000-0000-4000-8000-000000000004','restaurants.max','10'::jsonb),
('a2000000-0000-4000-8000-000000000005','restaurants.max','10'::jsonb),
('a2000000-0000-4000-8000-000000000006','restaurants.max','1'::jsonb),
('a2000000-0000-4000-8000-000000000007','restaurants.max','1'::jsonb);

insert into commercial.owner_access_policies(scope_type,scope_id,capability_key,is_allowed) values
('tenant','a1000000-0000-4000-8000-000000000001','tenant.restaurant_checkout_pilot',true),
('tenant','a1000000-0000-4000-8000-000000000002','tenant.restaurant_checkout_pilot',true),
('tenant','a1000000-0000-4000-8000-000000000003','tenant.restaurant_checkout_pilot',true),
('tenant','a1000000-0000-4000-8000-000000000004','tenant.restaurant_checkout_pilot',true),
('tenant','a1000000-0000-4000-8000-000000000005','tenant.restaurant_checkout_pilot',true),
('tenant','a1000000-0000-4000-8000-000000000007','tenant.restaurant_checkout_pilot',true);
insert into commercial.owner_access_policies(scope_type,scope_id,capability_key,is_allowed) values
('tenant','a1000000-0000-4000-8000-000000000001','tenant.digital_menu_pilot',true),
('tenant','a1000000-0000-4000-8000-000000000002','tenant.digital_menu_pilot',true),
('tenant','a1000000-0000-4000-8000-000000000003','tenant.digital_menu_pilot',true),
('tenant','a1000000-0000-4000-8000-000000000004','tenant.digital_menu_pilot',true),
('tenant','a1000000-0000-4000-8000-000000000005','tenant.digital_menu_pilot',true),
('tenant','a1000000-0000-4000-8000-000000000006','tenant.digital_menu_pilot',true);
insert into commercial.owner_access_policies(scope_type,scope_id,capability_key,is_allowed) values
('tenant','a1000000-0000-4000-8000-000000000001','tenant.manage_profile',true),
('tenant','a1000000-0000-4000-8000-000000000007','tenant.manage_profile',true);
insert into commercial.owner_access_policies(scope_type,scope_id,capability_key,is_allowed) values
('tenant','a1000000-0000-4000-8000-000000000001','tenant.view_dashboard',true),
('tenant','a1000000-0000-4000-8000-000000000007','tenant.view_dashboard',true);
insert into commercial.tenant_memberships(tenant_id,user_id,member_role,membership_status) values
('a1000000-0000-4000-8000-000000000001','90000000-0000-4000-8000-000000000002','owner','active'),
('a1000000-0000-4000-8000-000000000007','90000000-0000-4000-8000-000000000002','owner','active');

insert into commercial.tenant_branding(tenant_id,brand_name,public_slug,custom_domain,custom_domain_status,public_enabled) values
('a1000000-0000-4000-8000-000000000001','Fixture Digital Menu','fixture-menu','pending.fixture.test','pending',true),
('a1000000-0000-4000-8000-000000000002','Fixture Reseller Menu','reseller-menu','verified.fixture.test','verified',true),
('a1000000-0000-4000-8000-000000000004','Expired Fixture Menu','expired-menu',null,'not_configured',true),
('a1000000-0000-4000-8000-000000000005','Development Fixture Menu','development-menu',null,'not_configured',true),
('a1000000-0000-4000-8000-000000000006','Menu Without Checkout','menu-only',null,'not_configured',true),
('a1000000-0000-4000-8000-000000000007','Menu Permission Missing','no-menu-capability',null,'not_configured',true);

insert into public.restaurant_menu_items(
 id,organization_id,name,price_egp,is_available,addons,price_options
) values
('40000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001','Fixture Sandwich',40,true,
 '[{"name":"Tahina","price":5},{"name":"Pickle","price":3}]',
 '[{"name":"Regular","price":50},{"name":"Double","price":80}]'),
('40000000-0000-4000-8000-000000000002','20000000-0000-4000-8000-000000000001','Unavailable Item',25,false,'[]','[]'),
('40000000-0000-4000-8000-000000000003','20000000-0000-4000-8000-000000000003','Reseller Fixture Sandwich',35,true,'[]','[]'),
('40000000-0000-4000-8000-000000000004','20000000-0000-4000-8000-000000000004','Expired License Item',25,false,'[]','[]'),
('40000000-0000-4000-8000-000000000005','20000000-0000-4000-8000-000000000005','Development Product Item',25,false,'[]','[]'),
('40000000-0000-4000-8000-000000000006','20000000-0000-4000-8000-000000000006','No Checkout Permission Item',25,false,'[]','[]'),
('40000000-0000-4000-8000-000000000007','20000000-0000-4000-8000-000000000007','Standalone Item',25,false,'[]','[]'),
('40000000-0000-4000-8000-000000000008','20000000-0000-4000-8000-000000000008','Tenant Branch Item',25,false,'[]','[]'),
('40000000-0000-4000-8000-000000000009','20000000-0000-4000-8000-000000000009','No Menu Permission Item',25,false,'[]','[]'),
('40000000-0000-4000-8000-000000000011','20000000-0000-4000-8000-000000000002','Unlicensed Tenant Available Item',22,true,'[]','[]'),
('40000000-0000-4000-8000-000000000012','20000000-0000-4000-8000-000000000007','Standalone Marketplace Available Item',28,true,'[]','[]'),;


-- Focused RLS boundary fixture for direct API table access; this is not a full clone of every live policy.
-- SECURITY DEFINER checkout is separately tested; these policies cover the direct-write and visibility boundaries asserted here.
create or replace function private.has_org_role(p_org uuid,p_roles text[]) returns boolean
language sql stable security definer set search_path='' as $role$
 select exists(select 1 from public.memberships m where m.organization_id=p_org
   and m.user_id=(select auth.uid()) and m.member_role=any(p_roles))
$role$;
create or replace function private.is_platform_admin() returns boolean
language sql stable security definer set search_path='' as $admin$
 select coalesce(nullif(current_setting('test.platform_admin',true),''),'false')::boolean
$admin$;

alter table public.organizations enable row level security;
alter table public.memberships enable row level security;
alter table public.service_requests enable row level security;
alter table public.restaurant_menu_items enable row level security;
alter table public.restaurant_order_items enable row level security;
alter table public.delivery_handoff_details enable row level security;

create policy fixture_organizations_member_select on public.organizations
 for select to authenticated using (private.is_org_member(id) or private.is_platform_admin());
create policy fixture_organizations_public_select on public.organizations
 for select to anon using (is_listed=true);
create policy fixture_memberships_self_select on public.memberships
 for select to authenticated using (user_id=(select auth.uid()) or private.has_org_role(organization_id,array['owner','admin']));
create policy fixture_service_requests_member_insert on public.service_requests
 for insert to authenticated with check (
   created_by=(select auth.uid())
   and private.is_org_member(organization_id)
   and public.platform_feature_is_enabled(case when request_type=any(array['food_order','delivery']) then 'delivery_orders' else 'marketplace_requests' end)
 );
create policy fixture_service_requests_member_select on public.service_requests
 for select to authenticated using (private.is_org_member(organization_id) or private.is_platform_admin());
create policy "Public can view listed restaurant menus" on public.restaurant_menu_items
 for select to anon,authenticated using (
   is_available=true and exists(select 1 from public.organizations o
    where o.id=organization_id and o.account_type='restaurant' and o.is_listed=true)
 );
create policy "Restaurant managers manage menu" on public.restaurant_menu_items
 for all to authenticated using (
   exists(select 1 from public.memberships m where m.organization_id=organization_id
    and m.user_id=(select auth.uid()) and m.member_role=any(array['owner','admin','manager']))
 ) with check (
   exists(select 1 from public.organizations o where o.id=organization_id and o.account_type='restaurant')
   and exists(select 1 from public.memberships m where m.organization_id=organization_id
    and m.user_id=(select auth.uid()) and m.member_role=any(array['owner','admin','manager']))
 );
create policy fixture_order_items_customer_insert on public.restaurant_order_items
 for insert to authenticated with check (
   exists(select 1 from public.service_requests r
    where r.id=request_id and r.request_type='food_order'
     and r.targeted_provider_organization_id=restaurant_organization_id
     and private.is_org_member(r.organization_id) and r.created_by=(select auth.uid()))
   and exists(select 1 from public.organizations o
    where o.id=restaurant_organization_id and o.account_type='restaurant')
 );
create policy fixture_order_items_parties_select on public.restaurant_order_items
 for select to authenticated using (
  exists(select 1 from public.service_requests r where r.id=request_id
   and (private.is_org_member(r.organization_id) or private.is_org_member(restaurant_organization_id)))
 );
grant select,insert on public.service_requests to authenticated;
grant select,insert on public.restaurant_order_items to authenticated;
grant select on public.restaurant_menu_items to anon,authenticated;
grant insert,update,delete on public.restaurant_menu_items to authenticated;
grant select on public.organizations to anon,authenticated;
grant select on public.memberships to authenticated;
-- Intentionally no direct INSERT policy or grant for delivery_handoff_details, matching live grants/policies.
