create or replace function private.enforce_handoff_proof_customer_geofence()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_parent_request uuid;
  v_customer_lat double precision;
  v_customer_lng double precision;
  v_distance_m double precision;
begin
  select coalesce(r.parent_request_id,r.id)
    into v_parent_request
  from public.service_requests r
  where r.id=new.delivery_request_id
    and r.request_type='delivery';

  if v_parent_request is null then
    raise exception 'طلب التوصيل غير موجود';
  end if;

  select h.dropoff_latitude,h.dropoff_longitude
    into v_customer_lat,v_customer_lng
  from public.delivery_handoff_details h
  where h.request_id=v_parent_request;

  if v_customer_lat is null or v_customer_lng is null then
    select d.dropoff_latitude,d.dropoff_longitude
      into v_customer_lat,v_customer_lng
    from public.delivery_route_details d
    where d.delivery_request_id=new.delivery_request_id;
  end if;

  if v_customer_lat is null or v_customer_lng is null then
    raise exception 'موقع العميل غير محفوظ؛ لا يمكن تأكيد التسليم';
  end if;

  if new.latitude is null or new.longitude is null
     or new.latitude not between -90 and 90
     or new.longitude not between -180 and 180 then
    raise exception 'إحداثيات التسليم غير صالحة';
  end if;

  v_distance_m := 2 * 6371000 * asin(sqrt(least(1,greatest(0,
    power(sin(radians(new.latitude-v_customer_lat)/2),2)
    + cos(radians(v_customer_lat))*cos(radians(new.latitude))
      * power(sin(radians(new.longitude-v_customer_lng)/2),2)
  ))));

  if v_distance_m > 150 then
    raise exception 'المندوب بعيد عن موقع العميل بحوالي % متر؛ يجب الاقتراب إلى 150 متر أو أقل',
      round(v_distance_m)::integer;
  end if;

  return new;
end;
$function$;

drop trigger if exists delivery_handoff_customer_geofence on public.delivery_handoff_proofs;
create trigger delivery_handoff_customer_geofence
before insert on public.delivery_handoff_proofs
for each row execute function private.enforce_handoff_proof_customer_geofence();