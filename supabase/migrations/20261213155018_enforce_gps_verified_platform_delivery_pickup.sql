create or replace function public.confirm_platform_delivery_pickup_location(
  p_assignment_id uuid,
  p_latitude double precision,
  p_longitude double precision,
  p_accuracy_m double precision
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_assignment public.platform_delivery_assignments%rowtype;
  v_pickup_lat double precision;
  v_pickup_lng double precision;
  v_pickup_address text;
  v_distance_m double precision;
begin
  if (select auth.uid()) is null then raise exception 'يجب تسجيل الدخول' using errcode='42501'; end if;
  if p_latitude is null or p_longitude is null
     or p_latitude not between -90 and 90 or p_longitude not between -180 and 180 then
    raise exception 'موقع GPS غير صالح';
  end if;
  if p_accuracy_m is null or p_accuracy_m < 0 or p_accuracy_m > 100 then
    raise exception 'دقة GPS ضعيفة؛ أعد تحديد موقعك بدقة 100 متر أو أفضل';
  end if;

  select * into v_assignment
  from public.platform_delivery_assignments
  where id=p_assignment_id for update;

  if v_assignment.id is null or v_assignment.courier_user_id is distinct from (select auth.uid()) then
    raise exception 'هذه المهمة غير مسندة إليك' using errcode='42501';
  end if;
  if v_assignment.status <> 'heading_to_pickup' then
    raise exception 'تأكيد الاستلام متاح فقط أثناء التوجه لنقطة الاستلام';
  end if;

  select d.pickup_latitude,d.pickup_longitude,d.pickup_address
    into v_pickup_lat,v_pickup_lng,v_pickup_address
  from public.delivery_route_details d
  where d.delivery_request_id=v_assignment.delivery_request_id;

  if v_pickup_lat is null or v_pickup_lng is null then
    select p.pickup_latitude,p.pickup_longitude,p.pickup_address
      into v_pickup_lat,v_pickup_lng,v_pickup_address
    from public.delivery_request_pickup_locations p
    where p.delivery_request_id=v_assignment.delivery_request_id;
  end if;
  if v_pickup_lat is null or v_pickup_lng is null then
    raise exception 'موقع الاستلام غير مسجل؛ لا يمكن تأكيد استلام الطلب';
  end if;

  v_distance_m := 2 * 6371000 * asin(sqrt(least(1,greatest(0,
    power(sin(radians(p_latitude-v_pickup_lat)/2),2)
    + cos(radians(v_pickup_lat))*cos(radians(p_latitude))
      * power(sin(radians(p_longitude-v_pickup_lng)/2),2)
  ))));
  if v_distance_m > 150 then
    raise exception 'أنت خارج نطاق نقطة الاستلام. المسافة التقريبية % متر؛ يجب الاقتراب إلى 150 متر أو أقل',
      round(v_distance_m)::integer;
  end if;

  update public.platform_delivery_assignments
  set status='picked_up',picked_up_at=now(),updated_at=now()
  where id=p_assignment_id;

  insert into public.platform_delivery_events(assignment_id,actor_user_id,event_type,details)
  values(
    p_assignment_id,(select auth.uid()),'picked_up',
    jsonb_build_object(
      'pickup_verified_by_gps',true,
      'courier_latitude',p_latitude,'courier_longitude',p_longitude,
      'gps_accuracy_m',p_accuracy_m,'pickup_latitude',v_pickup_lat,
      'pickup_longitude',v_pickup_lng,
      'distance_to_pickup_m',round(v_distance_m)::integer,
      'pickup_address',v_pickup_address,'verified_at',now()
    )
  );

  return jsonb_build_object('status','picked_up',
    'distance_to_pickup_m',round(v_distance_m)::integer,'pickup_verified',true);
end;
$function$;
revoke all on function public.confirm_platform_delivery_pickup_location(uuid,double precision,double precision,double precision) from public,anon;
grant execute on function public.confirm_platform_delivery_pickup_location(uuid,double precision,double precision,double precision) to authenticated;

create or replace function public.update_platform_delivery_status(
  p_assignment_id uuid,p_next_status text
)
returns jsonb
language plpgsql
security definer
set search_path to 'public','auth','private','pg_temp'
as $function$
declare
 v_user uuid:=auth.uid();
 v_a public.platform_delivery_assignments%rowtype;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 select * into v_a from public.platform_delivery_assignments
 where id=p_assignment_id for update;
 if v_a.id is null or v_a.courier_user_id<>v_user then
  raise exception 'هذه المهمة ليست مسندة إليك' using errcode='42501';
 end if;
 if p_next_status='picked_up' then
  raise exception 'يجب تأكيد الاستلام من نقطة الالتقاط عبر GPS';
 end if;
 if p_next_status='delivered' and not exists(
  select 1 from public.delivery_handoff_proofs p
  where p.assignment_source='platform' and p.assignment_id=p_assignment_id
 ) then
  raise exception 'يجب تأكيد التسليم برمز العميل وتسجيل إثبات التسليم أولًا';
 end if;
 if not (
  (v_a.status='accepted' and p_next_status='heading_to_pickup')
  or (v_a.status='heading_to_pickup' and p_next_status='failed')
  or (v_a.status='picked_up' and p_next_status='heading_to_customer')
  or (v_a.status='heading_to_customer' and p_next_status='delivered')
  or (v_a.status in ('accepted','heading_to_pickup','picked_up','heading_to_customer') and p_next_status='failed')
 ) then raise exception 'تسلسل حالة المهمة غير صحيح'; end if;

 update public.platform_delivery_assignments
 set status=p_next_status,
     delivered_at=case when p_next_status='delivered' then now() else delivered_at end,
     updated_at=now()
 where id=v_a.id;

 insert into public.platform_delivery_events(assignment_id,actor_user_id,event_type)
 values(v_a.id,v_user,p_next_status);

 if p_next_status='delivered' then
  update public.service_requests set status='completed',updated_at=now()
  where id=v_a.delivery_request_id and status in ('open','in_progress');
  perform private.queue_maaref_notification(
   (select created_by from public.service_requests where id=v_a.delivery_request_id),
   'platform-delivery-complete:'||v_a.delivery_request_id::text,
   'delivery','تم تسليم طلب التوصيل',
   'تم تأكيد تسليم طلبك بواسطة مندوب معارف.','customer.html',
   jsonb_build_object('request_id',v_a.delivery_request_id,'assignment_id',v_a.id)
  );
 elsif p_next_status='failed' then
  update public.service_requests set status='open',updated_at=now()
  where id=v_a.delivery_request_id and status='in_progress';
  perform public.dispatch_next_platform_courier(v_a.delivery_request_id);
 end if;

 return jsonb_build_object('state',p_next_status);
end;
$function$;
revoke all on function public.update_platform_delivery_status(uuid,text) from public,anon;
grant execute on function public.update_platform_delivery_status(uuid,text) to authenticated;