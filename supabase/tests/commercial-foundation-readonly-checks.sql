-- Read-only validation queries for the commercial schema.
-- Run ONLY against an isolated development database after applying the two
-- commercial foundation migrations. These checks do not create or mutate data.

-- 1) Expected tables and RLS state (all nine core tables).
select n.nspname as schema_name, c.relname as table_name, c.relrowsecurity as rls_enabled
from pg_class c
join pg_namespace n on n.oid = c.relnamespace
where n.nspname = 'commercial'
  and c.relkind = 'r'
order by c.relname;

-- 2) Confirm no direct API grants have been added to commercial tables.
select grantee, table_name, privilege_type
from information_schema.role_table_grants
where table_schema = 'commercial'
  and grantee in ('anon', 'authenticated')
order by table_name, grantee, privilege_type;

-- 3) Confirm current catalog lifecycle states. No product should be sold as
-- available until the owner explicitly changes the state after release QA.
select code, name, product_kind, lifecycle_status, owner_controlled
from commercial.products
order by code;

-- 4) Structural invariants: direct tenants have no reseller, reseller tenants
-- require one, and each license plan belongs to the same product.
select
  count(*) filter (where (source_type = 'direct' and reseller_id is not null)
                    or (source_type = 'reseller' and reseller_id is null)) as invalid_tenant_origin_rows
from commercial.business_tenants;

select count(*) as invalid_plan_product_links
from commercial.tenant_licenses l
left join commercial.product_plans p
  on p.id = l.plan_id and p.product_id = l.product_id
where p.id is null;

-- 5) Confirm audit-log mutation guard trigger exists.
select tgname, tgenabled
from pg_trigger
where tgrelid = 'commercial.audit_log'::regclass
  and not tgisinternal
order by tgname;
