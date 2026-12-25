create or replace function public.confirm_delivery_pickup_location(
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
  v_assignment public.delivery_courier_assignments%rowtype;
  v_pickup_lat double precision;
  v_pickup_lng double precision;
  v_pickup_address text;
  v_distance_m double precision;
begin
  if (select auth.uid()) is null then
    raise exception 'يجب تسجيل الدخول' using errcode='42501';
  end if;

  if p_latitude is null or p_longitude is null
     or p_latitude not between -90 and 90
     or p_longitude not between -180 and 180 then
    raise exception 'موقع GPS غير صالح';
  end if;

  if p_accuracy_m is null or p_accuracy_m < 0 or p_accuracy_m > 100 then
    raise exception 'دقة GPS ضعيفة؛ أعد تحديد موقعك بدقة 100 متر أو أفضل';
  end if;

  select * into v_assignment
  from public.delivery_courier_assignments
  where id=p_assignment_id
  for update;

  if v_assignment.id is null
     or v_assignment.courier_user_id is distinct from (select auth.uid()) then
    raise exception 'هذه المهمة غير مسندة إليك' using errcode='42501';
  end if;

  if v_assignment.status <> 'heading_to_pickup' then
    raise exception 'تأكيد الاستلام متاح فقط أثناء التوجه لنقطة الاستلام';
  end if;

  -- Restaurant/merchant pickup location takes priority for restaurant-linked deliveries.
  select p.pickup_latitude,p.pickup_longitude,p.pickup_address
    into v_pickup_lat,v_pickup_lng,v_pickup_address
  from public.delivery_request_pickup_locations p
  where p.delivery_request_id=v_assignment.delivery_request_id;

  -- Direct customer-requested delivery uses the pickup point entered by the requester.
  if v_pickup_lat is null or v_pickup_lng is null then
    select d.pickup_latitude,d.pickup_longitude,d.pickup_address
      into v_pickup_lat,v_pickup_lng,v_pickup_address
    from public.delivery_route_details d
    where d.delivery_request_id=v_assignment.delivery_request_id;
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

  update public.delivery_courier_assignments
  set status='picked_up',picked_up_at=now(),updated_at=now()
  where id=p_assignment_id;

  insert into public.delivery_assignment_events(
    assignment_id,actor_user_id,event_type,event_details
  ) values (
    p_assignment_id,(select auth.uid()),'picked_up',
    jsonb_build_object(
      'pickup_verified_by_gps',true,
      'courier_latitude',p_latitude,
      'courier_longitude',p_longitude,
      'gps_accuracy_m',p_accuracy_m,
      'pickup_latitude',v_pickup_lat,
      'pickup_longitude',v_pickup_lng,
      'distance_to_pickup_m',round(v_distance_m)::integer,
      'pickup_address',v_pickup_address,
      'verified_at',now()
    )
  );

  return jsonb_build_object(
    'status','picked_up',
    'distance_to_pickup_m',round(v_distance_m)::integer,
    'pickup_verified',true
  );
end;
$function$;

revoke all on function public.confirm_delivery_pickup_location(uuid,double precision,double precision,double precision) from public,anon;
grant execute on function public.confirm_delivery_pickup_location(uuid,double precision,double precision,double precision) to authenticated;

create or replace function public.update_delivery_assignment_status(
  p_assignment_id uuid,
  p_new_status text
)
returns void
language plpgsql
security definer
set search_path to 'public','auth','pg_temp'
as $function$
declare
  v_status text;
  v_courier uuid;
begin
  if (select auth.uid()) is null then
    raise exception 'Sign in is required' using errcode='42501';
  end if;

  if p_new_status not in ('heading_to_pickup','picked_up','heading_to_customer','delivered','failed') then
    raise exception 'Invalid delivery status';
  end if;

  select status,courier_user_id into v_status,v_courier
  from public.delivery_courier_assignments
  where id=p_assignment_id
  for update;

  if v_courier is distinct from (select auth.uid()) then
    raise exception 'Only the assigned courier can update this delivery' using errcode='42501';
  end if;

  if p_new_status='picked_up' then
    raise exception 'يجب تأكيد الاستلام من موقع المطعم أو نقطة الاستلام عبر GPS';
  end if;

  if p_new_status='delivered'
     and not exists (
       select 1 from public.delivery_handoff_proofs p
       where p.assignment_source='company'
         and p.assignment_id=p_assignment_id
     ) then
    raise exception 'يجب تأكيد التسليم برمز العميل وتسجيل إثبات التسليم أولًا';
  end if;

  if not (
    (v_status='accepted' and p_new_status in ('heading_to_pickup','failed'))
    or (v_status='heading_to_pickup' and p_new_status='failed')
    or (v_status='picked_up' and p_new_status in ('heading_to_customer','failed'))
    or (v_status='heading_to_customer' and p_new_status in ('delivered','failed'))
  ) then
    raise exception 'Invalid delivery status transition';
  end if;

  update public.delivery_courier_assignments
  set status=p_new_status,
      delivered_at=case when p_new_status='delivered' then now() else delivered_at end,
      updated_at=now()
  where id=p_assignment_id;

  insert into public.delivery_assignment_events(assignment_id,actor_user_id,event_type)
  values(p_assignment_id,(select auth.uid()),p_new_status);
end;
$function$;

revoke all on function public.update_delivery_assignment_status(uuid,text) from public,anon;
grant execute on function public.update_delivery_assignment_status(uuid,text) to authenticated;