-- Read-only checks for the Maaref private chat migration prerequisites.
-- Run this in Supabase SQL Editor. It does not modify data or schema.

with expected_columns(table_name,column_name) as (
 values
 ('service_requests','id'),
 ('service_requests','created_by'),
 ('service_requests','parent_request_id'),
 ('service_requests','request_type'),
 ('offers','request_id'),
 ('offers','provider_organization_id'),
 ('offers','status'),
 ('organizations','id'),
 ('organizations','name'),
 ('organizations','account_type'),
 ('memberships','organization_id'),
 ('memberships','user_id'),
 ('memberships','member_role'),
 ('delivery_courier_presence','organization_id'),
 ('delivery_courier_presence','user_id'),
 ('delivery_courier_assignments','delivery_request_id'),
 ('delivery_courier_assignments','provider_organization_id'),
 ('delivery_courier_assignments','courier_user_id'),
 ('delivery_courier_assignments','assigned_by'),
 ('delivery_courier_assignments','status'),
 ('delivery_courier_assignments','offered_at')
),
checks as (
 select 'table'::text as check_type, t.table_name as object_name,
  case when to_regclass('public.'||t.table_name) is null then 'MISSING' else 'OK' end as result
 from (values ('service_requests'),('offers'),('organizations'),('memberships'),
  ('delivery_courier_presence'),('delivery_courier_assignments')) t(table_name)
 union all
 select 'column',e.table_name||'.'||e.column_name,
  case when c.column_name is null then 'MISSING' else 'OK' end
 from expected_columns e left join information_schema.columns c
  on c.table_schema='public' and c.table_name=e.table_name and c.column_name=e.column_name
 union all
 select 'function',x.signature,
  case when to_regprocedure(x.signature) is null then 'MISSING' else 'OK' end
 from (values ('private.is_org_member(uuid)'),('private.is_platform_admin()')) x(signature)
)
select check_type,object_name,result
from checks
order by case result when 'MISSING' then 0 else 1 end,check_type,object_name;

-- Confirm the actual assignment timestamp columns available on this project.
select column_name,data_type
from information_schema.columns
where table_schema='public' and table_name='delivery_courier_assignments'
order by ordinal_position;
