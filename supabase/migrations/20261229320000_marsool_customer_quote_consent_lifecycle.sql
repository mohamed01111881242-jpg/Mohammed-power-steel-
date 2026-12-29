-- Marsool quote lifecycle: policy versions, support quote audit and explicit customer consent.
create table public.marsool_delivery_quote_events (
  id uuid primary key default gen_random_uuid(),
  request_id uuid not null references public.marsool_delivery_requests(id) on delete restrict,
  actor_user_id uuid not null references auth.users(id) on delete restrict,
  pricing_policy_id uuid not null references public.marsool_pricing_policies(id) on delete restrict,
  quoted_distance_km numeric(10,3) not null check (quoted_distance_km>0),
  quoted_fare numeric(12,2) not null check (quoted_fare>=0),
  currency_code text not null default 'EGP' check(currency_code='EGP'),
  route_snapshot jsonb not null check(jsonb_typeof(route_snapshot)='object'),
  pricing_snapshot jsonb not null check(jsonb_typeof(pricing_snapshot)='object'),
  idempotency_key text not null unique,
  created_at timestamptz not null default now()
);
create index marsool_quote_events_request_time_idx
  on public.marsool_delivery_quote_events(request_id,created_at desc);
alter table public.marsool_delivery_quote_events enable row level security;
revoke all on public.marsool_delivery_quote_events from anon,authenticated;

create or replace function private.reject_marsool_delivery_quote_event_mutation()
returns trigger language plpgsql set search_path=''
as $function$
begin
 raise exception 'Marsool quote audit events are append-only';
end;
$function$;
revoke all on function private.reject_marsool_delivery_quote_event_mutation() from public,anon,authenticated;
create trigger marsool_delivery_quote_events_append_only
before update or delete on public.marsool_delivery_quote_events
for each row execute function private.reject_marsool_delivery_quote_event_mutation();


create or replace function public.marsool_admin_create_pricing_policy(
  p_policy_name text,p_journey_scope text,p_city_code text,
  p_per_km_rate numeric,p_minimum_fare numeric,
  p_effective_from timestamptz,p_effective_until timestamptz,p_policy_version integer
) returns uuid
language plpgsql security definer set search_path=''
as $function$
declare v_id uuid;
begin
 if (select auth.uid()) is null or not private.is_platform_admin() then
  raise exception 'Platform administrator permission required' using errcode='42501';
 end if;
 if char_length(trim(coalesce(p_policy_name,''))) not between 3 and 100
   or p_journey_scope not in ('within_city','between_cities')
   or p_per_km_rate is null or p_per_km_rate<=0
   or p_minimum_fare is null or p_minimum_fare<=0
   or p_effective_from is null or (p_effective_until is not null and p_effective_until<=p_effective_from)
   or p_policy_version is null or p_policy_version<1 then
  raise exception 'Invalid versioned pricing policy terms' using errcode='22023';
 end if;
 insert into public.marsool_pricing_policies(
  policy_name,journey_scope,city_code,base_fare,per_km_rate,minimum_fare,
  currency_code,effective_from,effective_until,policy_version,is_active,created_by
 ) values (
  trim(p_policy_name),p_journey_scope,nullif(trim(coalesce(p_city_code,'')),''),
  0,p_per_km_rate,p_minimum_fare,'EGP',p_effective_from,p_effective_until,
  p_policy_version,false,(select auth.uid())
 ) returning id into v_id;
 return v_id;
end;
$function$;

create or replace function public.marsool_admin_activate_pricing_policy(p_policy_id uuid)
returns jsonb language plpgsql security definer set search_path=''
as $function$
declare v_policy public.marsool_pricing_policies%rowtype;
begin
 if (select auth.uid()) is null or not private.is_platform_admin() then
  raise exception 'Platform administrator permission required' using errcode='42501';
 end if;
 select * into v_policy from public.marsool_pricing_policies where id=p_policy_id for update;
 if not found or v_policy.effective_from>now()
   or (v_policy.effective_until is not null and v_policy.effective_until<=now()) then
  raise exception 'Pricing policy is missing or outside its effective period';
 end if;
 perform pg_advisory_xact_lock(hashtextextended(v_policy.journey_scope||':'||coalesce(v_policy.city_code,''),0));
 update public.marsool_pricing_policies
 set is_active=false
 where journey_scope=v_policy.journey_scope
   and coalesce(city_code,'')=coalesce(v_policy.city_code,'') and is_active;
 update public.marsool_pricing_policies set is_active=true where id=p_policy_id;
 return jsonb_build_object('policy_id',p_policy_id,'policy_version',v_policy.policy_version,'active',true);
end;
$function$;

create or replace function public.marsool_support_quote_customer_request(
 p_request_id uuid,p_pricing_policy_id uuid,p_route_distance_km numeric,
 p_route_snapshot jsonb,p_idempotency_key text
) returns jsonb language plpgsql security definer set search_path=''
as $function$
declare
 v_actor uuid:=(select auth.uid());
 v_request public.marsool_delivery_requests%rowtype;
 v_policy public.marsool_pricing_policies%rowtype;
 v_existing public.marsool_delivery_quote_events%rowtype;
 v_fare numeric(12,2);
 v_pricing jsonb;
 v_origin_lat numeric;
 v_origin_lon numeric;
 v_destination_lat numeric;
 v_destination_lon numeric;
 v_route_snapshot jsonb;
 v_origin_city text;
 v_destination_city text;
begin
 if v_actor is null or not public.admin_check_platform_permission('support.manage') then
  raise exception 'Marsool support management permission required' using errcode='42501';
 end if;
 if p_request_id is null or p_pricing_policy_id is null
   or p_route_distance_km is null or p_route_distance_km<=0 or p_route_distance_km>5000
   or p_route_snapshot is null or jsonb_typeof(p_route_snapshot)<>'object'
   or nullif(trim(coalesce(p_route_snapshot->>'provider','')),'') is null
   or nullif(trim(coalesce(p_route_snapshot->>'route_reference','')),'') is null
   or char_length(trim(coalesce(p_idempotency_key,''))) not between 8 and 128 then
  raise exception 'Request, active policy, verified route reference, distance and idempotency key are required';
 end if;
 if nullif(p_route_snapshot->>'route_distance_km','')::numeric is distinct from p_route_distance_km then
  raise exception 'Route snapshot distance must match the quoted route distance';
 end if;
 v_origin_lat:=nullif(p_route_snapshot->>'origin_latitude','')::numeric;
 v_origin_lon:=nullif(p_route_snapshot->>'origin_longitude','')::numeric;
 v_destination_lat:=nullif(p_route_snapshot->>'destination_latitude','')::numeric;
 v_destination_lon:=nullif(p_route_snapshot->>'destination_longitude','')::numeric;
 if v_origin_lat is null or v_origin_lon is null or v_destination_lat is null or v_destination_lon is null
   or v_origin_lat not between -90 and 90 or v_destination_lat not between -90 and 90
   or v_origin_lon not between -180 and 180 or v_destination_lon not between -180 and 180 then
  raise exception 'Verified route must include valid pickup and dropoff coordinates';
 end if;
 v_route_snapshot:=(p_route_snapshot-'reviewed_by'-'reviewed_at')
   ||jsonb_build_object('reviewed_by_user_id',v_actor,'reviewed_at',now());
 select * into v_request from public.marsool_delivery_requests where id=p_request_id for update;
 if not found or v_request.request_status not in ('draft','quoted') then
  raise exception 'Only a customer draft or unconfirmed quote can be priced';
 end if;
 select * into v_policy from public.marsool_pricing_policies
 where id=p_pricing_policy_id and is_active and effective_from<=now()
   and (effective_until is null or effective_until>now()) for share;
 if not found then raise exception 'An active effective pricing policy is required'; end if;
 v_origin_city:=lower(trim(coalesce(v_request.origin_snapshot->>'city_code',
   v_request.origin_snapshot->>'city',v_request.origin_snapshot->>'city_name','')));
 v_destination_city:=lower(trim(coalesce(v_request.destination_snapshot->>'city_code',
   v_request.destination_snapshot->>'city',v_request.destination_snapshot->>'city_name','')));
 if v_origin_city='' or v_destination_city='' then
  raise exception 'Pickup and destination cities are required for pricing';
 end if;
 if v_policy.city_code is not null
   and v_policy.city_code is distinct from coalesce(v_request.origin_snapshot->>'city_code',
     v_request.origin_snapshot->>'city',v_request.origin_snapshot->>'city_name') then
  raise exception 'Selected pricing policy does not match the request city';
 end if;
 if v_policy.journey_scope='within_city' and v_origin_city<>v_destination_city then
  raise exception 'Within-city pricing policy cannot price an inter-city journey';
 end if;
 if v_policy.journey_scope='between_cities' and v_origin_city=v_destination_city then
  raise exception 'Between-cities pricing policy cannot price a within-city journey';
 end if;
 select * into v_existing from public.marsool_delivery_quote_events where idempotency_key=trim(p_idempotency_key);
 if found then
  if v_existing.request_id<>p_request_id or v_existing.pricing_policy_id<>p_pricing_policy_id
   or v_existing.quoted_distance_km<>p_route_distance_km or (v_existing.route_snapshot-'reviewed_by_user_id'-'reviewed_at')<>(p_route_snapshot-'reviewed_by'-'reviewed_at') then
   raise exception 'Quote idempotency key conflicts with different route or policy';
  end if;
  return jsonb_build_object('request_id',p_request_id,'quote_id',v_existing.id,
   'distance_km',v_existing.quoted_distance_km,'fare',v_existing.quoted_fare,
   'currency_code',v_existing.currency_code,'replayed',true);
 end if;
 v_fare:=round(greatest(v_policy.minimum_fare,v_policy.per_km_rate*p_route_distance_km),2);
 v_pricing:=jsonb_build_object('policy_id',v_policy.id,'policy_name',v_policy.policy_name,
  'policy_version',v_policy.policy_version,'per_km_rate',v_policy.per_km_rate,
  'minimum_fare',v_policy.minimum_fare,
  'formula','greatest(minimum_fare, per_km_rate * route_distance_km)');
 insert into public.marsool_delivery_quote_events(
  request_id,actor_user_id,pricing_policy_id,quoted_distance_km,quoted_fare,
  route_snapshot,pricing_snapshot,idempotency_key
 ) values(p_request_id,v_actor,p_pricing_policy_id,p_route_distance_km,v_fare,
  v_route_snapshot,v_pricing,trim(p_idempotency_key)) returning * into v_existing;
 update public.marsool_delivery_requests set request_status='quoted',
  origin_snapshot=origin_snapshot||jsonb_build_object('latitude',v_origin_lat,'longitude',v_origin_lon),
  destination_snapshot=destination_snapshot||jsonb_build_object('latitude',v_destination_lat,'longitude',v_destination_lon),
  quoted_distance_km=p_route_distance_km,quoted_fare=v_fare,currency_code='EGP',
  pricing_policy_id=p_pricing_policy_id,
  pricing_policy_snapshot=v_pricing||jsonb_build_object('route_snapshot',v_route_snapshot),
  updated_at=now() where id=p_request_id;
 return jsonb_build_object('request_id',p_request_id,'quote_id',v_existing.id,
  'distance_km',p_route_distance_km,'fare',v_fare,'currency_code','EGP','replayed',false);
end;
$function$;

create or replace function public.marsool_customer_confirm_quote(p_request_id uuid,p_idempotency_key text)
returns jsonb language plpgsql security definer set search_path=''
as $function$
declare
 v_actor uuid:=(select auth.uid());
 v_request public.marsool_delivery_requests%rowtype;
 v_event public.marsool_dispatch_events%rowtype;
begin
 if v_actor is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if p_request_id is null or char_length(trim(coalesce(p_idempotency_key,''))) not between 8 and 128 then
  raise exception 'Request and idempotency key required' using errcode='22023';
 end if;
 select * into v_request from public.marsool_delivery_requests
 where id=p_request_id and customer_user_id=v_actor for update;
 if not found then raise exception 'Customer request not found' using errcode='P0002'; end if;
 select * into v_event from public.marsool_dispatch_events where idempotency_key=trim(p_idempotency_key);
 if found then
  if v_event.request_id<>p_request_id or v_event.actor_user_id<>v_actor
    or v_event.event_type<>'customer_quote_confirmed' then
   raise exception 'Confirmation idempotency key conflicts with another action';
  end if;
  return jsonb_build_object('request_id',p_request_id,'status',v_event.resulting_status,'replayed',true);
 end if;
 if v_request.request_status<>'quoted' or v_request.quoted_fare is null
   or v_request.quoted_distance_km is null or v_request.pricing_policy_id is null then
  raise exception 'A complete server-generated quote is required before confirmation';
 end if;
 update public.marsool_delivery_requests set request_status='open',next_dispatch_at=now(),updated_at=now()
 where id=p_request_id and request_status='quoted';
 insert into public.marsool_dispatch_events(
  request_id,actor_user_id,event_type,previous_status,resulting_status,event_details,idempotency_key
 ) values(p_request_id,v_actor,'customer_quote_confirmed','quoted','open',
  jsonb_build_object('quoted_fare',v_request.quoted_fare,'currency_code',v_request.currency_code,
   'quoted_distance_km',v_request.quoted_distance_km,'pricing_policy_id',v_request.pricing_policy_id),
  trim(p_idempotency_key));
 return jsonb_build_object('request_id',p_request_id,'status','open','replayed',false);
end;
$function$;

create or replace function public.marsool_customer_cancel_unassigned_request(p_request_id uuid,p_idempotency_key text)
returns jsonb language plpgsql security definer set search_path=''
as $function$
declare
 v_actor uuid:=(select auth.uid());
 v_request public.marsool_delivery_requests%rowtype;
begin
 if v_actor is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if p_request_id is null or char_length(trim(coalesce(p_idempotency_key,''))) not between 8 and 128 then
  raise exception 'Request and idempotency key required' using errcode='22023';
 end if;
 select * into v_request from public.marsool_delivery_requests
 where id=p_request_id and customer_user_id=v_actor for update;
 if not found then raise exception 'Customer request not found' using errcode='P0002'; end if;
 if v_request.request_status='cancelled' then
  return jsonb_build_object('request_id',p_request_id,'status','cancelled','replayed',true);
 end if;
 if v_request.request_status not in ('draft','quoted','open','offered')
   or exists(select 1 from public.marsool_dispatch_assignments
     where request_id=p_request_id and assignment_status='accepted') then
  raise exception 'Request can no longer be cancelled by the customer';
 end if;
 update public.marsool_dispatch_assignments set assignment_status='cancelled',responded_at=now()
 where request_id=p_request_id and assignment_status='offered';
 update public.marsool_delivery_requests set request_status='cancelled',next_dispatch_at=null,updated_at=now()
 where id=p_request_id;
 insert into public.marsool_dispatch_events(
  request_id,actor_user_id,event_type,previous_status,resulting_status,event_details,idempotency_key
 ) values(p_request_id,v_actor,'customer_request_cancelled',v_request.request_status,'cancelled',
  jsonb_build_object('cancelled_at',now()),trim(p_idempotency_key))
 on conflict(idempotency_key) do nothing;
 return jsonb_build_object('request_id',p_request_id,'status','cancelled','replayed',false);
end;
$function$;

revoke all on function public.marsool_admin_create_pricing_policy(text,text,text,numeric,numeric,timestamptz,timestamptz,integer) from public,anon;
grant execute on function public.marsool_admin_create_pricing_policy(text,text,text,numeric,numeric,timestamptz,timestamptz,integer) to authenticated;
revoke all on function public.marsool_admin_activate_pricing_policy(uuid) from public,anon;
grant execute on function public.marsool_admin_activate_pricing_policy(uuid) to authenticated;
revoke all on function public.marsool_support_quote_customer_request(uuid,uuid,numeric,jsonb,text) from public,anon;
grant execute on function public.marsool_support_quote_customer_request(uuid,uuid,numeric,jsonb,text) to authenticated;
revoke all on function public.marsool_customer_confirm_quote(uuid,text) from public,anon;
grant execute on function public.marsool_customer_confirm_quote(uuid,text) to authenticated;
revoke all on function public.marsool_customer_cancel_unassigned_request(uuid,text) from public,anon;
grant execute on function public.marsool_customer_cancel_unassigned_request(uuid,text) to authenticated;


create or replace function public.marsool_support_get_pending_customer_requests()
returns table(
 request_id uuid,request_status text,request_kind text,
 origin_snapshot jsonb,destination_snapshot jsonb,shipment_details jsonb,
 created_at timestamptz
)
language plpgsql stable security definer set search_path=''
as $function$
begin
 if (select auth.uid()) is null or not public.admin_check_platform_permission('support.manage') then
  raise exception 'Marsool support management permission required' using errcode='42501';
 end if;
 return query
 select r.id,r.request_status,r.request_kind,r.origin_snapshot,r.destination_snapshot,r.shipment_details,r.created_at
 from public.marsool_delivery_requests r
 where r.request_status in ('draft','quoted')
 order by r.created_at asc limit 100;
end;
$function$;

create or replace function public.marsool_admin_get_pricing_policies()
returns table(
 policy_id uuid,policy_name text,journey_scope text,city_code text,
 base_fare numeric,per_km_rate numeric,minimum_fare numeric,
 effective_from timestamptz,effective_until timestamptz,
 policy_version integer,is_active boolean
)
language plpgsql stable security definer set search_path=''
as $function$
begin
 if (select auth.uid()) is null or not private.is_platform_admin() then
  raise exception 'Platform administrator permission required' using errcode='42501';
 end if;
 return query
 select p.id,p.policy_name,p.journey_scope,p.city_code,p.base_fare,p.per_km_rate,
  p.minimum_fare,p.effective_from,p.effective_until,p.policy_version,p.is_active
 from public.marsool_pricing_policies p
 order by p.created_at desc limit 100;
end;
$function$;

revoke all on function public.marsool_support_get_pending_customer_requests() from public,anon;
grant execute on function public.marsool_support_get_pending_customer_requests() to authenticated;
revoke all on function public.marsool_admin_get_pricing_policies() from public,anon;
grant execute on function public.marsool_admin_get_pricing_policies() to authenticated;


create or replace function public.marsool_support_get_active_pricing_policies()
returns table(
 policy_id uuid,policy_name text,journey_scope text,city_code text,
 per_km_rate numeric,minimum_fare numeric,policy_version integer
)
language plpgsql stable security definer set search_path=''
as $function$
begin
 if (select auth.uid()) is null or not public.admin_check_platform_permission('support.manage') then
  raise exception 'Marsool support management permission required' using errcode='42501';
 end if;
 return query
 select p.id,p.policy_name,p.journey_scope,p.city_code,p.per_km_rate,p.minimum_fare,p.policy_version
 from public.marsool_pricing_policies p
 where p.is_active and p.effective_from<=now()
   and (p.effective_until is null or p.effective_until>now())
 order by p.journey_scope,p.city_code,p.policy_name;
end;
$function$;
revoke all on function public.marsool_support_get_active_pricing_policies() from public,anon;
grant execute on function public.marsool_support_get_active_pricing_policies() to authenticated;
