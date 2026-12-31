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
returns boolean language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.platform_admins a where a.user_id=(select auth.uid()))
$$;

\ir ../migrations/20270101120000_maaref_platform_deals_and_restaurant_participation.sql

insert into auth.users(id) values
 ('10000000-0000-4000-8000-000000000001'),
 ('10000000-0000-4000-8000-000000000002'),
 ('10000000-0000-4000-8000-000000000003');
insert into public.organizations(id,name,account_type,city) values
 ('20000000-0000-4000-8000-000000000001','مطعم ألف','restaurant','العبور'),
 ('20000000-0000-4000-8000-000000000002','مطعم باء','restaurant','العبور'),
 ('20000000-0000-4000-8000-000000000003','شركة نقل','delivery_company','العبور');
insert into public.memberships(organization_id,user_id,member_role) values
 ('20000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001','owner'),
 ('20000000-0000-4000-8000-000000000002','10000000-0000-4000-8000-000000000002','manager'),
 ('20000000-0000-4000-8000-000000000003','10000000-0000-4000-8000-000000000003','owner');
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
set role anon;
do $$
begin
 if (select count(*) from public.platform_deal_participations
     where deal_id='30000000-0000-4000-8000-000000000001')<>1 then
  raise exception 'pending participation leaked to customer';
 end if;
end $$;
reset role;
\echo 'Maaref platform deals PostgreSQL contracts passed.'
