
create table if not exists public.platform_courier_response_metrics (
 user_id uuid primary key references auth.users(id) on delete cascade,
 response_score numeric(5,2) not null default 100 check(response_score between 0 and 100),
 missed_offers integer not null default 0 check(missed_offers>=0),
 late_seconds_total bigint not null default 0 check(late_seconds_total>=0),
 updated_at timestamptz not null default now()
);
alter table public.platform_courier_response_metrics enable row level security;
revoke all on public.platform_courier_response_metrics from public, anon, authenticated;

create or replace function public.get_platform_courier_response_score()
returns jsonb language plpgsql stable security definer set search_path=''
as $function$
declare v_user uuid:=(select auth.uid()); v_row public.platform_courier_response_metrics%rowtype;
begin
 if v_user is null or not exists(select 1 from public.platform_courier_profiles p where p.user_id=v_user) then
  raise exception 'Platform courier account required' using errcode='42501';
 end if;
 select * into v_row from public.platform_courier_response_metrics where user_id=v_user;
 return jsonb_build_object('response_score',coalesce(v_row.response_score,100),
  'missed_offers',coalesce(v_row.missed_offers,0),
  'late_seconds_total',coalesce(v_row.late_seconds_total,0),
  'updated_at',v_row.updated_at);
end;
$function$;
revoke all on function public.get_platform_courier_response_score() from public, anon;
grant execute on function public.get_platform_courier_response_score() to authenticated;

CREATE OR REPLACE FUNCTION private.dispatch_ready_restaurant_food_order(p_delivery_request_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
 v_elapsed_seconds numeric:=0;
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
  or v_pick_lat not between -90 and 90 or v_pick_lng not between -180 and 180
  or (v_pick_lat=0 and v_pick_lng=0)
  or not exists(select 1 from public.delivery_route_details rd
    where rd.delivery_request_id=v_req.id
      and rd.dropoff_latitude is not null and rd.dropoff_longitude is not null
      and rd.dropoff_latitude between -90 and 90 and rd.dropoff_longitude between -180 and 180
      and not (rd.dropoff_latitude=0 and rd.dropoff_longitude=0)) then
  return jsonb_build_object('state','route_missing');
 end if;
 if exists(select 1 from public.delivery_courier_assignments a where a.delivery_request_id=v_req.id and a.status in ('offered','accepted','heading_to_pickup','picked_up','heading_to_customer','delivered')) then
  return jsonb_build_object('state','company_assignment_active');
 end if;
 -- Free Maaref couriers always receive the first offer. Company partners are released only
 -- when no eligible free courier remains after sequential offers.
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
   v_elapsed_seconds:=greatest(0,extract(epoch from(now()-v_attempt.offered_at)));
   update public.platform_delivery_dispatch_attempts set outcome='no_response',responded_at=now() where id=v_attempt.id;
   insert into public.platform_courier_response_metrics(user_id,response_score,missed_offers,late_seconds_total)
   values(v_assignment.courier_user_id,greatest(0,100-(v_elapsed_seconds*0.10)),1,ceil(v_elapsed_seconds)::bigint)
   on conflict(user_id) do update set
    response_score=greatest(0,public.platform_courier_response_metrics.response_score-(v_elapsed_seconds*0.10)),
    missed_offers=public.platform_courier_response_metrics.missed_offers+1,
    late_seconds_total=public.platform_courier_response_metrics.late_seconds_total+ceil(v_elapsed_seconds)::bigint,
    updated_at=now();
   insert into public.platform_delivery_events(assignment_id,event_type,details)
   values(v_assignment.id,'offer_expired',jsonb_build_object('courier_user_id',v_assignment.courier_user_id,'elapsed_seconds',ceil(v_elapsed_seconds),'response_score_penalty',round(v_elapsed_seconds*0.10,2)));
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
  if v_assignment.id is not null and v_assignment.status in ('declined','failed') then
   update public.service_requests set status='open',updated_at=now() where id=v_req.id and status='in_progress';
  end if;
  update public.restaurant_external_delivery_dispatch
   set status='pending',responded_at=null,
       response_notes='تعذر العثور على مندوب حر متاح بعد تجربة المندوبين؛ عاد الطلب لطابور شركات التوصيل.',
       updated_at=now()
   where delivery_request_id=v_req.id and status='cancelled'
    and response_notes='تم تحويل المهمة إلى مندوب معارف حر متاح.';
  return jsonb_build_object('state','no_available_courier','company_fallback_released',true);
 end if;
 if v_assignment.id is null then
  insert into public.platform_delivery_assignments(delivery_request_id,courier_user_id,status,offered_at,updated_at)
  values(v_req.id,v_next,'offered',now(),now()) returning * into v_assignment;
 else
  update public.platform_delivery_assignments set courier_user_id=v_next,status='offered',offered_at=now(),responded_at=null,picked_up_at=null,delivered_at=null,updated_at=now()
  where id=v_assignment.id returning * into v_assignment;
 end if;
 select coalesce(max(attempt_number),0)+1 into v_attempt_no from public.platform_delivery_dispatch_attempts where delivery_request_id=v_req.id;
 insert into public.platform_delivery_dispatch_attempts(delivery_request_id,assignment_id,courier_user_id,attempt_number,offered_at,expires_at,outcome)
 values(v_req.id,v_assignment.id,v_next,v_attempt_no,now(),now()+interval '45 seconds','offered');
 insert into public.platform_delivery_events(assignment_id,event_type,details)
 values(v_assignment.id,'offered',jsonb_build_object('courier_user_id',v_next,'attempt_number',v_attempt_no,'response_seconds',45));
 perform private.queue_maaref_notification(v_next,'restaurant-food-courier-offer:'||v_assignment.id::text||':'||v_attempt_no::text,
  'delivery','طلب مطعم جاهز للاستلام',left(coalesce(v_req.title,'طلب توصيل')||' · أمامك 45 ثانية لقبول المهمة أو الاعتذار. افتح بوابة المندوب الآن.',220),
  'courier.html',jsonb_build_object('assignment_id',v_assignment.id,'request_id',v_req.id,'attempt_number',v_attempt_no,'response_seconds',45));
 update public.restaurant_external_delivery_dispatch set status='cancelled',responded_at=now(),response_notes='تم تحويل المهمة إلى مندوب معارف حر متاح.' where delivery_request_id=v_req.id and status='pending';
 return jsonb_build_object('state','offered','assignment_id',v_assignment.id,'courier_user_id',v_next,'attempt_number',v_attempt_no,'response_seconds',45);
end;
$function$;
CREATE OR REPLACE FUNCTION public.respond_to_platform_delivery_offer(p_assignment_id uuid, p_decision text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_user uuid := (select auth.uid()); v_a public.platform_delivery_assignments%rowtype; v_d public.platform_delivery_dispatch_attempts%rowtype; v_elapsed_seconds numeric:=0; v_next_dispatch jsonb;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if p_decision not in ('accepted','declined') then raise exception 'Invalid decision'; end if;
 select * into v_a from public.platform_delivery_assignments where id=p_assignment_id for update;
 if v_a.id is null or v_a.courier_user_id<>v_user then raise exception 'هذه المهمة ليست مسندة إليك' using errcode='42501'; end if;
 if v_a.status<>'offered' then return jsonb_build_object('state',v_a.status); end if;
 select * into v_d from public.platform_delivery_dispatch_attempts where assignment_id=v_a.id and courier_user_id=v_user and outcome='offered' order by attempt_number desc limit 1 for update;
 if v_d.id is null or v_d.expires_at<=now() then
  if v_d.id is not null then
   v_elapsed_seconds:=greatest(0,extract(epoch from(now()-v_d.offered_at)));
   update public.platform_delivery_dispatch_attempts set outcome='no_response',responded_at=now() where id=v_d.id;
   insert into public.platform_courier_response_metrics(user_id,response_score,missed_offers,late_seconds_total)
   values(v_user,greatest(0,100-(v_elapsed_seconds*0.10)),1,ceil(v_elapsed_seconds)::bigint)
   on conflict(user_id) do update set
    response_score=greatest(0,public.platform_courier_response_metrics.response_score-(v_elapsed_seconds*0.10)),
    missed_offers=public.platform_courier_response_metrics.missed_offers+1,
    late_seconds_total=public.platform_courier_response_metrics.late_seconds_total+ceil(v_elapsed_seconds)::bigint,
    updated_at=now();
  end if;
  update public.platform_delivery_assignments set status='declined',responded_at=now(),updated_at=now() where id=v_a.id;
  insert into public.platform_delivery_events(assignment_id,actor_user_id,event_type,details)
  values(v_a.id,v_user,'offer_expired',jsonb_build_object('response_seconds',45,'elapsed_seconds',ceil(v_elapsed_seconds),'response_score_penalty',round(v_elapsed_seconds*0.10,2)));
  if exists(select 1 from public.service_requests d join public.service_requests p on p.id=d.parent_request_id and p.request_type='food_order' where d.id=v_a.delivery_request_id) then
   v_next_dispatch:=private.dispatch_ready_restaurant_food_order(v_a.delivery_request_id);
  else
   v_next_dispatch:=public.dispatch_next_platform_courier(v_a.delivery_request_id);
  end if;
  return jsonb_build_object('state','expired','next_dispatch',v_next_dispatch);
 end if;
 update public.platform_delivery_dispatch_attempts set outcome=case when p_decision='accepted' then 'accepted' else 'rejected' end,responded_at=now() where id=v_d.id;
 update public.platform_delivery_assignments set status=p_decision,responded_at=now(),updated_at=now() where id=v_a.id;
 insert into public.platform_delivery_events(assignment_id,actor_user_id,event_type,details) values(v_a.id,v_user,p_decision,jsonb_build_object('attempt_number',v_d.attempt_number));
 if p_decision='accepted' then
  update public.service_requests set status='in_progress',updated_at=now() where id=v_a.delivery_request_id and status='open';
  perform private.queue_maaref_notification((select created_by from public.service_requests where id=v_a.delivery_request_id),
   'platform-delivery-accepted:'||v_a.delivery_request_id::text,'delivery','تم تأكيد مندوب طلبك',
   'قبل مندوب معارف الحر تنفيذ طلب التوصيل وسيبدأ متابعة الاستلام.','customer.html',
   jsonb_build_object('request_id',v_a.delivery_request_id,'assignment_id',v_a.id));
 else
  if exists(select 1 from public.service_requests d join public.service_requests p on p.id=d.parent_request_id and p.request_type='food_order' where d.id=v_a.delivery_request_id) then
   v_next_dispatch:=private.dispatch_ready_restaurant_food_order(v_a.delivery_request_id);
  else
   v_next_dispatch:=public.dispatch_next_platform_courier(v_a.delivery_request_id);
  end if;
 end if;
 return jsonb_build_object('state',p_decision,'next_dispatch',v_next_dispatch);
end;
$function$;
