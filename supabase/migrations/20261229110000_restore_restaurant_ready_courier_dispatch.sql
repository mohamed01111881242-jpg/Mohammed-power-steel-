-- Restaurant-ready dispatch lane for Maaref-direct restaurant couriers.
-- Keeps the existing generic courier dispatcher unchanged for all non-restaurant requests.
-- Keep platform delivery requests open until a courier accepts the offer.
CREATE OR REPLACE FUNCTION public.dispatch_next_platform_courier(p_delivery_request_id uuid,p_allow_restaurant_lane boolean)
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
 if not coalesce(p_allow_restaurant_lane,false) and (
    exists(select 1 from public.delivery_request_pickup_locations x where x.delivery_request_id=v_req.id)
    or exists(select 1 from public.restaurant_external_delivery_dispatch x where x.delivery_request_id=v_req.id)
    or exists(select 1 from public.organizations org where org.id=v_req.organization_id and org.account_type='restaurant')
 ) then return jsonb_build_object('state','restaurant_lane'); end if;
 if coalesce(p_allow_restaurant_lane,false)
    and not exists(select 1 from public.delivery_request_pickup_locations x where x.delivery_request_id=v_req.id) then
  return jsonb_build_object('state','restaurant_pickup_not_ready');
 end if;
 if not exists(select 1 from public.delivery_route_details rd where rd.delivery_request_id=v_req.id
   and rd.pickup_latitude is not null and rd.pickup_longitude is not null and rd.dropoff_latitude is not null and rd.dropoff_longitude is not null) then return jsonb_build_object('state','route_missing'); end if;
 if exists(select 1 from public.delivery_courier_assignments a where a.delivery_request_id=v_req.id
   and a.status in ('offered','accepted','heading_to_pickup','picked_up','heading_to_customer','delivered')) then return jsonb_build_object('state','company_assignment_active'); end if;
 if coalesce(p_allow_restaurant_lane,false) then
  if not exists(select 1 from public.delivery_request_pickup_locations pl
    where pl.delivery_request_id=v_req.id and pl.ready_at<=now()) then
   return jsonb_build_object('state','not_ready');
  end if;
 elsif not (v_req.delivery_priority='urgent' or v_req.created_at<=now()-interval '30 minutes') then
  return jsonb_build_object('state','not_due');
 end if;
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

create or replace function public.dispatch_next_platform_courier(p_delivery_request_id uuid)
returns jsonb language sql security definer set search_path=''
as $function$
 select public.dispatch_next_platform_courier(p_delivery_request_id,false);
$function$;

revoke all on function public.dispatch_next_platform_courier(uuid,boolean)
 from public,anon,authenticated;
revoke all on function public.dispatch_next_platform_courier(uuid)
 from public,anon,authenticated;

create or replace function private.dispatch_ready_restaurant_food_order(
 p_delivery_request_id uuid
) returns jsonb
language plpgsql
security definer
set search_path=''
as $function$
declare
 v_request public.service_requests%rowtype;
 v_pickup public.delivery_request_pickup_locations%rowtype;
 v_result jsonb;
 v_parent uuid;
begin
 select * into v_request
 from public.service_requests r
 where r.id=p_delivery_request_id
  and r.request_type='delivery'
  and r.title like 'طلب توصيل خارجي:%'
 for update;

 if v_request.id is null or v_request.status not in ('open','in_progress') then
  return jsonb_build_object('state','not_eligible');
 end if;

 select * into v_pickup
 from public.delivery_request_pickup_locations pl
 where pl.delivery_request_id=v_request.id;

 if v_pickup.delivery_request_id is null or v_pickup.ready_at>now() then
  return jsonb_build_object('state','not_ready');
 end if;

 select parent_request_id into v_parent
 from public.service_requests
 where id=v_request.id;

 if v_parent is null or not exists(
  select 1 from public.service_requests food
  join public.offers accepted on accepted.request_id=food.id
   and accepted.provider_organization_id=v_pickup.restaurant_organization_id
   and accepted.status='accepted'
  where food.id=v_parent and food.request_type='food_order'
   and food.status='in_progress'
 ) then
  return jsonb_build_object('state','food_order_not_accepted');
 end if;

 if exists(select 1 from public.restaurant_external_delivery_dispatch d
   where d.delivery_request_id=v_request.id and d.status='accepted') then
  return jsonb_build_object('state','company_partner_accepted');
 end if;

 if exists(select 1 from public.delivery_courier_assignments a
   where a.delivery_request_id=v_request.id
    and a.status in ('offered','accepted','heading_to_pickup','picked_up','heading_to_customer','delivered')) then
  return jsonb_build_object('state','company_assignment_active');
 end if;

 -- A company rejection advances the already-ordered company queue. Do not
 -- restart the free-courier lane after a company has formally declined.
 if exists(select 1 from public.restaurant_external_delivery_dispatch d
   where d.delivery_request_id=v_request.id and d.status='rejected') then
  perform private.refresh_restaurant_delivery_partner_sla(v_request.id);
  if exists(select 1 from public.restaurant_external_delivery_dispatch d
    where d.delivery_request_id=v_request.id
     and d.status='pending'
     and d.turn_started_at is not null
     and d.response_deadline_at>now()) then
   return jsonb_build_object('state','company_partner_queue_advanced');
  end if;
  -- No eligible company turn remains: re-check the free-courier pool.
 end if;

 v_result:=public.dispatch_next_platform_courier(v_request.id,true);

 if v_result->>'state' in ('offered','waiting','platform_assignment_active','company_assignment_active') then
  return v_result;
 end if;

 if v_result->>'state' in ('no_available_courier','not_ready','route_missing','request_city_missing') then
  perform private.refresh_restaurant_delivery_partner_sla(v_request.id);
  return v_result || jsonb_build_object('company_partner_sla_refreshed',true);
 end if;

 return v_result;
end;
$function$;

revoke all on function private.dispatch_ready_restaurant_food_order(uuid)
 from public,anon,authenticated;
grant execute on function private.dispatch_ready_restaurant_food_order(uuid)
 to service_role;

create or replace function public.dispatch_waiting_restaurant_food_orders()
returns integer
language plpgsql
security definer
set search_path=''
as $function$
declare
 v_item record;
 v_count integer:=0;
begin
 if (select auth.uid()) is null
  and current_setting('request.jwt.claim.role',true) is distinct from 'service_role'
  and current_user not in ('postgres','supabase_admin') then
  raise exception 'Authentication required' using errcode='42501';
 end if;

 for v_item in
  select r.id
  from public.service_requests r
  join public.delivery_request_pickup_locations pl on pl.delivery_request_id=r.id
  where r.request_type='delivery'
   and r.title like 'طلب توصيل خارجي:%'
   and r.status in ('open','in_progress')
   and pl.ready_at<=now()
   and exists(
    select 1 from public.service_requests food
    join public.offers accepted on accepted.request_id=food.id
     and accepted.provider_organization_id=pl.restaurant_organization_id
     and accepted.status='accepted'
    where food.id=r.parent_request_id
     and food.request_type='food_order'
     and food.status='in_progress'
   )
   and not exists(select 1 from public.restaurant_external_delivery_dispatch d
    where d.delivery_request_id=r.id and d.status='accepted')
  order by pl.ready_at,r.created_at
  limit 100
  for update of r skip locked
 loop
  perform private.dispatch_ready_restaurant_food_order(v_item.id);
  v_count:=v_count+1;
 end loop;
 return v_count;
end;
$function$;

revoke all on function public.dispatch_waiting_restaurant_food_orders()
 from public,anon;
grant execute on function public.dispatch_waiting_restaurant_food_orders()
 to authenticated,service_role;

-- Advance restaurant-ready courier offers independently of page heartbeats.
do $schedule$
declare v_job_id bigint;
begin
 if to_regclass('cron.job') is not null then
  select jobid into v_job_id from cron.job
  where jobname='maaref-restaurant-ready-free-courier-dispatch';
  if v_job_id is not null then perform cron.unschedule(v_job_id); end if;
  perform cron.schedule(
   'maaref-restaurant-ready-free-courier-dispatch',
   '15 seconds',
   'select public.dispatch_waiting_restaurant_food_orders();'
  );
 end if;
end
$schedule$;


-- A declined restaurant courier offer must advance immediately, not call the
-- generic dispatcher which intentionally rejects restaurant-lane requests.
create or replace function public.respond_to_platform_delivery_offer(
 p_assignment_id uuid,p_decision text
) returns jsonb
language plpgsql
security definer
set search_path=''
as $function$
declare
 v_user uuid := (select auth.uid());
 v_assignment public.platform_delivery_assignments%rowtype;
 v_attempt public.platform_delivery_dispatch_attempts%rowtype;
 v_next jsonb;
begin
 if v_user is null then
  raise exception 'Authentication required' using errcode='42501';
 end if;
 if p_decision not in ('accepted','declined') then
  raise exception 'Invalid decision';
 end if;

 select * into v_assignment
 from public.platform_delivery_assignments
 where id=p_assignment_id
 for update;

 if v_assignment.id is null or v_assignment.courier_user_id<>v_user then
  raise exception 'هذه المهمة ليست مسندة إليك' using errcode='42501';
 end if;
 if v_assignment.status<>'offered' then
  return jsonb_build_object('state',v_assignment.status);
 end if;

 select * into v_attempt
 from public.platform_delivery_dispatch_attempts
 where assignment_id=v_assignment.id
  and courier_user_id=v_user
  and outcome='offered'
 order by attempt_number desc
 limit 1
 for update;

 if v_attempt.id is null or v_attempt.expires_at<=now() then
  if v_attempt.id is not null then
   update public.platform_delivery_dispatch_attempts
   set outcome='no_response',responded_at=now()
   where id=v_attempt.id;
  end if;
  update public.platform_delivery_assignments
  set status='declined',responded_at=now(),updated_at=now()
  where id=v_assignment.id;
  insert into public.platform_delivery_events(assignment_id,actor_user_id,event_type,details)
  values(v_assignment.id,v_user,'offer_expired','{"response_seconds":45}');
  if exists(select 1 from public.delivery_request_pickup_locations pl
    where pl.delivery_request_id=v_assignment.delivery_request_id) then
   v_next:=private.dispatch_ready_restaurant_food_order(v_assignment.delivery_request_id);
  else
   v_next:=public.dispatch_next_platform_courier(v_assignment.delivery_request_id);
  end if;
  return jsonb_build_object('state','expired','dispatch',v_next);
 end if;

 update public.platform_delivery_dispatch_attempts
 set outcome=case when p_decision='accepted' then 'accepted' else 'rejected' end,
     responded_at=now()
 where id=v_attempt.id;

 update public.platform_delivery_assignments
 set status=p_decision,responded_at=now(),updated_at=now()
 where id=v_assignment.id;

 insert into public.platform_delivery_events(assignment_id,actor_user_id,event_type,details)
 values(v_assignment.id,v_user,p_decision,jsonb_build_object('attempt_number',v_attempt.attempt_number));

 if p_decision='accepted' then
  perform private.queue_maaref_notification(
   (select created_by from public.service_requests where id=v_assignment.delivery_request_id),
   'platform-delivery-accepted:'||v_assignment.delivery_request_id::text,
   'delivery','تم تأكيد مندوب طلبك',
   'قبل مندوب معارف تنفيذ طلب التوصيل وسيبدأ متابعة الاستلام.',
   'customer.html',
   jsonb_build_object('request_id',v_assignment.delivery_request_id,'assignment_id',v_assignment.id)
  );
 else
  if exists(select 1 from public.delivery_request_pickup_locations pl
    where pl.delivery_request_id=v_assignment.delivery_request_id) then
   v_next:=private.dispatch_ready_restaurant_food_order(v_assignment.delivery_request_id);
  else
   v_next:=public.dispatch_next_platform_courier(v_assignment.delivery_request_id);
  end if;
 end if;

 return jsonb_build_object('state',p_decision,'dispatch',v_next);
end;
$function$;

revoke all on function public.respond_to_platform_delivery_offer(uuid,text)
 from public,anon;
grant execute on function public.respond_to_platform_delivery_offer(uuid,text)
 to authenticated;
