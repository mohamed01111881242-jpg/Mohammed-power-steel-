begin;

-- Delivery tasks for restaurant food orders are created when the kitchen marks the
-- order ready, but dispatch is held until the customer approves a server-calculated
-- road-distance quote. This prevents an undisclosed or unapproved delivery charge.

alter table public.delivery_route_details
  add column if not exists customer_approved_quote_id uuid;

-- Rebuild the existing restaurant delivery-task function without starting dispatch.
-- Route and handoff data remain in the existing domain tables.
create or replace function private.create_restaurant_food_order_delivery_request(
 p_restaurant_organization_id uuid,
 p_food_order_request_id uuid,
 p_title text,
 p_pickup_address text,
 p_pickup_latitude double precision,
 p_pickup_longitude double precision,
 p_pickup_accuracy_m double precision,
 p_ready_at timestamp with time zone,
 p_dropoff_city text,
 p_notes text default null::text
) returns uuid
language plpgsql
security definer
set search_path = ''
as $function$
declare
 v_order public.service_requests%rowtype;
 v_handoff public.delivery_handoff_details%rowtype;
 v_delivery_request_id uuid;
 v_restaurant_city text;
 v_trip_type text;
 v_existing_status text;
begin
 if (select auth.uid()) is null
   or not private.has_org_role(p_restaurant_organization_id,array['owner','admin','manager'])
   or not exists(select 1 from public.organizations o where o.id=p_restaurant_organization_id and o.account_type='restaurant') then
  raise exception 'Restaurant manager access required' using errcode='42501';
 end if;

 select * into v_order from public.service_requests r
 where r.id=p_food_order_request_id and r.request_type='food_order'
   and r.targeted_provider_organization_id=p_restaurant_organization_id
   and r.status in ('open','in_progress') for update;

 if v_order.id is null
   or not exists(select 1 from public.restaurant_order_operations op
      where op.request_id=v_order.id and op.restaurant_organization_id=p_restaurant_organization_id and op.status='ready')
   or not exists(select 1 from public.restaurant_order_items i
      where i.request_id=v_order.id and i.restaurant_organization_id=p_restaurant_organization_id) then
  raise exception 'Ready food order for this restaurant was not found' using errcode='42501';
 end if;

 select * into v_handoff from public.delivery_handoff_details h where h.request_id=v_order.id;
 if v_handoff.request_id is null then raise exception 'Customer delivery details are not available for this order'; end if;

 select o.city into v_restaurant_city from public.organizations o where o.id=p_restaurant_organization_id;
 if nullif(trim(p_title),'') is null or nullif(trim(p_pickup_address),'') is null
  or nullif(trim(coalesce(v_handoff.dropoff_city,p_dropoff_city)),'') is null
  or nullif(trim(v_restaurant_city),'') is null
  or p_pickup_latitude is null or p_pickup_latitude not between -90 and 90
  or p_pickup_longitude is null or p_pickup_longitude not between -180 and 180
  or p_pickup_accuracy_m is null or p_pickup_accuracy_m<0 or p_pickup_accuracy_m>100
  or p_ready_at is null then
  raise exception 'Complete pickup address, accurate GPS (100m or better), ready time and customer delivery city are required';
 end if;

 select r.id,r.status into v_delivery_request_id,v_existing_status
 from public.service_requests r
 where r.request_type='delivery' and r.parent_request_id=v_order.id
 limit 1;

 v_trip_type:=case
  when private.normalize_maaref_city(v_restaurant_city)=private.normalize_maaref_city(v_handoff.dropoff_city)
   then 'in_city' else 'intercity' end;

 if v_delivery_request_id is null then
  insert into public.service_requests(organization_id,created_by,request_type,title,details,city,status,is_public,parent_request_id,delivery_fee_egp)
  values(p_restaurant_organization_id,(select auth.uid()),'delivery','طلب توصيل خارجي: '||left(trim(p_title),150),
   coalesce(nullif(trim(p_notes),''),'طلب توصيل مرتبط بطلب طعام جاهز داخل معارف.'),trim(v_restaurant_city),'open',false,v_order.id,null)
  returning id into v_delivery_request_id;
 elsif v_existing_status='cancelled' then
  update public.service_requests
  set status='open',delivery_fee_egp=null,
      title='طلب توصيل خارجي: '||left(trim(p_title),150),
      details=coalesce(nullif(trim(p_notes),''),'إعادة فتح مهمة توصيل لطلب طعام جاهز داخل معارف.'),
      city=trim(v_restaurant_city),updated_at=now()
  where id=v_delivery_request_id and status='cancelled';
 end if;

 insert into public.delivery_request_pickup_locations(delivery_request_id,restaurant_organization_id,pickup_address,pickup_latitude,pickup_longitude,pickup_gps_accuracy_m,ready_at)
 values(v_delivery_request_id,p_restaurant_organization_id,trim(p_pickup_address),p_pickup_latitude,p_pickup_longitude,p_pickup_accuracy_m,p_ready_at)
 on conflict(delivery_request_id) do update set
  restaurant_organization_id=excluded.restaurant_organization_id,
  pickup_address=excluded.pickup_address,
  pickup_latitude=excluded.pickup_latitude,
  pickup_longitude=excluded.pickup_longitude,
  pickup_gps_accuracy_m=excluded.pickup_gps_accuracy_m,
  ready_at=excluded.ready_at;

 insert into public.delivery_handoff_details(request_id,contact_name,contact_phone,dropoff_address,dropoff_latitude,dropoff_longitude,dropoff_city,updated_at)
 values(v_delivery_request_id,v_handoff.contact_name,v_handoff.contact_phone,v_handoff.dropoff_address,
  v_handoff.dropoff_latitude,v_handoff.dropoff_longitude,coalesce(v_handoff.dropoff_city,p_dropoff_city),now())
 on conflict(request_id) do update set contact_name=excluded.contact_name,contact_phone=excluded.contact_phone,
  dropoff_address=excluded.dropoff_address,dropoff_latitude=excluded.dropoff_latitude,
  dropoff_longitude=excluded.dropoff_longitude,dropoff_city=excluded.dropoff_city,updated_at=now();

 insert into public.delivery_route_details(delivery_request_id,created_by,trip_type,pickup_address,pickup_latitude,pickup_longitude,
  dropoff_address,dropoff_latitude,dropoff_longitude,dropoff_city)
 values(v_delivery_request_id,(select auth.uid()),v_trip_type,trim(p_pickup_address),p_pickup_latitude,p_pickup_longitude,
  v_handoff.dropoff_address,v_handoff.dropoff_latitude,v_handoff.dropoff_longitude,coalesce(v_handoff.dropoff_city,p_dropoff_city))
 on conflict(delivery_request_id) do update set
  trip_type=excluded.trip_type,pickup_address=excluded.pickup_address,
  pickup_latitude=excluded.pickup_latitude,pickup_longitude=excluded.pickup_longitude,
  dropoff_address=excluded.dropoff_address,dropoff_latitude=excluded.dropoff_latitude,
  dropoff_longitude=excluded.dropoff_longitude,dropoff_city=excluded.dropoff_city;

 return v_delivery_request_id;
end;
$function$;

-- Company-partner inbox rows are not exposed until the customer-approved fee exists.
create or replace function public.enqueue_restaurant_delivery_companies_for_route()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
 v_request public.service_requests%rowtype;
 v_company record;
begin
 select * into v_request
 from public.service_requests
 where id = new.delivery_request_id
   and request_type = 'delivery'
   and title like 'طلب توصيل خارجي:%';

 if v_request.id is null
    or v_request.delivery_fee_egp is null
    or not exists (
      select 1 from public.organizations o
      where o.id = v_request.organization_id and o.account_type = 'restaurant'
    ) then
   return new;
 end if;

 for v_company in
  select d.id as company_id,
   row_number() over (
    order by
     (select count(*) from public.restaurant_external_delivery_dispatch active
      where active.delivery_organization_id=d.id and active.status='pending'),
     d.created_at,d.id
   )::integer as dispatch_priority
  from public.organizations d
  where d.account_type='delivery_company' and d.is_listed=true
   and exists(select 1 from public.delivery_coverage_areas pickup_area
    where pickup_area.organization_id=d.id and pickup_area.is_active
      and lower(trim(pickup_area.city))=lower(trim(v_request.city)))
   and (new.trip_type<>'intercity' or exists(
    select 1 from public.delivery_coverage_areas dropoff_area
    where dropoff_area.organization_id=d.id and dropoff_area.is_active
      and lower(trim(dropoff_area.city))=lower(trim(new.dropoff_city))))
  order by
   (select count(*) from public.restaurant_external_delivery_dispatch active
    where active.delivery_organization_id=d.id and active.status='pending'),
   d.created_at,d.id
  limit 20
 loop
  insert into public.restaurant_external_delivery_dispatch(
   delivery_request_id,restaurant_organization_id,delivery_organization_id,partner_priority
  ) values(new.delivery_request_id,v_request.organization_id,v_company.company_id,v_company.dispatch_priority)
  on conflict(delivery_request_id,delivery_organization_id) do nothing;
 end loop;

 return new;
end;
$function$;

drop trigger if exists route_restaurant_delivery_to_companies on public.delivery_route_details;
create trigger route_restaurant_delivery_to_companies
after insert or update of quoted_delivery_fee_egp on public.delivery_route_details
for each row execute function public.enqueue_restaurant_delivery_companies_for_route();

-- The customer is the only party allowed to approve the route quote for their food order.
create or replace function public.approve_restaurant_food_order_delivery_quote_v2(
 p_food_order_request_id uuid,
 p_quote_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
 v_order public.service_requests%rowtype;
 v_delivery public.service_requests%rowtype;
 v_quote public.delivery_route_quotes%rowtype;
 v_approved_quote_id uuid;
 v_dispatch jsonb;
begin
 if (select auth.uid()) is null then
  raise exception 'Authentication required' using errcode='42501';
 end if;

 select * into v_order from public.service_requests r
 where r.id=p_food_order_request_id and r.request_type='food_order'
  and r.created_by=(select auth.uid()) for update;
 if v_order.id is null then
  raise exception 'Food order ownership required' using errcode='42501';
 end if;

 if not exists(select 1 from public.restaurant_order_operations op
  where op.request_id=v_order.id and op.status='ready') then
  raise exception 'Restaurant order is not ready for delivery';
 end if;

 select * into v_delivery from public.service_requests d
 where d.parent_request_id=v_order.id and d.request_type='delivery'
  and d.status in ('open','in_progress')
 order by d.created_at desc limit 1 for update;
 if v_delivery.id is null then raise exception 'Delivery task is not ready for customer quote approval'; end if;

 select customer_approved_quote_id into v_approved_quote_id
 from public.delivery_route_details where delivery_request_id=v_delivery.id for update;

 if v_delivery.delivery_fee_egp is not null then
  if v_approved_quote_id is distinct from p_quote_id then
   raise exception 'A different delivery quote was already approved';
  end if;
  v_dispatch:=private.dispatch_ready_restaurant_food_order(v_delivery.id);
  return jsonb_build_object('success',true,'already_approved',true,
    'delivery_request_id',v_delivery.id,'delivery_fee_egp',v_delivery.delivery_fee_egp,
    'dispatch',coalesce(v_dispatch,'{}'::jsonb));
 end if;

 select * into v_quote from public.delivery_route_quotes q
 where q.id=p_quote_id and q.delivery_request_id=v_delivery.id
  and q.organization_id is null and q.quote_expires_at>now()
  and q.delivery_fee_egp>=0
 for update;
 if v_quote.id is null then raise exception 'Delivery quote is missing or expired'; end if;

 update public.service_requests
 set delivery_fee_egp=v_quote.delivery_fee_egp,updated_at=now()
 where id=v_delivery.id and delivery_fee_egp is null;

 update public.delivery_route_details
 set quoted_delivery_fee_egp=v_quote.delivery_fee_egp,
     pricing_rule_id=v_quote.pricing_rule_id,
     quote_created_at=v_quote.quote_created_at,
     quote_expires_at=v_quote.quote_expires_at,
     customer_approved_quote_id=p_quote_id,
     updated_at=now()
 where delivery_request_id=v_delivery.id;

 v_dispatch:=private.dispatch_ready_restaurant_food_order(v_delivery.id);

 return jsonb_build_object('success',true,'already_approved',false,
  'delivery_request_id',v_delivery.id,'quote_id',v_quote.id,
  'road_distance_km',v_quote.road_distance_km,
  'delivery_fee_egp',v_quote.delivery_fee_egp,
  'dispatch',coalesce(v_dispatch,'{}'::jsonb));
end;
$function$;

revoke all on function public.approve_restaurant_food_order_delivery_quote_v2(uuid,uuid) from public,anon;
grant execute on function public.approve_restaurant_food_order_delivery_quote_v2(uuid,uuid) to authenticated;

commit;
