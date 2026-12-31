-- Atomic persistence for OSRM route snapshots and delivery quotes.
-- All writes and tariff selection occur under one transaction and row locks.
begin;

create or replace function public.save_delivery_route_quote_atomic(
 p_delivery_request_id uuid,
 p_organization_id uuid,
 p_expected_route_updated_at timestamptz,
 p_road_distance_meters bigint,
 p_road_duration_seconds integer,
 p_route_geometry jsonb,
 p_quote_expires_at timestamptz
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
 v_request public.service_requests%rowtype;
 v_route public.delivery_route_details%rowtype;
 v_price record;
 v_quote_id uuid;
 v_quote_token uuid;
 v_is_food_order boolean := false;
 v_distance numeric(10,2);
begin
 if p_delivery_request_id is null
  or p_expected_route_updated_at is null
  or p_road_distance_meters is null or p_road_distance_meters<=0
  or p_road_duration_seconds is null or p_road_duration_seconds<=0
  or p_route_geometry is null or jsonb_typeof(p_route_geometry)<>'object'
  or p_quote_expires_at is null or p_quote_expires_at<=now()
  or p_quote_expires_at>now()+interval '20 minutes' then
  raise exception 'Invalid route quote snapshot' using errcode='22023';
 end if;

 select * into v_request from public.service_requests
 where id=p_delivery_request_id and request_type='delivery'
 for update;
 if v_request.id is null or v_request.status not in ('open','in_progress')
   or v_request.delivery_fee_egp is not null then
  raise exception 'Delivery request is no longer quoteable' using errcode='40001';
 end if;

 select * into v_route from public.delivery_route_details
 where delivery_request_id=p_delivery_request_id
 for update;
 if v_route.delivery_request_id is null
  or v_route.updated_at is distinct from p_expected_route_updated_at then
  raise exception 'Route changed while the road quote was being calculated' using errcode='40001';
 end if;

 if p_organization_id is not null and not exists(
  select 1 from public.organizations o
  where o.id=p_organization_id and o.account_type='delivery_company'
 ) then
  raise exception 'Invalid delivery company' using errcode='22023';
 end if;

 v_distance:=round(p_road_distance_meters::numeric/1000,2);
 select * into v_price from public.calculate_delivery_price(
  p_organization_id,v_route.trip_type,v_distance
 );
 if v_price.pricing_rule_id is null then
  raise exception 'No active delivery pricing rule' using errcode='22023';
 end if;

 select exists(
  select 1 from public.service_requests parent
  where parent.id=v_request.parent_request_id and parent.request_type='food_order'
 ) into v_is_food_order;

 update public.delivery_route_details
 set road_distance_meters=p_road_distance_meters,
     road_duration_seconds=p_road_duration_seconds,
     route_geometry=p_route_geometry,
     route_provider='osrm',
     quoted_delivery_fee_egp=v_price.delivery_fee_egp,
     pricing_rule_id=v_price.pricing_rule_id,
     quote_created_at=now(),
     quote_expires_at=p_quote_expires_at,
     updated_at=now()
 where delivery_request_id=p_delivery_request_id;

 if p_organization_id is null then
  insert into public.delivery_route_quotes(
   delivery_request_id,organization_id,pricing_rule_id,road_distance_km,
   delivery_fee_egp,quote_expires_at,approval_token
  ) values(
   p_delivery_request_id,null,v_price.pricing_rule_id,v_distance,
   v_price.delivery_fee_egp,p_quote_expires_at,gen_random_uuid()
  )
  on conflict(delivery_request_id) where organization_id is null
  do update set pricing_rule_id=excluded.pricing_rule_id,
   road_distance_km=excluded.road_distance_km,
   delivery_fee_egp=excluded.delivery_fee_egp,
   quote_created_at=now(),quote_expires_at=excluded.quote_expires_at,
   approval_token=gen_random_uuid(),updated_at=now()
  returning id,approval_token into v_quote_id,v_quote_token;
 else
  insert into public.delivery_route_quotes(
   delivery_request_id,organization_id,pricing_rule_id,road_distance_km,
   delivery_fee_egp,quote_expires_at
  ) values(
   p_delivery_request_id,p_organization_id,v_price.pricing_rule_id,v_distance,
   v_price.delivery_fee_egp,p_quote_expires_at
  )
  on conflict(delivery_request_id,organization_id) where organization_id is not null
  do update set pricing_rule_id=excluded.pricing_rule_id,
   road_distance_km=excluded.road_distance_km,
   delivery_fee_egp=excluded.delivery_fee_egp,
   quote_created_at=now(),quote_expires_at=excluded.quote_expires_at,
   updated_at=now()
  returning id into v_quote_id;
 end if;

 return jsonb_build_object(
  'success',true,
  'quote_id',case when v_is_food_order and p_organization_id is null then null else v_quote_id end,
  'quote_token',case when v_is_food_order and p_organization_id is null then v_quote_token else null end,
  'quote_expires_at',p_quote_expires_at,
  'pricing',jsonb_build_object(
   'pricing_rule_id',v_price.pricing_rule_id,
   'base_fee_egp',v_price.base_fee_egp,
   'price_per_km_egp',v_price.price_per_km_egp,
   'minimum_fee_egp',v_price.minimum_fee_egp,
   'road_distance_km',v_price.road_distance_km,
   'delivery_fee_egp',v_price.delivery_fee_egp
  )
 );
end;
$function$;

revoke all on function public.save_delivery_route_quote_atomic(uuid,uuid,timestamptz,bigint,integer,jsonb,timestamptz)
 from public,anon,authenticated;
grant execute on function public.save_delivery_route_quote_atomic(uuid,uuid,timestamptz,bigint,integer,jsonb,timestamptz)
 to service_role;

commit;
