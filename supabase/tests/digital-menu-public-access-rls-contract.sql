-- Disposable contract test for the intended public menu RLS split.
-- This builds a minimal fixture from verified catalog column contracts.
-- It does NOT replay production migrations or modify any Supabase project.
\set ON_ERROR_STOP on

create role anon nologin;
create role authenticated nologin;
create schema commercial;
create schema private;

create table public.organizations (
 id uuid primary key,
 account_type text not null,
 is_listed boolean not null
);
create table public.restaurant_menu_items (
 id uuid primary key,
 organization_id uuid not null references public.organizations(id),
 is_available boolean not null
);
create table commercial.business_tenants (
 id uuid primary key,
 status text not null
);
create table commercial.tenant_branding (
 tenant_id uuid primary key references commercial.business_tenants(id),
 public_enabled boolean not null
);
create table commercial.tenant_organization_links (
 tenant_id uuid not null references commercial.business_tenants(id),
 organization_id uuid not null references public.organizations(id),
 unit_type text not null,
 status text not null
);
create table commercial.tenant_branches (
 tenant_id uuid not null references commercial.business_tenants(id),
 brand_organization_id uuid not null references public.organizations(id),
 branch_organization_id uuid not null references public.organizations(id),
 branch_status text not null
);
create table commercial.products (
 id uuid primary key,
 code text not null,
 lifecycle_status text not null
);
create table commercial.tenant_licenses (
 id uuid primary key,
 tenant_id uuid not null references commercial.business_tenants(id),
 product_id uuid not null references commercial.products(id),
 status text not null,
 starts_at timestamptz,
 ends_at timestamptz,
 grace_ends_at timestamptz
);
create table commercial.license_entitlements (
 license_id uuid not null references commercial.tenant_licenses(id),
 entitlement_key text not null,
 entitlement_value jsonb not null
);

create or replace function private.menu_item_publicly_visible(p_organization_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
 select exists (
   select 1
   from public.organizations o
   where o.id = p_organization_id
     and (
       (
         o.account_type = 'restaurant'
         and o.is_listed = true
         and not exists (
           select 1 from commercial.tenant_organization_links any_link
           where any_link.organization_id = o.id
             and any_link.unit_type = 'restaurant'
         )
         and not exists (
           select 1 from commercial.tenant_branches any_branch
           where any_branch.branch_organization_id = o.id
              or any_branch.brand_organization_id = o.id
         )
       )
       or
       (
         o.account_type in ('company','restaurant')
         and (
           exists (
             select 1
             from commercial.tenant_organization_links x
             join commercial.business_tenants t on t.id=x.tenant_id
             join commercial.tenant_branding b on b.tenant_id=t.id
             join commercial.tenant_licenses l on l.tenant_id=t.id
             join commercial.products p on p.id=l.product_id
             join commercial.license_entitlements le on le.license_id=l.id
             where x.organization_id=o.id
               and x.unit_type='restaurant'
               and x.status='active'
               and t.status='active'
               and b.public_enabled=true
               and p.code in ('maaref_core','digital_menu')
               and p.lifecycle_status in ('pilot','available')
               and l.status in ('trialing','active','grace')
               and (l.starts_at is null or l.starts_at<=now())
               and (l.ends_at is null or l.ends_at>now()
                    or (l.status='grace' and l.grace_ends_at>now()))
               and (l.grace_ends_at is null or l.grace_ends_at>now())
               and le.entitlement_key='restaurants.max'
               and case when jsonb_typeof(le.entitlement_value)='number'
                        then (le.entitlement_value #>> '{}')::numeric > 0
                        else false end
           )
           or exists (
             select 1
             from commercial.tenant_branches br
             join commercial.tenant_organization_links parent_link
               on parent_link.tenant_id=br.tenant_id
              and parent_link.organization_id=br.brand_organization_id
              and parent_link.unit_type='restaurant'
              and parent_link.status='active'
             join commercial.business_tenants t on t.id=br.tenant_id
             join commercial.tenant_branding b on b.tenant_id=t.id
             join commercial.tenant_licenses l on l.tenant_id=t.id
             join commercial.products p on p.id=l.product_id
             join commercial.license_entitlements le on le.license_id=l.id
             where br.branch_organization_id=o.id
               and br.branch_status='active'
               and t.status='active'
               and b.public_enabled=true
               and p.code in ('maaref_core','digital_menu')
               and p.lifecycle_status in ('pilot','available')
               and l.status in ('trialing','active','grace')
               and (l.starts_at is null or l.starts_at<=now())
               and (l.ends_at is null or l.ends_at>now()
                    or (l.status='grace' and l.grace_ends_at>now()))
               and (l.grace_ends_at is null or l.grace_ends_at>now())
               and le.entitlement_key='restaurants.max'
               and case when jsonb_typeof(le.entitlement_value)='number'
                        then (le.entitlement_value #>> '{}')::numeric > 0
                        else false end
           )
         )
       )
     )
 );
$$;

alter table public.restaurant_menu_items enable row level security;
grant usage on schema public, private to anon;
grant select on public.restaurant_menu_items to anon;
grant execute on function private.menu_item_publicly_visible(uuid) to anon;
create policy restaurant_menu_public_split_contract
on public.restaurant_menu_items
for select to anon
using (is_available and private.menu_item_publicly_visible(organization_id));

-- Fixed fixture IDs make each assertion easy to audit.
insert into public.organizations values
 ('00000000-0000-0000-0000-000000000001','restaurant',true),  -- standalone listed
 ('00000000-0000-0000-0000-000000000002','company',false),    -- commercial valid
 ('00000000-0000-0000-0000-000000000003','company',false),    -- unpublished
 ('00000000-0000-0000-0000-000000000004','company',false),    -- expired
 ('00000000-0000-0000-0000-000000000005','company',false),    -- paused
 ('00000000-0000-0000-0000-000000000006','company',false),    -- inactive link
 ('00000000-0000-0000-0000-000000000007','restaurant',false), -- inactive branch
 ('00000000-0000-0000-0000-000000000008','company',false),    -- active branch
 ('00000000-0000-0000-0000-000000000009','restaurant',true),  -- unavailable item
 ('00000000-0000-0000-0000-000000000010','restaurant',false), -- unlisted standalone
 ('00000000-0000-0000-0000-000000000011','restaurant',true),  -- inactive commercial link must not fall through
 ('00000000-0000-0000-0000-000000000012','company',false);    -- one valid + one invalid tenant

insert into public.restaurant_menu_items values
 ('10000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000001',true),
 ('10000000-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000002',true),
 ('10000000-0000-0000-0000-000000000003','00000000-0000-0000-0000-000000000003',true),
 ('10000000-0000-0000-0000-000000000004','00000000-0000-0000-0000-000000000004',true),
 ('10000000-0000-0000-0000-000000000005','00000000-0000-0000-0000-000000000005',true),
 ('10000000-0000-0000-0000-000000000006','00000000-0000-0000-0000-000000000006',true),
 ('10000000-0000-0000-0000-000000000007','00000000-0000-0000-0000-000000000007',true),
 ('10000000-0000-0000-0000-000000000008','00000000-0000-0000-0000-000000000008',true),
 ('10000000-0000-0000-0000-000000000009','00000000-0000-0000-0000-000000000009',false),
 ('10000000-0000-0000-0000-000000000010','00000000-0000-0000-0000-000000000010',true),
 ('10000000-0000-0000-0000-000000000011','00000000-0000-0000-0000-000000000011',true),
 ('10000000-0000-0000-0000-000000000012','00000000-0000-0000-0000-000000000012',true);

insert into commercial.business_tenants values
 ('20000000-0000-0000-0000-000000000002','active'),
 ('20000000-0000-0000-0000-000000000003','active'),
 ('20000000-0000-0000-0000-000000000004','active'),
 ('20000000-0000-0000-0000-000000000005','suspended'),
 ('20000000-0000-0000-0000-000000000006','active'),
 ('20000000-0000-0000-0000-000000000007','active'),
 ('20000000-0000-0000-0000-000000000008','active'),
 ('20000000-0000-0000-0000-000000000012','active'),
 ('20000000-0000-0000-0000-000000000112','suspended');

insert into commercial.tenant_branding values
 ('20000000-0000-0000-0000-000000000002',true),
 ('20000000-0000-0000-0000-000000000003',false),
 ('20000000-0000-0000-0000-000000000004',true),
 ('20000000-0000-0000-0000-000000000005',true),
 ('20000000-0000-0000-0000-000000000006',true),
 ('20000000-0000-0000-0000-000000000007',true),
 ('20000000-0000-0000-0000-000000000008',true),
 ('20000000-0000-0000-0000-000000000012',true),
 ('20000000-0000-0000-0000-000000000112',true);

insert into commercial.products values
 ('30000000-0000-0000-0000-000000000001','digital_menu','available');

insert into commercial.tenant_licenses values
 ('40000000-0000-0000-0000-000000000002','20000000-0000-0000-0000-000000000002','30000000-0000-0000-0000-000000000001','active',now()-interval '1 day',now()+interval '10 days',null),
 ('40000000-0000-0000-0000-000000000003','20000000-0000-0000-0000-000000000003','30000000-0000-0000-0000-000000000001','active',now()-interval '1 day',now()+interval '10 days',null),
 ('40000000-0000-0000-0000-000000000004','20000000-0000-0000-0000-000000000004','30000000-0000-0000-0000-000000000001','expired',now()-interval '20 days',now()-interval '10 days',null),
 ('40000000-0000-0000-0000-000000000005','20000000-0000-0000-0000-000000000005','30000000-0000-0000-0000-000000000001','active',now()-interval '1 day',now()+interval '10 days',null),
 ('40000000-0000-0000-0000-000000000006','20000000-0000-0000-0000-000000000006','30000000-0000-0000-0000-000000000001','active',now()-interval '1 day',now()+interval '10 days',null),
 ('40000000-0000-0000-0000-000000000007','20000000-0000-0000-0000-000000000007','30000000-0000-0000-0000-000000000001','active',now()-interval '1 day',now()+interval '10 days',null),
 ('40000000-0000-0000-0000-000000000008','20000000-0000-0000-0000-000000000008','30000000-0000-0000-0000-000000000001','active',now()-interval '1 day',now()+interval '10 days',null),
 ('40000000-0000-0000-0000-000000000012','20000000-0000-0000-0000-000000000012','30000000-0000-0000-0000-000000000001','active',now()-interval '1 day',now()+interval '10 days',null),
 ('40000000-0000-0000-0000-000000000112','20000000-0000-0000-0000-000000000112','30000000-0000-0000-0000-000000000001','active',now()-interval '1 day',now()+interval '10 days',null);

insert into commercial.license_entitlements
select id,'restaurants.max','2'::jsonb from commercial.tenant_licenses;

insert into commercial.tenant_organization_links values
 ('20000000-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000002','restaurant','active'),
 ('20000000-0000-0000-0000-000000000003','00000000-0000-0000-0000-000000000003','restaurant','active'),
 ('20000000-0000-0000-0000-000000000004','00000000-0000-0000-0000-000000000004','restaurant','active'),
 ('20000000-0000-0000-0000-000000000005','00000000-0000-0000-0000-000000000005','restaurant','active'),
 ('20000000-0000-0000-0000-000000000006','00000000-0000-0000-0000-000000000006','restaurant','inactive'),
 ('20000000-0000-0000-0000-000000000012','00000000-0000-0000-0000-000000000012','restaurant','active'),
 ('20000000-0000-0000-0000-000000000112','00000000-0000-0000-0000-000000000012','restaurant','inactive');
insert into commercial.tenant_organization_links values
 ('20000000-0000-0000-0000-000000000112','00000000-0000-0000-0000-000000000011','restaurant','inactive');

insert into commercial.tenant_branches values
 ('20000000-0000-0000-0000-000000000007','00000000-0000-0000-0000-000000000007','00000000-0000-0000-0000-000000000007','archived'),
 ('20000000-0000-0000-0000-000000000008','00000000-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000008','active');

-- Branch fixtures require an active parent brand link in the same tenant.
insert into commercial.tenant_organization_links values
 ('20000000-0000-0000-0000-000000000008','00000000-0000-0000-0000-000000000002','restaurant','active');

set role anon;

-- Allowed: standalone listed restaurant and fully licensed/published commercial restaurant.
select 1 / case when count(*)=1 then 1 else 0 end as standalone_listed_allowed
from public.restaurant_menu_items where id='10000000-0000-0000-0000-000000000001';
select 1 / case when count(*)=1 then 1 else 0 end as commercial_published_allowed
from public.restaurant_menu_items where id='10000000-0000-0000-0000-000000000002';

-- Denied: unpublished, expired, suspended tenant, inactive link, inactive branch,
-- unavailable item, unlisted standalone restaurant.
select 1 / case when count(*)=0 then 1 else 0 end as unpublished_denied
from public.restaurant_menu_items where id='10000000-0000-0000-0000-000000000003';
select 1 / case when count(*)=0 then 1 else 0 end as expired_denied
from public.restaurant_menu_items where id='10000000-0000-0000-0000-000000000004';
select 1 / case when count(*)=0 then 1 else 0 end as suspended_denied
from public.restaurant_menu_items where id='10000000-0000-0000-0000-000000000005';
select 1 / case when count(*)=0 then 1 else 0 end as inactive_link_denied
from public.restaurant_menu_items where id='10000000-0000-0000-0000-000000000006';
select 1 / case when count(*)=0 then 1 else 0 end as inactive_branch_denied
from public.restaurant_menu_items where id='10000000-0000-0000-0000-000000000007';
select 1 / case when count(*)=0 then 1 else 0 end as unavailable_item_denied
from public.restaurant_menu_items where id='10000000-0000-0000-0000-000000000009';
select 1 / case when count(*)=0 then 1 else 0 end as unlisted_standalone_denied
from public.restaurant_menu_items where id='10000000-0000-0000-0000-000000000010';

-- An inactive commercial relation must not fall through to standalone visibility.
select 1 / case when count(*)=0 then 1 else 0 end as no_standalone_fallback
from public.restaurant_menu_items where id='10000000-0000-0000-0000-000000000011';

-- An active branch is visible only with an active parent link and valid tenant license.
select 1 / case when count(*)=1 then 1 else 0 end as active_branch_allowed
from public.restaurant_menu_items where id='10000000-0000-0000-0000-000000000008';

-- Multiple tenant relations: one complete active/published relationship is sufficient.
select 1 / case when count(*)=1 then 1 else 0 end as valid_relationship_wins
from public.restaurant_menu_items where id='10000000-0000-0000-0000-000000000012';

reset role;
