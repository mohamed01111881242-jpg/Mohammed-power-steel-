
create or replace function public.register_platform_courier(
  p_display_name text,p_phone text,p_vehicle_type text,p_service_areas text[]
) returns jsonb language plpgsql security definer set search_path=''
as $fn$
declare v_user uuid := (select auth.uid()); v_status text;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if length(trim(coalesce(p_display_name,'')))<3 then raise exception 'الاسم بالكامل مطلوب'; end if;
 if length(trim(coalesce(p_phone,'')))<7 then raise exception 'رقم هاتف صحيح مطلوب'; end if;
 if exists(select 1 from public.memberships m join public.organizations o on o.id=m.organization_id
   where m.user_id=v_user and m.member_role='staff' and o.account_type='delivery_company') then
  raise exception 'هذا الحساب مرتبط حاليًا بشركة توصيل. استخدم حسابًا غير مرتبط أو أنهِ عضويتك بالشركة أولًا.';
 end if;
 insert into public.platform_courier_profiles(user_id,display_name,phone,vehicle_type,service_areas)
 values(v_user,trim(p_display_name),trim(p_phone),coalesce(trim(p_vehicle_type),''),coalesce(p_service_areas,'{}'))
 on conflict(user_id) do update set
  display_name=excluded.display_name,phone=excluded.phone,vehicle_type=excluded.vehicle_type,
  service_areas=excluded.service_areas,updated_at=now()
 where public.platform_courier_profiles.approval_status in ('pending','rejected');
 select approval_status into v_status from public.platform_courier_profiles where user_id=v_user;
 return jsonb_build_object('status',v_status,'message',case when v_status='approved' then 'حسابك معتمد بالفعل' else 'تم استلام طلب تسجيلك كمندوب حر للمراجعة' end);
end;
$fn$;

create or replace function public.dispatch_next_platform_courier(p_delivery_request_id uuid)
returns jsonb language plpgsql security definer set search_path=''
as $fn$
declare
 v_req public.service_requests%rowtype; v_assignment public.platform_delivery_assignments%rowtype;
 v_current_attempt public.platform_delivery_dispatch_attempts%rowtype;
 v_next uuid; v_next_no integer; v_pick_lat double precision; v_pick_lng double precision;
begin
 select * into v_req from public.service_requests where id=p_delivery_request_id for update;
 if v_req.id is null or v_req.request_type<>'delivery' or v_req.status not in ('open','in_progress') then
  return jsonb_build_object('state','not_eligible');
 end if;
 if exists(select 1 from public.delivery_request_pickup_locations x where x.delivery_request_id=v_req.id)
    or exists(select 1 from public.restaurant_external_delivery_dispatch x where x.delivery_request_id=v_req.id) then
  return jsonb_build_object('state','restaurant_lane');
 end if;
 if exists(select 1 from public.delivery_courier_assignments a where a.delivery_request_id=v_req.id
   and a.status in ('offered','accepted','heading_to_pickup','picked_up','heading_to_customer','delivered')) then
  return jsonb_build_object('state','company_assignment_active');
 end if;
 if not (v_req.delivery_priority='urgent'
   or (v_req.status='open' and v_req.created_at<=now()-interval '30 minutes')
   or exists(select 1 from public.offers o where o.request_id=v_req.id and o.status='accepted'
      and coalesce(o.accepted_at,o.updated_at)<=now()-interval '30 minutes')) then
  return jsonb_build_object('state','not_due');
 end if;
 select * into v_assignment from public.platform_delivery_assignments
 where delivery_request_id=v_req.id for update;
 if v_assignment.id is not null and v_assignment.status='offered' then
  select * into v_current_attempt from public.platform_delivery_dispatch_attempts
   where assignment_id=v_assignment.id and outcome='offered'
   order by attempt_number desc limit 1 for update;
  if v_current_attempt.id is not null and v_current_attempt.expires_at>now() then
   return jsonb_build_object('state','waiting','seconds_left',ceil(extract(epoch from(v_current_attempt.expires_at-now())))::int);
  end if;
  if v_current_attempt.id is not null then
   update public.platform_delivery_dispatch_attempts set outcome='no_response',responded_at=now() where id=v_current_attempt.id;
   insert into public.platform_delivery_events(assignment_id,event_type,details)
    values(v_assignment.id,'offer_expired',jsonb_build_object('courier_user_id',v_assignment.courier_user_id));
  end if;
  update public.platform_delivery_assignments set status='declined',responded_at=now(),updated_at=now() where id=v_assignment.id;
 end if;
 select pickup_latitude,pickup_longitude into v_pick_lat,v_pick_lng
 from public.delivery_request_pickup_locations where delivery_request_id=v_req.id;
 select p.user_id into v_next
 from public.platform_courier_profiles p
 join public.platform_courier_presence pr on pr.user_id=p.user_id
 where p.approval_status='approved' and pr.is_available=true
  and pr.location_permission='granted' and pr.last_seen_at>now()-interval '3 minutes'
  and pr.current_latitude is not null and pr.current_longitude is not null
  and not exists(select 1 from public.memberships m join public.organizations o on o.id=m.organization_id
    where m.user_id=p.user_id and m.member_role='staff' and o.account_type='delivery_company')
  and (cardinality(p.service_areas)=0 or exists(
    select 1 from unnest(p.service_areas) area
    where private.normalize_maaref_city(area)=private.normalize_maaref_city(coalesce(v_req.city,pr.current_city,''))
       or private.normalize_maaref_city(area) like '%'||private.normalize_maaref_city(coalesce(v_req.city,pr.current_city,''))||'%'
       or private.normalize_maaref_city(coalesce(v_req.city,pr.current_city,'')) like '%'||private.normalize_maaref_city(area)||'%'
  ))
  and not exists(select 1 from public.platform_delivery_dispatch_attempts x
    where x.delivery_request_id=v_req.id and x.courier_user_id=p.user_id)
  and (select count(*) from public.platform_delivery_assignments a
    where a.courier_user_id=p.user_id and a.status in ('accepted','heading_to_pickup','picked_up','heading_to_customer'))<2
 order by
  case when v_pick_lat is not null then
   (pr.current_latitude-v_pick_lat)^2 + power((pr.current_longitude-v_pick_lng)*cos(radians(v_pick_lat)),2)
   else 999999 end,
  (select count(*) from public.platform_delivery_assignments a where a.courier_user_id=p.user_id
    and a.status in ('accepted','heading_to_pickup','picked_up','heading_to_customer')),
  pr.last_seen_at desc
 limit 1;
 if v_next is null then return jsonb_build_object('state','no_available_courier'); end if;
 if v_assignment.id is null then
  insert into public.platform_delivery_assignments(delivery_request_id,courier_user_id,status,offered_at,updated_at)
  values(v_req.id,v_next,'offered',now(),now()) returning * into v_assignment;
 else
  update public.platform_delivery_assignments set courier_user_id=v_next,status='offered',
   offered_at=now(),responded_at=null,picked_up_at=null,delivered_at=null,updated_at=now()
  where id=v_assignment.id returning * into v_assignment;
 end if;
 select coalesce(max(attempt_number),0)+1 into v_next_no
 from public.platform_delivery_dispatch_attempts where delivery_request_id=v_req.id;
 insert into public.platform_delivery_dispatch_attempts(delivery_request_id,assignment_id,courier_user_id,attempt_number)
 values(v_req.id,v_assignment.id,v_next,v_next_no);
 insert into public.platform_delivery_events(assignment_id,event_type,details)
 values(v_assignment.id,'offered',jsonb_build_object('courier_user_id',v_next,'attempt_number',v_next_no,'response_seconds',45));
 perform private.queue_maaref_notification(v_next,
  'platform-courier-offer:'||v_assignment.id::text||':'||v_next_no::text,
  'delivery','مهمة توصيل جديدة من معارف',
  left(coalesce(v_req.title,'طلب توصيل')||' · أمامك 45 ثانية للقبول أو الاعتذار. افتح بوابة المندوب الآن.',220),
  'courier.html',jsonb_build_object('assignment_id',v_assignment.id,'request_id',v_req.id,'attempt_number',v_next_no,'response_seconds',45));
 return jsonb_build_object('state','offered','assignment_id',v_assignment.id,'courier_user_id',v_next,'attempt_number',v_next_no,'response_seconds',45);
end;
$fn$;
