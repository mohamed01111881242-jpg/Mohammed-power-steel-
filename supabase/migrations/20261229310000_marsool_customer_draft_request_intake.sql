-- Customer-owned Marsool request intake. Drafts are never dispatched or priced here.
create or replace function public.marsool_customer_create_draft_request(
  p_request_kind text,
  p_origin_snapshot jsonb,
  p_destination_snapshot jsonb,
  p_shipment_details jsonb,
  p_idempotency_key text
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_actor uuid := (select auth.uid());
  v_existing public.marsool_delivery_requests%rowtype;
  v_id uuid;
  v_lat numeric;
  v_lon numeric;
  v_dest_lat numeric;
  v_dest_lon numeric;
begin
  if v_actor is null then
    raise exception 'Authentication required' using errcode='42501';
  end if;
  if char_length(trim(coalesce(p_request_kind,''))) not between 2 and 40
     or p_origin_snapshot is null or jsonb_typeof(p_origin_snapshot)<>'object'
     or p_destination_snapshot is null or jsonb_typeof(p_destination_snapshot)<>'object'
     or p_shipment_details is null or jsonb_typeof(p_shipment_details)<>'object'
     or char_length(trim(coalesce(p_idempotency_key,''))) not between 8 and 128 then
    raise exception 'Request type, pickup, destination, shipment details and idempotency key are required' using errcode='22023';
  end if;

  v_lat:=coalesce(nullif(p_origin_snapshot->>'latitude','')::numeric,
    nullif(p_origin_snapshot->>'lat','')::numeric,
    nullif(p_origin_snapshot->'coordinates'->>'latitude','')::numeric,
    nullif(p_origin_snapshot->'coordinates'->>'lat','')::numeric);
  v_lon:=coalesce(nullif(p_origin_snapshot->>'longitude','')::numeric,
    nullif(p_origin_snapshot->>'lng','')::numeric,
    nullif(p_origin_snapshot->>'lon','')::numeric,
    nullif(p_origin_snapshot->'coordinates'->>'longitude','')::numeric,
    nullif(p_origin_snapshot->'coordinates'->>'lng','')::numeric,
    nullif(p_origin_snapshot->'coordinates'->>'lon','')::numeric);
  v_dest_lat:=coalesce(nullif(p_destination_snapshot->>'latitude','')::numeric,
    nullif(p_destination_snapshot->>'lat','')::numeric,
    nullif(p_destination_snapshot->'coordinates'->>'latitude','')::numeric,
    nullif(p_destination_snapshot->'coordinates'->>'lat','')::numeric);
  v_dest_lon:=coalesce(nullif(p_destination_snapshot->>'longitude','')::numeric,
    nullif(p_destination_snapshot->>'lng','')::numeric,
    nullif(p_destination_snapshot->>'lon','')::numeric,
    nullif(p_destination_snapshot->'coordinates'->>'longitude','')::numeric,
    nullif(p_destination_snapshot->'coordinates'->>'lng','')::numeric,
    nullif(p_destination_snapshot->'coordinates'->>'lon','')::numeric);

  -- Address-only drafts are allowed. Coordinates, when supplied, must be complete and valid.
  -- A draft without trusted route coordinates cannot be opened for dispatch.
  if ((v_lat is null) <> (v_lon is null))
     or ((v_dest_lat is null) <> (v_dest_lon is null))
     or (v_lat is not null and (v_lat not between -90 and 90 or v_lon not between -180 and 180))
     or (v_dest_lat is not null and (v_dest_lat not between -90 and 90 or v_dest_lon not between -180 and 180)) then
    raise exception 'Optional pickup and destination coordinates must be complete and valid' using errcode='22023';
  end if;
  if coalesce(nullif(trim(p_origin_snapshot->>'address'),''),nullif(trim(p_origin_snapshot->>'formatted_address'),'')) is null
     or coalesce(nullif(trim(p_destination_snapshot->>'address'),''),nullif(trim(p_destination_snapshot->>'formatted_address'),'')) is null then
    raise exception 'Pickup and destination address descriptions are required' using errcode='22023';
  end if;

  select * into v_existing
  from public.marsool_delivery_requests
  where customer_user_id=v_actor and idempotency_key=trim(p_idempotency_key)
  for update;
  if found then
    if v_existing.request_kind<>trim(p_request_kind)
       or v_existing.origin_snapshot<>p_origin_snapshot
       or v_existing.destination_snapshot<>p_destination_snapshot
       or v_existing.shipment_details<>p_shipment_details then
      raise exception 'Idempotency key was already used for a different request';
    end if;
    return jsonb_build_object('request_id',v_existing.id,'status',v_existing.request_status,
      'quoted_fare',v_existing.quoted_fare,'quoted_distance_km',v_existing.quoted_distance_km,
      'replayed',true);
  end if;

  insert into public.marsool_delivery_requests(
    customer_user_id,request_status,request_kind,origin_snapshot,destination_snapshot,
    shipment_details,idempotency_key
  ) values (
    v_actor,'draft',trim(p_request_kind),p_origin_snapshot,p_destination_snapshot,
    p_shipment_details,trim(p_idempotency_key)
  ) returning id into v_id;

  return jsonb_build_object('request_id',v_id,'status','draft',
    'quoted_fare',null,'quoted_distance_km',null,'replayed',false,
    'next_step','awaiting_trusted_route_quote_and_customer_confirmation');
end;
$function$;

create or replace function public.marsool_customer_get_my_requests()
returns table(
  request_id uuid,
  request_status text,
  request_kind text,
  origin_snapshot jsonb,
  destination_snapshot jsonb,
  shipment_details jsonb,
  quoted_distance_km numeric,
  quoted_fare numeric,
  currency_code text,
  created_at timestamptz,
  updated_at timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_actor uuid := (select auth.uid());
begin
  if v_actor is null then
    raise exception 'Authentication required' using errcode='42501';
  end if;
  return query
  select r.id,r.request_status,r.request_kind,r.origin_snapshot,r.destination_snapshot,
    r.shipment_details,r.quoted_distance_km,r.quoted_fare,r.currency_code,r.created_at,r.updated_at
  from public.marsool_delivery_requests r
  where r.customer_user_id=v_actor
  order by r.created_at desc
  limit 100;
end;
$function$;

revoke all on function public.marsool_customer_create_draft_request(text,jsonb,jsonb,jsonb,text) from public,anon;
grant execute on function public.marsool_customer_create_draft_request(text,jsonb,jsonb,jsonb,text) to authenticated;
revoke all on function public.marsool_customer_get_my_requests() from public,anon;
grant execute on function public.marsool_customer_get_my_requests() to authenticated;

comment on function public.marsool_customer_create_draft_request(text,jsonb,jsonb,jsonb,text) is
  'Creates an owner-scoped Marsool draft only. It never accepts client-supplied fare/distance and never dispatches before trusted routing, pricing and explicit customer confirmation.';
comment on function public.marsool_customer_get_my_requests() is
  'Returns only the authenticated customer own Marsool requests and address snapshots.';


create or replace function public.marsool_get_my_freelance_active_delivery()
returns table(
 assignment_id uuid,request_id uuid,request_status text,request_kind text,
 quoted_distance_km numeric,quoted_fare numeric,currency_code text,
 origin_snapshot jsonb,destination_snapshot jsonb,shipment_details jsonb,
 accepted_at timestamptz,updated_at timestamptz
)
language plpgsql stable security definer set search_path=''
as $function$
declare v_actor uuid:=(select auth.uid());
begin
 if v_actor is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not exists(select 1 from public.marsool_courier_profiles p
   where p.user_id=v_actor and p.courier_kind='freelance'
    and p.approval_status='approved' and p.account_status='active') then
  raise exception 'Approved active freelance Marsool courier required' using errcode='42501';
 end if;
 return query
 select a.id,r.id,r.request_status,r.request_kind,r.quoted_distance_km,r.quoted_fare,
  r.currency_code,r.origin_snapshot,r.destination_snapshot,r.shipment_details,
  a.responded_at,r.updated_at
 from public.marsool_dispatch_assignments a
 join public.marsool_delivery_requests r on r.id=a.request_id
 where a.courier_user_id=v_actor and a.courier_kind='freelance'
  and a.assignment_status='accepted'
  and r.request_status in ('accepted','picked_up','in_transit','delivered')
 order by a.responded_at desc nulls last
 limit 1;
end;
$function$;
revoke all on function public.marsool_get_my_freelance_active_delivery() from public,anon;
grant execute on function public.marsool_get_my_freelance_active_delivery() to authenticated;


create or replace function public.marsool_freelance_mark_picked_up(p_request_id uuid,p_idempotency_key text)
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
 select * into v_request from public.marsool_delivery_requests where id=p_request_id for update;
 if not found then raise exception 'Marsool request not found' using errcode='P0002'; end if;
 select * into v_event from public.marsool_dispatch_events where idempotency_key=trim(p_idempotency_key);
 if found then
  if v_event.request_id<>p_request_id or v_event.actor_user_id<>v_actor
    or v_event.event_type<>'freelance_courier_picked_up' then
   raise exception 'Pickup idempotency key conflicts with another action';
  end if;
  return jsonb_build_object('request_id',p_request_id,'status',v_event.resulting_status,'replayed',true);
 end if;
 if not exists(select 1 from public.marsool_dispatch_assignments a
   join public.marsool_courier_profiles p on p.user_id=a.courier_user_id
   where a.request_id=p_request_id and a.courier_user_id=v_actor
    and a.courier_kind='freelance' and a.assignment_status='accepted'
    and p.courier_kind='freelance' and p.approval_status='approved' and p.account_status='active') then
  raise exception 'Only the assigned approved freelance courier may confirm pickup' using errcode='42501';
 end if;
 if v_request.request_status<>'accepted' then raise exception 'Request is not waiting for pickup'; end if;
 update public.marsool_delivery_requests set request_status='picked_up',updated_at=now() where id=p_request_id;
 insert into public.marsool_dispatch_events(request_id,actor_user_id,event_type,previous_status,resulting_status,event_details,idempotency_key)
 values(p_request_id,v_actor,'freelance_courier_picked_up','accepted','picked_up',jsonb_build_object('picked_up_at',now()),trim(p_idempotency_key));
 return jsonb_build_object('request_id',p_request_id,'status','picked_up','replayed',false);
end;
$function$;

create or replace function public.marsool_freelance_mark_in_transit(p_request_id uuid,p_idempotency_key text)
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
 select * into v_request from public.marsool_delivery_requests where id=p_request_id for update;
 if not found then raise exception 'Marsool request not found' using errcode='P0002'; end if;
 select * into v_event from public.marsool_dispatch_events where idempotency_key=trim(p_idempotency_key);
 if found then
  if v_event.request_id<>p_request_id or v_event.actor_user_id<>v_actor
    or v_event.event_type<>'freelance_courier_started_transit' then
   raise exception 'Transit idempotency key conflicts with another action';
  end if;
  return jsonb_build_object('request_id',p_request_id,'status',v_event.resulting_status,'replayed',true);
 end if;
 if not exists(select 1 from public.marsool_dispatch_assignments a
   join public.marsool_courier_profiles p on p.user_id=a.courier_user_id
   where a.request_id=p_request_id and a.courier_user_id=v_actor
    and a.courier_kind='freelance' and a.assignment_status='accepted'
    and p.courier_kind='freelance' and p.approval_status='approved' and p.account_status='active') then
  raise exception 'Only the assigned approved freelance courier may start transit' using errcode='42501';
 end if;
 if v_request.request_status<>'picked_up' then raise exception 'Request must be picked up before transit'; end if;
 update public.marsool_delivery_requests set request_status='in_transit',updated_at=now() where id=p_request_id;
 insert into public.marsool_dispatch_events(request_id,actor_user_id,event_type,previous_status,resulting_status,event_details,idempotency_key)
 values(p_request_id,v_actor,'freelance_courier_started_transit','picked_up','in_transit',jsonb_build_object('started_transit_at',now()),trim(p_idempotency_key));
 return jsonb_build_object('request_id',p_request_id,'status','in_transit','replayed',false);
end;
$function$;

revoke all on function public.marsool_freelance_mark_picked_up(uuid,text) from public,anon;
grant execute on function public.marsool_freelance_mark_picked_up(uuid,text) to authenticated;
revoke all on function public.marsool_freelance_mark_in_transit(uuid,text) from public,anon;
grant execute on function public.marsool_freelance_mark_in_transit(uuid,text) to authenticated;


create or replace function public.marsool_customer_get_my_delivery_tracking(p_request_id uuid)
returns jsonb language plpgsql stable security definer set search_path=''
as $function$
declare
 v_actor uuid:=(select auth.uid());
 v_request public.marsool_delivery_requests%rowtype;
 v_assignment public.marsool_dispatch_assignments%rowtype;
 v_presence public.marsool_presence%rowtype;
 v_fresh boolean:=false;
begin
 if v_actor is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if p_request_id is null then raise exception 'Request is required' using errcode='22023'; end if;
 select * into v_request from public.marsool_delivery_requests
 where id=p_request_id and customer_user_id=v_actor;
 if not found then raise exception 'Customer request not found' using errcode='P0002'; end if;
 if v_request.request_status not in ('accepted','picked_up','in_transit') then
  raise exception 'Live courier tracking is available only after a courier accepts the request';
 end if;
 select * into v_assignment from public.marsool_dispatch_assignments
 where request_id=p_request_id and assignment_status='accepted'
  and courier_kind='freelance' order by responded_at desc limit 1;
 if not found then raise exception 'No accepted freelance courier is assigned'; end if;
 select * into v_presence from public.marsool_presence
 where courier_user_id=v_assignment.courier_user_id;
 if found then
  v_fresh:=v_presence.is_available
    and v_presence.heartbeat_at>=now()-interval '2 minutes'
    and v_presence.last_location_at>=now()-interval '2 minutes'
    and v_presence.last_latitude is not null and v_presence.last_longitude is not null;
 end if;
 return jsonb_build_object(
  'request_id',p_request_id,'request_status',v_request.request_status,
  'location_available',coalesce(v_fresh,false),
  'latitude',case when v_fresh then v_presence.last_latitude else null end,
  'longitude',case when v_fresh then v_presence.last_longitude else null end,
  'last_location_at',case when v_fresh then v_presence.last_location_at else null end
 );
end;
$function$;
revoke all on function public.marsool_customer_get_my_delivery_tracking(uuid) from public,anon;
grant execute on function public.marsool_customer_get_my_delivery_tracking(uuid) to authenticated;
