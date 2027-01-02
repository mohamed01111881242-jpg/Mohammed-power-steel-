-- Make pgcrypto's random-byte helper resolvable by the legacy membership-code
-- trigger in this disposable database. Supabase may install pgcrypto in the
-- extensions schema while that trigger calls gen_random_bytes() unqualified.
CREATE EXTENSION IF NOT EXISTS pgcrypto WITH SCHEMA public;
DO $pgcrypto_compat$
BEGIN
  IF to_regprocedure('public.gen_random_bytes(integer)') IS NULL
     AND to_regprocedure('extensions.gen_random_bytes(integer)') IS NOT NULL THEN
    EXECUTE $ddl$
      CREATE FUNCTION public.gen_random_bytes(integer)
      RETURNS bytea
      LANGUAGE sql VOLATILE STRICT
      SET search_path = ''
      AS 'SELECT extensions.gen_random_bytes($1)'
    $ddl$;
  END IF;
END
$pgcrypto_compat$;

-- Disposable-only fixture for the real restaurant delivery response RPC.
-- The caller must use the local Supabase PostgreSQL database, never production.
\set ON_ERROR_STOP on

INSERT INTO auth.users(id)
VALUES
 ('91000000-0000-4000-8000-000000000001'),
 ('91000000-0000-4000-8000-000000000002')
ON CONFLICT (id) DO NOTHING;

-- Organization creation hooks derive created_by from auth.uid(); establish
-- the fixture owner context before inserting the disposable organizations.
SELECT set_config('request.jwt.claim.sub','91000000-0000-4000-8000-000000000001',false);

INSERT INTO public.organizations(id,name,account_type,created_by,is_listed,city)
VALUES
 ('92000000-0000-4000-8000-000000000001','Concurrency Fixture Restaurant','restaurant','91000000-0000-4000-8000-000000000001',true,'القاهرة'),
 ('92000000-0000-4000-8000-000000000002','Concurrency Fixture Delivery A','delivery_company','91000000-0000-4000-8000-000000000001',true,'القاهرة'),
 ('92000000-0000-4000-8000-000000000003','Concurrency Fixture Delivery B','delivery_company','91000000-0000-4000-8000-000000000002',true,'القاهرة')
ON CONFLICT (id) DO NOTHING;

-- Fixture setup runs as the local postgres owner. Clear the end-user JWT so
-- the subscription quota trigger treats these seed memberships as trusted setup;
-- the concurrent RPC sessions below establish each real company user's JWT.
SELECT set_config('request.jwt.claim.sub','',false);

INSERT INTO public.memberships(organization_id,user_id,member_role)
VALUES
 ('92000000-0000-4000-8000-000000000001','91000000-0000-4000-8000-000000000001','owner'),
 ('92000000-0000-4000-8000-000000000002','91000000-0000-4000-8000-000000000001','manager'),
 ('92000000-0000-4000-8000-000000000003','91000000-0000-4000-8000-000000000002','manager')
ON CONFLICT DO NOTHING;

INSERT INTO public.service_requests(
 id,organization_id,created_by,request_type,title,details,city,status,is_public
)
VALUES (
 '93000000-0000-4000-8000-000000000001',
 '92000000-0000-4000-8000-000000000001',
 '91000000-0000-4000-8000-000000000001',
 'delivery','طلب توصيل خارجي: اختبار التزامن','Disposable concurrent partner response test',
 'القاهرة','open',false
)
ON CONFLICT (id) DO UPDATE
SET organization_id=excluded.organization_id,
    created_by=excluded.created_by,
    request_type=excluded.request_type,
    title=excluded.title,
    details=excluded.details,
    city=excluded.city,
    status='open',
    is_public=excluded.is_public,
    parent_request_id=NULL,
    updated_at=now();

INSERT INTO public.delivery_coverage_areas(organization_id,city,is_active)
VALUES
 ('92000000-0000-4000-8000-000000000002','القاهرة',true),
 ('92000000-0000-4000-8000-000000000003','القاهرة',true)
ON CONFLICT DO NOTHING;

INSERT INTO public.restaurant_external_delivery_dispatch(
 delivery_request_id,restaurant_organization_id,delivery_organization_id,partner_priority,status
)
VALUES
 ('93000000-0000-4000-8000-000000000001','92000000-0000-4000-8000-000000000001','92000000-0000-4000-8000-000000000002',1,'pending'),
 ('93000000-0000-4000-8000-000000000001','92000000-0000-4000-8000-000000000001','92000000-0000-4000-8000-000000000003',2,'pending')
ON CONFLICT (delivery_request_id,delivery_organization_id) DO UPDATE
SET partner_priority=excluded.partner_priority,status='pending',
    turn_started_at=NULL,response_deadline_at=NULL,
    responded_by=NULL,responded_at=NULL,response_notes=NULL,offer_id=NULL;

-- Addresses are deliberately present in the fixture so the inbox privacy gate
-- can prove that they remain hidden until the partner's three-minute turn starts.
INSERT INTO public.delivery_request_pickup_locations(
 delivery_request_id,restaurant_organization_id,pickup_address,pickup_latitude,pickup_longitude,ready_at,updated_at
) VALUES (
 '93000000-0000-4000-8000-000000000001','92000000-0000-4000-8000-000000000001',
 'عنوان استلام تجريبي',30.0444,31.2357,now(),now()
) ON CONFLICT (delivery_request_id) DO UPDATE
SET pickup_address=excluded.pickup_address,pickup_latitude=excluded.pickup_latitude,
    pickup_longitude=excluded.pickup_longitude,ready_at=excluded.ready_at,updated_at=now();

INSERT INTO public.delivery_handoff_details(
 request_id,contact_name,contact_phone,dropoff_address,dropoff_latitude,dropoff_longitude,updated_at,dropoff_city
) VALUES (
 '93000000-0000-4000-8000-000000000001','مستلم تجريبي','01000000000',
 'عنوان تسليم تجريبي',30.0500,31.2400,now(),'القاهرة'
) ON CONFLICT (request_id) DO UPDATE
SET dropoff_address=excluded.dropoff_address,dropoff_latitude=excluded.dropoff_latitude,
    dropoff_longitude=excluded.dropoff_longitude,updated_at=now(),dropoff_city=excluded.dropoff_city;

-- Clear any pre-existing active courier assignment for this disposable request.
DELETE FROM public.delivery_courier_assignments
WHERE delivery_request_id='93000000-0000-4000-8000-000000000001';
DELETE FROM public.platform_delivery_assignments
WHERE delivery_request_id='93000000-0000-4000-8000-000000000001';


-- Disposable CI baseline: exact hosted Maaref-courier-first dispatcher.
-- This fixture is loaded only by the local concurrency test, never production.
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
$function$
