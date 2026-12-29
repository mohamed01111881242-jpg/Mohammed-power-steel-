-- Marsool nearest-first freelance dispatch rounds and courier offer inbox.
-- A request is offered to a bounded nearest cohort; later rounds expand the radius.
alter table public.marsool_delivery_requests
  add column if not exists dispatch_round integer not null default 0
    check (dispatch_round >= 0),
  add column if not exists dispatch_radius_km numeric(8,2) not null default 0
    check (dispatch_radius_km >= 0),
  add column if not exists next_dispatch_at timestamptz;

create index if not exists marsool_requests_due_dispatch_idx
  on public.marsool_delivery_requests(request_status,next_dispatch_at)
  where request_status in ('open','offered');

create or replace function public.marsool_support_dispatch_freelance_round(
  p_request_id uuid,
  p_batch_size integer default 5,
  p_idempotency_key text default null
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_actor uuid := (select auth.uid());
  v_request public.marsool_delivery_requests%rowtype;
  v_lat numeric;
  v_lon numeric;
  v_radius numeric;
  v_round integer;
  v_candidate record;
  v_assignment_id uuid;
  v_count integer := 0;
  v_key text;
begin
  if v_actor is null or not public.admin_check_platform_permission('support.manage') then
    raise exception 'Marsool dispatch permission required' using errcode='42501';
  end if;
  if p_request_id is null or p_batch_size not between 1 and 20
     or char_length(trim(coalesce(p_idempotency_key,''))) not between 8 and 80 then
    raise exception 'Request, batch size and idempotency key are required' using errcode='22023';
  end if;

  select * into v_request
  from public.marsool_delivery_requests
  where id=p_request_id
  for update;
  if not found then raise exception 'Marsool request not found' using errcode='P0002'; end if;
  if v_request.request_status not in ('open','offered') then
    raise exception 'Request is not eligible for freelance dispatch';
  end if;
  if v_request.next_dispatch_at is not null and v_request.next_dispatch_at > now() then
    raise exception 'Next dispatch round is not due yet';
  end if;

  -- Accept both common flat coordinate shapes and nested origin coordinates.
  v_lat := coalesce(
    nullif(v_request.origin_snapshot->>'latitude','')::numeric,
    nullif(v_request.origin_snapshot->>'lat','')::numeric,
    nullif(v_request.origin_snapshot->'coordinates'->>'latitude','')::numeric,
    nullif(v_request.origin_snapshot->'coordinates'->>'lat','')::numeric
  );
  v_lon := coalesce(
    nullif(v_request.origin_snapshot->>'longitude','')::numeric,
    nullif(v_request.origin_snapshot->>'lng','')::numeric,
    nullif(v_request.origin_snapshot->>'lon','')::numeric,
    nullif(v_request.origin_snapshot->'coordinates'->>'longitude','')::numeric,
    nullif(v_request.origin_snapshot->'coordinates'->>'lng','')::numeric,
    nullif(v_request.origin_snapshot->'coordinates'->>'lon','')::numeric
  );
  if v_lat is null or v_lon is null or v_lat not between -90 and 90 or v_lon not between -180 and 180 then
    raise exception 'Request origin must include valid latitude and longitude';
  end if;

  v_round := v_request.dispatch_round;
  v_radius := case v_round when 0 then 5 when 1 then 10 when 2 then 20 when 3 then 40 else 80 end;

  for v_candidate in
    select p.user_id,
      (6371 * 2 * asin(sqrt(
        power(sin(radians((pr.last_latitude-v_lat)/2)),2) +
        cos(radians(v_lat))*cos(radians(pr.last_latitude))*
        power(sin(radians((pr.last_longitude-v_lon)/2)),2)
      )))::numeric(10,3) as distance_km
    from public.marsool_courier_profiles p
    join public.marsool_presence pr on pr.courier_user_id=p.user_id
    where p.courier_kind='freelance'
      and p.approval_status='approved'
      and p.account_status='active'
      and pr.is_available
      and pr.last_latitude is not null and pr.last_longitude is not null
      and pr.heartbeat_at >= now()-interval '2 minutes'
      and pr.last_location_at >= now()-interval '2 minutes'
      and not exists (
        select 1 from public.marsool_dispatch_assignments a
        where a.courier_user_id=p.user_id
          and (a.assignment_status='accepted'
            or (a.assignment_status='offered' and a.expires_at>now()))
      )
      and not exists (
        select 1 from public.marsool_dispatch_assignments prior
        where prior.request_id=p_request_id
          and prior.courier_user_id=p.user_id
      )
      and (6371 * 2 * asin(sqrt(
        power(sin(radians((pr.last_latitude-v_lat)/2)),2) +
        cos(radians(v_lat))*cos(radians(pr.last_latitude))*
        power(sin(radians((pr.last_longitude-v_lon)/2)),2)
      ))) <= v_radius
    order by distance_km, p.user_id
    limit p_batch_size
  loop
    v_key := trim(p_idempotency_key)||':'||v_round||':'||v_candidate.user_id::text;
    insert into public.marsool_dispatch_assignments(
      request_id,courier_user_id,courier_kind,company_contract_id,
      assignment_status,offered_at,expires_at,idempotency_key
    ) values (
      p_request_id,v_candidate.user_id,'freelance',null,
      'offered',now(),now()+interval '45 seconds',left(v_key,100)
    ) returning id into v_assignment_id;

    insert into public.marsool_dispatch_events(
      request_id,assignment_id,actor_user_id,event_type,
      previous_status,resulting_status,event_details,idempotency_key
    ) values (
      p_request_id,v_assignment_id,v_actor,'freelance_offer_sent',
      v_request.request_status,'offered',
      jsonb_build_object('courier_user_id',v_candidate.user_id,
        'distance_km',v_candidate.distance_km,'radius_km',v_radius,'round',v_round),
      left(v_key,100)||':event'
    );
    v_count := v_count+1;
  end loop;

  update public.marsool_delivery_requests
  set request_status=case when v_count>0 then 'offered' else request_status end,
      dispatch_round=dispatch_round+1,
      dispatch_radius_km=v_radius,
      next_dispatch_at=now()+interval '45 seconds',
      updated_at=now()
  where id=p_request_id;

  return jsonb_build_object(
    'request_id',p_request_id,'round',v_round,'radius_km',v_radius,
    'offers_created',v_count,'next_round_at',now()+interval '45 seconds',
    'next_radius_km',case v_round when 0 then 10 when 1 then 20 when 2 then 40 else 80 end
  );
end;
$function$;

create or replace function public.marsool_get_my_freelance_offers()
returns table(
  assignment_id uuid,
  request_id uuid,
  offered_at timestamptz,
  expires_at timestamptz,
  request_kind text,
  distance_km numeric,
  quoted_fare numeric,
  currency_code text,
  origin_area text,
  origin_city text,
  destination_area text,
  destination_city text,
  shipment_summary jsonb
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
  if not exists (
    select 1 from public.marsool_courier_profiles p
    where p.user_id=v_actor and p.courier_kind='freelance'
      and p.approval_status='approved' and p.account_status='active'
  ) then
    raise exception 'Approved active freelance Marsool courier required' using errcode='42501';
  end if;

  return query
  select a.id,r.id,a.offered_at,a.expires_at,r.request_kind,
    r.quoted_distance_km,r.quoted_fare,r.currency_code,
    coalesce(r.origin_snapshot->>'area',r.origin_snapshot->>'district'),
    coalesce(r.origin_snapshot->>'city',r.origin_snapshot->>'city_name'),
    coalesce(r.destination_snapshot->>'area',r.destination_snapshot->>'district'),
    coalesce(r.destination_snapshot->>'city',r.destination_snapshot->>'city_name'),
    jsonb_strip_nulls(jsonb_build_object(
      'weight',r.shipment_details->>'weight',
      'size',r.shipment_details->>'size',
      'category',r.shipment_details->>'category'
    ))
  from public.marsool_dispatch_assignments a
  join public.marsool_delivery_requests r on r.id=a.request_id
  where a.courier_user_id=v_actor
    and a.courier_kind='freelance'
    and a.assignment_status='offered'
    and a.expires_at>now()
    and r.request_status in ('open','offered')
  order by a.offered_at desc
  limit 50;
end;
$function$;

revoke all on function public.marsool_support_dispatch_freelance_round(uuid,integer,text) from public,anon;
revoke all on function public.marsool_get_my_freelance_offers() from public,anon;
grant execute on function public.marsool_support_dispatch_freelance_round(uuid,integer,text) to authenticated;
grant execute on function public.marsool_get_my_freelance_offers() to authenticated;

comment on function public.marsool_support_dispatch_freelance_round(uuid,integer,text) is
  'Creates a nearest-first batch of 45-second offers to approved, online freelance Marsool couriers; rounds expand 5/10/20/40/80 km.';
comment on function public.marsool_get_my_freelance_offers() is
  'Returns only the authenticated approved freelance courier own active offers and coarse pickup/dropoff areas; never returns exact addresses.';
