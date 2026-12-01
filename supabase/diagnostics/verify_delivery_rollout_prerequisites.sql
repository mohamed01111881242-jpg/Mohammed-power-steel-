-- READ ONLY rollout check for Maaref delivery, chat and route-pricing work.
-- It only reads schema metadata. It does not change the database.

with expected_migrations(name) as (
 values
 ('courier_dispatch_accountability'),
 ('restaurant_delivery_partners'),
 ('courier_leave_wallet_incentives'),
 ('courier_hours_compensation_settlement'),
 ('courier_schedule_eligibility'),
 ('delivery_finance_ledger_review'),
 ('maaref_private_conversations'),
 ('delivery_routes_and_km_pricing'),
 ('delivery_route_quotes_per_company'),
  ('delivery_pricing_management'),
  ('delivery_courier_schedule_guard'),
  ('delivery_dispatch_background_worker'),
 ('restaurant_external_delivery_dispatch'),
 ('secure_partner_external_routes'),
 ('delivery_partner_coverage_and_offer_flow'),
 ('intercity_partner_coverage'),
 ('external_dispatch_quota_exemption'),
 ('atomic_external_request_creation'),
 ('restrict_external_request_rpc'),
 ('sequential_restaurant_partner_dispatch')
),
migration_checks as (
 select 'MIGRATION'::text as check_type,e.name as item,
  case when m.name is not null then 'APPLIED'
       when e.name in ('delivery_routes_and_km_pricing','delivery_route_quotes_per_company') then 'READY_TO_APPLY'
       else 'MISSING_REQUIRED_MIGRATION' end as result
 from expected_migrations e
 left join supabase_migrations.schema_migrations m on m.name=e.name
),
required_columns(table_name,column_name) as (
 values
 ('service_requests','id'),('service_requests','created_by'),('service_requests','parent_request_id'),('service_requests','request_type'),('service_requests','is_public'),('service_requests','status'),
 ('offers','request_id'),('offers','provider_organization_id'),('offers','status'),('offers','delivery_route_quote_id'),
 ('organizations','id'),('organizations','name'),('organizations','account_type'),
 ('memberships','organization_id'),('memberships','user_id'),('memberships','member_role'),
 ('delivery_courier_presence','organization_id'),('delivery_courier_presence','user_id'),
 ('delivery_courier_assignments','delivery_request_id'),('delivery_courier_assignments','provider_organization_id'),
 ('delivery_courier_assignments','courier_user_id'),('delivery_courier_assignments','assigned_by'),
 ('delivery_courier_assignments','status'),('delivery_courier_assignments','offered_at'),
 ('delivery_request_pickup_locations','delivery_request_id'),('delivery_request_pickup_locations','pickup_address'),
 ('delivery_request_pickup_locations','pickup_latitude'),('delivery_request_pickup_locations','pickup_longitude'),
 ('delivery_handoff_details','request_id'),('delivery_handoff_details','dropoff_address'),
 ('delivery_handoff_details','dropoff_latitude'),('delivery_handoff_details','dropoff_longitude'),
 ('delivery_route_quotes','delivery_request_id'),('delivery_route_quotes','organization_id'),
 ('delivery_route_quotes','pricing_rule_id'),('delivery_route_quotes','road_distance_km'),
 ('delivery_route_quotes','delivery_fee_egp'),('delivery_route_quotes','quote_expires_at'),
 ('delivery_route_details','delivery_request_id'),('delivery_route_details','trip_type'),
 ('delivery_route_details','pickup_latitude'),('delivery_route_details','dropoff_latitude'),('delivery_route_details','dropoff_city'),
 ('restaurant_external_delivery_dispatch','delivery_request_id'),('restaurant_external_delivery_dispatch','restaurant_organization_id'),('restaurant_external_delivery_dispatch','delivery_organization_id'),('restaurant_external_delivery_dispatch','status')
),
column_checks as (
 select 'COLUMN'::text as check_type,c.table_name||'.'||c.column_name as item,
  case when exists(select 1 from information_schema.columns i
   where i.table_schema='public' and i.table_name=c.table_name and i.column_name=c.column_name)
   then 'OK'
   when c.table_name in ('delivery_route_details','delivery_route_quotes')
     or (c.table_name='offers' and c.column_name='delivery_route_quote_id') then 'READY_TO_CREATE'
   else 'MISSING_REQUIRED_COLUMN' end as result
 from required_columns c
),
required_tables(table_name) as (
 values ('service_requests'),('offers'),('organizations'),('memberships'),
 ('delivery_courier_presence'),('delivery_courier_assignments'),
 ('delivery_request_pickup_locations'),('delivery_handoff_details'),('delivery_route_details'),('delivery_pricing_rules'),('delivery_route_quotes'),('restaurant_external_delivery_dispatch')
),
table_checks as (
 select 'TABLE'::text as check_type,t.table_name as item,
  case when to_regclass('public.'||t.table_name) is not null then 'OK'
       when t.table_name in ('delivery_route_details','delivery_pricing_rules','delivery_route_quotes') then 'READY_TO_CREATE'
       else 'MISSING_REQUIRED_TABLE' end as result
 from required_tables t
),
function_checks as (
 select 'FUNCTION'::text as check_type,x.signature as item,
  case when to_regprocedure(x.signature) is not null then 'OK'
       when x.signature in (
        'public.save_delivery_route_quote(uuid,uuid,uuid,numeric,numeric,timestamp with time zone)',
        'public.validate_offer_delivery_route_quote()',
        'public.invalidate_delivery_route_quotes_on_route_change()',
        'public.save_customer_parcel_route(uuid,text,text,double precision,double precision,text,double precision,double precision)',
        'public.get_courier_delivery_route(uuid)',
        'public.save_delivery_pricing_rule(uuid,text,numeric,numeric,numeric)',
        'public.calculate_delivery_price(uuid,text,numeric)',
        'public.get_delivery_pricing_rules(uuid)',
        'public.is_courier_scheduled_now(uuid,uuid)',
        'public.process_expired_delivery_dispatches()',
        'public.list_external_delivery_partner_requests(uuid)',
        'public.respond_external_delivery_request(uuid,uuid,boolean,text)',
        'public.list_restaurant_external_delivery_status(uuid)',
        'public.save_external_delivery_route_details(uuid,text)'
       ) then 'READY_TO_CREATE'
       else 'MISSING_REQUIRED_FUNCTION' end as result
 from (values
  ('private.is_org_member(uuid)'),
  ('private.is_platform_admin()'),
  ('private.has_org_role(uuid,text[])'),
  ('public.save_delivery_route_quote(uuid,uuid,uuid,numeric,numeric,timestamp with time zone)'),
  ('public.save_customer_parcel_route(uuid,text,text,double precision,double precision,text,double precision,double precision)'),
  ('public.get_courier_delivery_route(uuid)'),
  ('public.save_delivery_pricing_rule(uuid,text,numeric,numeric,numeric)'),
  ('public.calculate_delivery_price(uuid,text,numeric)'),
  ('public.get_delivery_pricing_rules(uuid)'),
  ('public.is_courier_scheduled_now(uuid,uuid)'),
  ('public.process_expired_delivery_dispatches()'),
  ('public.list_external_delivery_partner_requests(uuid)'),
  ('public.respond_external_delivery_request(uuid,uuid,boolean,text)'),
  ('public.list_restaurant_external_delivery_status(uuid)'),
  ('public.save_external_delivery_route_details(uuid,text)'),
  ('public.create_external_delivery_request(uuid,text,text,text,double precision,double precision,timestamp with time zone,text,text,text,double precision,double precision,text,text)'),
  ('public.validate_offer_delivery_route_quote()'),
  ('public.invalidate_delivery_route_quotes_on_route_change()')
 ) x(signature)
),
privilege_checks as (
 select 'PRIVILEGE'::text as check_type,
  'public.create_external_delivery_request(...)'::text as item,
  case when to_regprocedure('public.create_external_delivery_request(uuid,text,text,text,double precision,double precision,timestamp with time zone,text,text,text,double precision,double precision,text,text)') is not null
    and not has_function_privilege('anon',to_regprocedure('public.create_external_delivery_request(uuid,text,text,text,double precision,double precision,timestamp with time zone,text,text,text,double precision,double precision,text,text)'),'EXECUTE')
    and has_function_privilege('authenticated',to_regprocedure('public.create_external_delivery_request(uuid,text,text,text,double precision,double precision,timestamp with time zone,text,text,text,double precision,double precision,text,text)'),'EXECUTE')
   then 'OK' else 'SECURITY_GRANT_MISMATCH' end as result
)
select * from migration_checks
union all select * from table_checks
union all select * from column_checks
union all select * from function_checks
union all select * from privilege_checks
order by check_type,item;
