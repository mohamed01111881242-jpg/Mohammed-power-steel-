
create or replace function private.dispatch_ready_restaurant_food_order(p_delivery_request_id uuid)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare
 v_req public.service_requests%rowtype;
 v_parent_stage text;
 v_assignment public.platform_delivery_assignments%rowtype;
 v_attempt public.platform_delivery_dispatch_attempts%rowtype;
 v_next uuid;
 v_attempt_no integer;
 v_pick_lat double precision;
 v_pick_lng double precision;
 v_trip_type text;
 v_dropoff_city text;
begin
 select * into v_req from public.service_requests r
 where r.id=p_delivery_request_id and r.request_type='delivery'
  and r.parent_request_id is not null and r.status in ('open','in_progress') for update;
 if v_req.id is null then return jsonb_build_object('state','not_eligible'); end if;
 select op.status into v_parent_stage
 from public.service_requests parent
 join public.restaurant_order_operations op on op.request_id=parent.id
 where parent.id=v_req.parent_request_id and parent.request_type='food_order'
  and parent.targeted_provider_organization_id=v_req.organization_id
  and op.restaurant_organization_id=v_req.organization_id;
 if v_parent_stage is distinct from 'ready' then return jsonb_build_object('state','food_order_not_ready'); end if;
 if exists(select 1 from public.restaurant_external_delivery_dispatch x where x.delivery_request_id=v_req.id and x.status='accepted') then
  return jsonb_build_object('state','company_partner_lane');
 end if;
 select rd.pickup_latitude,rd.pickup_longitude,rd.trip_type,rd.dropoff_city
 into v_pick_lat,v_pick_lng,v_trip_type,v_dropoff_city
 from public.delivery_route_details rd where rd.delivery_request_id=v_req.id;
 if v_pick_lat is null or v_pick_lng is null
  or not exists(select 1 from public.delivery_route_details rd where rd.delivery_request_id=v_req.id and rd.dropoff_latitude is not null and rd.dropoff_longitude is not null) then
  return jsonb_build_object('state','route_missing');
 end if;
 if exists(select 1 from public.delivery_courier_assignments a where a.delivery_request_id=v_req.id and a.status in ('offered','accepted','heading_to_pickup','picked_up','heading_to_customer','delivered')) then
  return jsonb_build_object('state','company_assignment_active');
 end if;
 -- Partner companies get the first opportunity. Do not offer the same delivery to a free courier while an eligible partner is still pending.
 if exists(
  select 1 from public.restaurant_external_delivery_dispatch x
  join public.delivery_coverage_areas origin_area on origin_area.organization_id=x.delivery_organization_id
   and origin_area.is_active and lower(trim(origin_area.city))=lower(trim(v_req.city))
  where x.delivery_request_id=v_req.id and x.status='pending'
   and (v_trip_type<>'intercity' or exists(
    select 1 from public.delivery_coverage_areas dest_area
    where dest_area.organization_id=x.delivery_organization_id and dest_area.is_active
     and lower(trim(dest_area.city))=lower(trim(v_dropoff_city))
   ))
 ) then return jsonb_build_object('state','waiting_company_partner'); end if;
 select * into v_assignment from public.platform_delivery_assignments where delivery_request_id=v_req.id for update;
 if v_assignment.id is not null and v_assignment.status in ('accepted','heading_to_pickup','picked_up','heading_to_customer','delivered') then
  return jsonb_build_object('state','platform_assignment_active','assignment_status',v_assignment.status);
 end if;
 if v_assignment.id is not null and v_assignment.status='offered' then
  select * into v_attempt from public.platform_delivery_dispatch_attempts
  where assignment_id=v_assignment.id and outcome='offered' order by attempt_number desc limit 1 for update;
  if v_attempt.id is not null and v_attempt.expires_at>now() then
   return jsonb_build_object('state','waiting','seconds_left',ceil(extract(epoch from(v_attempt.expires_at-now())))::int);
  end if;
  if v_attempt.id is not null then
   update public.platform_delivery_dispatch_attempts set outcome='no_response',responded_at=now() where id=v_attempt.id;
   insert into public.platform_delivery_events(assignment_id,event_type,details)
   values(v_assignment.id,'offer_expired',jsonb_build_object('courier_user_id',v_assignment.courier_user_id));
  end if;
  update public.platform_delivery_assignments set status='declined',responded_at=now(),updated_at=now() where id=v_assignment.id;
 end if;
 select p.user_id into v_next
 from public.platform_courier_profiles p
 join public.platform_courier_presence pr on pr.user_id=p.user_id
 where p.approval_status='approved' and cardinality(coalesce(p.service_areas,'{}'::text[]))>0
  and pr.is_available=true and pr.location_permission='granted'
  and pr.last_seen_at>now()-interval '3 minutes'
  and pr.current_latitude is not null and pr.current_longitude is not null
  and public.is_platform_courier_scheduled_now(p.user_id)
  and not exists(select 1 from public.platform_courier_leave_requests l where l.courier_user_id=p.user_id and l.status='approved' and l.starts_at<=now() and l.ends_at>now())
  and not exists(select 1 from public.memberships m join public.organizations o on o.id=m.organization_id where m.user_id=p.user_id and m.member_role='staff' and o.account_type='delivery_company')
  and exists(select 1 from unnest(p.service_areas) area where
   private.normalize_maaref_city(area)=private.normalize_maaref_city(v_req.city)
   or private.normalize_maaref_city(area) like '%'||private.normalize_maaref_city(v_req.city)||'%'
   or private.normalize_maaref_city(v_req.city) like '%'||private.normalize_maaref_city(area)||'%')
  and (
   not exists(select 1 from public.courier_zone_group_members zm join public.courier_zone_groups zg on zg.id=zm.group_id and zg.is_active where zm.user_id=p.user_id and zg.courier_source='platform')
   or exists(select 1 from public.courier_zone_group_members zm join public.courier_zone_groups zg on zg.id=zm.group_id and zg.is_active join public.courier_operating_zones zz on zz.group_id=zg.id and zz.is_active where zm.user_id=p.user_id and zg.courier_source='platform' and private.point_in_courier_polygon(v_pick_lat,v_pick_lng,zz.polygon_coordinates))
  )
  and not exists(select 1 from public.platform_delivery_dispatch_attempts x where x.delivery_request_id=v_req.id and x.courier_user_id=p.user_id)
  and not exists(select 1 from public.platform_delivery_assignments pending where pending.courier_user_id=p.user_id and pending.status='offered')
  and (select count(*) from public.platform_delivery_assignments a where a.courier_user_id=p.user_id and a.status in ('offered','accepted','heading_to_pickup','picked_up','heading_to_customer'))<2
 order by sqrt(power((pr.current_latitude-v_pick_lat)*111.0,2)+power((pr.current_longitude-v_pick_lng)*111.0*cos(radians(v_pick_lat)),2)),pr.last_seen_at desc
 limit 1 for update of p skip locked;
 if v_next is null then
  if v_assignment.id is not null and v_assignment.status in ('declined','failed') then update public.service_requests set status='open',updated_at=now() where id=v_req.id and status='in_progress'; end if;
  return jsonb_build_object('state','no_available_courier');
 end if;
 if v_assignment.id is null then
  insert into public.platform_delivery_assignments(delivery_request_id,courier_user_id,status,offered_at,updated_at)
  values(v_req.id,v_next,'offered',now(),now()) returning * into v_assignment;
 else
  update public.platform_delivery_assignments set courier_user_id=v_next,status='offered',offered_at=now(),responded_at=null,picked_up_at=null,delivered_at=null,updated_at=now()
  where id=v_assignment.id returning * into v_assignment;
 end if;
 select coalesce(max(attempt_number),0)+1 into v_attempt_no from public.platform_delivery_dispatch_attempts where delivery_request_id=v_req.id;
 insert into public.platform_delivery_dispatch_attempts(delivery_request_id,assignment_id,courier_user_id,attempt_number)
 values(v_req.id,v_assignment.id,v_next,v_attempt_no);
 insert into public.platform_delivery_events(assignment_id,event_type,details)
 values(v_assignment.id,'offered',jsonb_build_object('courier_user_id',v_next,'attempt_number',v_attempt_no,'response_seconds',45));
 perform private.queue_maaref_notification(v_next,'restaurant-food-courier-offer:'||v_assignment.id::text||':'||v_attempt_no::text,
  'delivery','طلب مطعم جاهز للاستلام',left(coalesce(v_req.title,'طلب توصيل')||' · أمامك 45 ثانية لقبول المهمة أو الاعتذار. افتح بوابة المندوب الآن.',220),
  'courier.html',jsonb_build_object('assignment_id',v_assignment.id,'request_id',v_req.id,'attempt_number',v_attempt_no,'response_seconds',45));
 update public.restaurant_external_delivery_dispatch set status='cancelled',responded_at=now(),response_notes='تم تحويل المهمة إلى مندوب معارف حر متاح.' where delivery_request_id=v_req.id and status='pending';
 return jsonb_build_object('state','offered','assignment_id',v_assignment.id,'courier_user_id',v_next,'attempt_number',v_attempt_no,'response_seconds',45);
end;
$$;

create or replace function public.admin_dispatch_restaurant_food_courier(p_food_order_request_id uuid)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_delivery_id uuid; v_result jsonb;
begin
 if auth.uid() is null or not public.admin_check_platform_permission('delivery.manage') then
  raise exception 'Delivery manage permission required' using errcode='42501';
 end if;
 select d.id into v_delivery_id from public.service_requests d
 join public.service_requests f on f.id=d.parent_request_id and f.request_type='food_order'
 join public.restaurant_order_operations op on op.request_id=f.id and op.status='ready'
 where f.id=p_food_order_request_id and d.request_type='delivery' and d.status in ('open','in_progress')
 order by d.created_at desc limit 1;
 if v_delivery_id is null then return jsonb_build_object('state','delivery_task_missing','message','لا توجد مهمة توصيل مفتوحة. تأكد من حفظ نقطة استلام المطعم وإنشاء المهمة من بوابة المطعم.'); end if;
 v_result:=private.dispatch_ready_restaurant_food_order(v_delivery_id);
 insert into public.platform_admin_audit_log(actor_user_id,action,entity_type,entity_id,details)
 values(auth.uid(),'restaurant.delivery.manual_dispatch_attempt','service_request',v_delivery_id,jsonb_build_object('food_order_request_id',p_food_order_request_id,'result',v_result,'source','admin_dashboard'));
 return v_result||jsonb_build_object('delivery_request_id',v_delivery_id);
end;
$$;
