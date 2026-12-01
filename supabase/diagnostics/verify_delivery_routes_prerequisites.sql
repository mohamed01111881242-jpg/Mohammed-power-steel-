-- READ ONLY prerequisite check for delivery route and km-pricing migration.
-- This query does not create, alter, or delete anything.
with required_columns(table_name,column_name) as (
 values
 ('service_requests','id'),('service_requests','created_by'),('service_requests','request_type'),
 ('delivery_courier_assignments','delivery_request_id'),('delivery_courier_assignments','courier_user_id'),
 ('delivery_courier_assignments','status'),('delivery_courier_assignments','offered_at'),
 ('delivery_request_pickup_locations','delivery_request_id'),('delivery_request_pickup_locations','pickup_address'),
 ('delivery_request_pickup_locations','pickup_latitude'),('delivery_request_pickup_locations','pickup_longitude'),
 ('delivery_handoff_details','request_id'),('delivery_handoff_details','dropoff_address'),
 ('delivery_handoff_details','dropoff_latitude'),('delivery_handoff_details','dropoff_longitude'),
 ('organizations','id'),('organizations','account_type'),
 ('memberships','organization_id'),('memberships','user_id'),('memberships','member_role')
),
column_checks as (
 select 'COLUMN'::text as check_type,c.table_name||'.'||c.column_name as item,
  case when exists(select 1 from information_schema.columns i
   where i.table_schema='public' and i.table_name=c.table_name and i.column_name=c.column_name)
   then 'OK' else 'MISSING' end as result
 from required_columns c
),
function_checks as (
 select 'FUNCTION'::text as check_type,x.signature as item,
  case when to_regprocedure(x.signature) is not null then 'OK' else 'MISSING' end as result
 from (values
  ('private.is_platform_admin()'),
  ('private.has_org_role(uuid,text[])')
 ) x(signature)
),
table_checks as (
 select 'TABLE'::text as check_type,x.table_name as item,
  case when to_regclass('public.'||x.table_name) is not null then 'OK' else 'MISSING' end as result
 from (values
  ('service_requests'),('delivery_courier_assignments'),('delivery_request_pickup_locations'),
  ('delivery_handoff_details'),('organizations'),('memberships')
 ) x(table_name)
)
select * from table_checks
union all select * from column_checks
union all select * from function_checks
order by check_type,item;
