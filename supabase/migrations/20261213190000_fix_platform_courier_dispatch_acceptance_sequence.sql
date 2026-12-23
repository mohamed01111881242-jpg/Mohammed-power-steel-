-- Keep platform delivery requests open until a courier accepts the offer.
CREATE OR REPLACE FUNCTION public.dispatch_next_platform_courier(p_delivery_request_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 v_req public.service_requests%rowtype; v_assignment public.platform_delivery_assignments%rowtype;
 v_current_attempt public.platform_delivery_dispatch_attempts%rowtype;
 v_next uuid; v_next_no integer; v_pick_lat double precision; v_pick_lng double precision;
 v_target_city text;
begin
 select * into v_req from public.service_requests where id=p_delivery_request_id for update;
 if v_req.id is null or v_req.request_type<>'delivery' or v_req.status not in ('open','in_progress') then return jsonb_build_object('state','not_eligible'); end if;
 if exists(select 1 from public.delivery_request_pickup_locations x where x.delivery_request_id=v_req.id)
    or exists(select 1 from public.restaurant_external_delivery_dispatch x where x.delivery_request_id=v_req.id)
    or exists(select 1 from public.organizations org where org.id=v_req.organization_id and org.account_type='restaurant') then return jsonb_build_object('state','restaurant_lane'); end if;
 if not exists(select 1 from public.delivery_route_details rd where rd.delivery_request_id=v_req.id
   and rd.pickup_latitude is not null and rd.pickup_longitude is not null and rd.dropoff_latitude is not null and rd.dropoff_longitude is not null) then return jsonb_build_object('state','route_missing'); end if;
 if exists(select 1 from public.delivery_courier_assignments a where a.delivery_request_id=v_req.id
   and a.status in ('offered','accepted','heading_to_pickup','picked_up','heading_to_customer','delivered')) then return jsonb_build_object('state','company_assignment_active'); end if;
 if not (v_req.delivery_priority='urgent' or v_req.created_at<=now()-interval '30 minutes') then return jsonb_build_object('state','not_due'); end if;
 select * into v_assignment from public.platform_delivery_assignments where delivery_request_id=v_req.id for update;
 if v_assignment.id is not null and v_assignment.status in ('accepted','heading_to_pickup','picked_up','heading_to_customer','delivered') then
  return jsonb_build_object('state','platform_assignment_active','assignment_status',v_assignment.status);
 end if;
 if v_assignment.id is not null and v_assignment.status='offered' then
  select * into v_current_attempt from public.platform_delivery_dispatch_attempts where assignment_id=v_assignment.id and outcome='offered' order by attempt_number desc limit 1 for update;
  if v_current_attempt.id is not null and v_current_attempt.expires_at>now() then return jsonb_build_object('state','waiting','seconds_left',ceil(extract(epoch from(v_current_attempt.expires_at-now())))::int); end if;
  if v_current_attempt.id is not null then
   update public.platform_delivery_dispatch_attempts set outcome='no_response',responded_at=now() where id=v_current_attempt.id;
   insert into public.platform_delivery_events(assignment_id,event_type,details) values(v_assignment.id,'offer_expired',jsonb_build_object('courier_user_id',v_assignment.courier_user_id));
  end if;
  update public.platform_delivery_assignments set status='declined',responded_at=now(),updated_at=now() where id=v_assignment.id;
 end if;
 select rd.pickup_latitude,rd.pickup_longitude into v_pick_lat,v_pick_lng from public.delivery_route_details rd where rd.delivery_request_id=v_req.id;
 v_target_city:=nullif(trim(coalesce(v_req.city,'')),'');
 if v_target_city is null then return jsonb_build_object('state','request_city_missing'); end if;
 select p.user_id into v_next
 from public.platform_courier_profiles p
 join public.platform_courier_presence pr on pr.user_id=p.user_id
 left join lateral (
  select count(*) filter(where x.outcome='accepted') as accepted_count,
         count(*) filter(where x.outcome in ('accepted','rejected','no_response')) as decision_count,
         count(*) filter(where x.outcome='no_response') as missed_count
  from public.platform_delivery_dispatch_attempts x
  where x.courier_user_id=p.user_id and x.offered_at>now()-interval '30 days'
 ) hist on true
 where p.approval_status='approved' and cardinality(coalesce(p.service_areas,'{}'::text[]))>0
  and pr.is_available=true and pr.location_permission='granted'
  and pr.last_seen_at>now()-interval '3 minutes' and pr.current_latitude is not null and pr.current_longitude is not null
  and public.is_platform_courier_scheduled_now(p.user_id)
  and not exists(select 1 from public.platform_courier_leave_requests l where l.courier_user_id=p.user_id and l.status='approved' and l.starts_at<=now() and l.ends_at>now())
  and not exists(select 1 from public.memberships m join public.organizations o on o.id=m.organization_id where m.user_id=p.user_id and m.member_role='staff' and o.account_type='delivery_company')
  and exists(select 1 from unnest(p.service_areas) area where
    private.normalize_maaref_city(area)=private.normalize_maaref_city(v_target_city)
    or private.normalize_maaref_city(area) like '%'||private.normalize_maaref_city(v_target_city)||'%'
    or private.normalize_maaref_city(v_target_city) like '%'||private.normalize_maaref_city(area)||'%')
  and (
   not exists(select 1 from public.courier_zone_group_members zm join public.courier_zone_groups zg on zg.id=zm.group_id and zg.is_active
    where zm.user_id=p.user_id and zg.courier_source='platform')
   or exists(select 1 from public.courier_zone_group_members zm
    join public.courier_zone_groups zg on zg.id=zm.group_id and zg.is_active
    join public.courier_operating_zones zz on zz.group_id=zg.id and zz.is_active
    where zm.user_id=p.user_id and zg.courier_source='platform'
     and private.point_in_courier_polygon(v_pick_lat,v_pick_lng,zz.polygon_coordinates))
  )
  and not exists(select 1 from public.platform_delivery_dispatch_attempts x where x.delivery_request_id=v_req.id and x.courier_user_id=p.user_id)
  and not exists(select 1 from public.platform_delivery_assignments pending where pending.courier_user_id=p.user_id and pending.status='offered')
  and (select count(*) from public.platform_delivery_assignments a where a.courier_user_id=p.user_id and a.status in ('offered','accepted','heading_to_pickup','picked_up','heading_to_customer'))<2
 order by
  (0.60*sqrt(power((pr.current_latitude-v_pick_lat)*111.0,2)+power((pr.current_longitude-v_pick_lng)*111.0*cos(radians(v_pick_lat)),2)))
  +(5.0*(1.0-coalesce(hist.accepted_count::numeric/nullif(hist.decision_count,0),0.75)))
  +(4.0*coalesce(hist.missed_count::numeric/nullif(hist.decision_count,0),0))
  +(2.0*(select count(*) from public.platform_delivery_assignments a where a.courier_user_id=p.user_id and a.status in ('offered','accepted','heading_to_pickup','picked_up','heading_to_customer'))),
  pr.last_seen_at desc
 limit 1 for update of p skip locked;
 if v_next is null then
  if v_assignment.id is not null and v_assignment.status in ('declined','failed') then update public.service_requests set status='open',updated_at=now() where id=v_req.id and status='in_progress'; end if;
  return jsonb_build_object('state','no_available_courier');
 end if;
 if v_assignment.id is null then
  insert into public.platform_delivery_assignments(delivery_request_id,courier_user_id,status,offered_at,updated_at) values(v_req.id,v_next,'offered',now(),now()) returning * into v_assignment;
 else
  update public.platform_delivery_assignments set courier_user_id=v_next,status='offered',offered_at=now(),responded_at=null,picked_up_at=null,delivered_at=null,updated_at=now() where id=v_assignment.id returning * into v_assignment;
 end if;
 update public.offers set status='withdrawn',updated_at=now() where request_id=v_req.id and status in ('submitted','accepted');
 -- Request stays open while the courier offer is pending; acceptance starts it.
 select coalesce(max(attempt_number),0)+1 into v_next_no from public.platform_delivery_dispatch_attempts where delivery_request_id=v_req.id;
 insert into public.platform_delivery_dispatch_attempts(delivery_request_id,assignment_id,courier_user_id,attempt_number) values(v_req.id,v_assignment.id,v_next,v_next_no);
 insert into public.platform_delivery_events(assignment_id,event_type,details) values(v_assignment.id,'offered',jsonb_build_object('courier_user_id',v_next,'attempt_number',v_next_no,'response_seconds',45));
 perform private.queue_maaref_notification(v_next,'platform-courier-offer:'||v_assignment.id::text||':'||v_next_no::text,'delivery','مهمة توصيل جديدة من معارف',
  left(coalesce(v_req.title,'طلب توصيل')||' · أمامك 45 ثانية للقبول أو الاعتذار. افتح بوابة المندوب الآن.',220),
  'courier.html',jsonb_build_object('assignment_id',v_assignment.id,'request_id',v_req.id,'attempt_number',v_next_no,'response_seconds',45));
 return jsonb_build_object('state','offered','assignment_id',v_assignment.id,'courier_user_id',v_next,'attempt_number',v_next_no,'response_seconds',45);
end;
$function$;

-- Allow an accepted platform courier assignment to start a delivery request.
CREATE OR REPLACE FUNCTION private.guard_service_request_status()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
begin
  if new.status = 'in_progress' and old.status = 'open' then
    if not exists (
      select 1 from public.offers o
      where o.request_id = new.id and o.status = 'accepted'
    ) and not exists (
      select 1 from public.platform_delivery_assignments a
      where a.delivery_request_id = new.id and a.status = 'accepted'
    ) then
      raise exception 'A request can only enter progress after an offer or courier assignment is accepted';
    end if;
  end if;
  if new.status = 'completed' and old.status <> 'in_progress' then
    raise exception 'A request can only be completed after work has started';
  end if;
  return new;
end;
$function$;
