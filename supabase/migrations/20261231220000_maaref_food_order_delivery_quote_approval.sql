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
  on conflict(delivery_request_id,delivery_organization_id) do update
   set status='pending',partner_priority=excluded.partner_priority,responded_at=null,response_notes=null,updated_at=now()
   where public.restaurant_external_delivery_dispatch.status in ('cancelled','rejected');
 end loop;

 return new;
end;
$function$;

drop trigger if exists route_restaurant_delivery_to_companies on public.delivery_route_details;
create trigger route_restaurant_delivery_to_companies
after insert or update of quoted_delivery_fee_egp on public.delivery_route_details
for each row execute function public.enqueue_restaurant_delivery_companies_for_route();

-- If pickup/dropoff coordinates or addresses change, invalidate the approved price.
-- Never silently carry a previous quote onto a different road route.
create or replace function private.reset_food_order_delivery_quote_on_route_change()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare v_parent_type text;
begin
 if old.pickup_address is distinct from new.pickup_address
  or old.pickup_latitude is distinct from new.pickup_latitude
  or old.pickup_longitude is distinct from new.pickup_longitude
  or old.dropoff_address is distinct from new.dropoff_address
  or old.dropoff_latitude is distinct from new.dropoff_latitude
  or old.dropoff_longitude is distinct from new.dropoff_longitude then
  select p.request_type into v_parent_type
  from public.service_requests d
  join public.service_requests p on p.id=d.parent_request_id
  where d.id=new.delivery_request_id and d.request_type='delivery';

  if v_parent_type='food_order' then
   if exists(select 1 from public.platform_delivery_assignments a
      where a.delivery_request_id=new.delivery_request_id
       and a.status in ('offered','accepted','heading_to_pickup','picked_up','heading_to_customer'))
     or exists(select 1 from public.delivery_courier_assignments a
      where a.delivery_request_id=new.delivery_request_id
       and a.status in ('offered','accepted','heading_to_pickup','picked_up','heading_to_customer'))
     or exists(select 1 from public.restaurant_external_delivery_dispatch x
      where x.delivery_request_id=new.delivery_request_id and x.status='accepted') then
    raise exception 'Delivery route cannot change after a courier or partner has accepted the task';
   end if;

   update public.restaurant_external_delivery_dispatch
    set status='cancelled',responded_at=now(),response_notes='تم تغيير مسار التوصيل؛ يلزم عرض جديد بعد موافقة العميل.'
    where delivery_request_id=new.delivery_request_id and status='pending';
   update public.service_requests set delivery_fee_egp=null,updated_at=now()
   where id=new.delivery_request_id;
   new.quoted_delivery_fee_egp:=null;
   new.pricing_rule_id:=null;
   new.quote_created_at:=null;
   new.quote_expires_at:=null;
   new.customer_approved_quote_id:=null;
  end if;
 end if;
 return new;
end;
$function$;

drop trigger if exists reset_food_order_delivery_quote_on_route_change on public.delivery_route_details;
create trigger reset_food_order_delivery_quote_on_route_change
before update of pickup_address,pickup_latitude,pickup_longitude,dropoff_address,dropoff_latitude,dropoff_longitude
on public.delivery_route_details
for each row execute function private.reset_food_order_delivery_quote_on_route_change();

-- Use a separate one-time approval token. Keep delivery_route_quotes.id stable because
-- legacy offers reference it through a foreign key.
alter table public.delivery_route_quotes
 add column if not exists approval_token uuid not null default gen_random_uuid();
create unique index if not exists delivery_route_quotes_approval_token_uidx
 on public.delivery_route_quotes(approval_token);

create or replace function public.save_customer_food_delivery_route_quote(
 p_delivery_request_id uuid,
 p_organization_id uuid,
 p_pricing_rule_id uuid,
 p_road_distance_km numeric,
 p_delivery_fee_egp numeric,
 p_quote_expires_at timestamp with time zone
) returns uuid
language plpgsql
security definer
set search_path = ''
as $function$
declare v_token uuid;
begin
 if p_organization_id is not null
  or p_road_distance_km is null or p_road_distance_km<=0 or p_road_distance_km>2000
  or p_delivery_fee_egp is null or p_delivery_fee_egp<0 or p_quote_expires_at<=now() then
  raise exception 'Invalid customer food delivery quote values';
 end if;
 if not exists(select 1 from public.service_requests r
  where r.id=p_delivery_request_id and r.request_type='delivery'
   and r.parent_request_id is not null
   and exists(select 1 from public.service_requests f where f.id=r.parent_request_id and f.request_type='food_order')) then
  raise exception 'Restaurant food delivery task not found';
 end if;
 if not exists(select 1 from public.delivery_pricing_rules r
  where r.id=p_pricing_rule_id and r.is_active and r.organization_id is null) then
  raise exception 'Global delivery pricing rule is not active';
 end if;
 insert into public.delivery_route_quotes(delivery_request_id,organization_id,pricing_rule_id,road_distance_km,delivery_fee_egp,quote_expires_at,approval_token)
 values(p_delivery_request_id,null,p_pricing_rule_id,p_road_distance_km,p_delivery_fee_egp,p_quote_expires_at,gen_random_uuid())
 on conflict (delivery_request_id) where organization_id is null
 do update set pricing_rule_id=excluded.pricing_rule_id,road_distance_km=excluded.road_distance_km,
  delivery_fee_egp=excluded.delivery_fee_egp,quote_created_at=now(),
  quote_expires_at=excluded.quote_expires_at,approval_token=gen_random_uuid(),updated_at=now()
 returning approval_token into v_token;
 return v_token;
end;
$function$;

revoke all on function public.save_customer_food_delivery_route_quote(uuid,uuid,uuid,numeric,numeric,timestamp with time zone) from public,anon,authenticated;
grant execute on function public.save_customer_food_delivery_route_quote(uuid,uuid,uuid,numeric,numeric,timestamp with time zone) to service_role;

-- The customer is the only party allowed to approve the route quote for their food order.
create or replace function public.approve_restaurant_food_order_delivery_quote_v2(
 p_food_order_request_id uuid,
 p_quote_token uuid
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
 v_route public.delivery_route_details%rowtype;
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

 select * into v_route
 from public.delivery_route_details where delivery_request_id=v_delivery.id for update;
 v_approved_quote_id:=v_route.customer_approved_quote_id;
 select * into v_quote from public.delivery_route_quotes q
 where q.delivery_request_id=v_delivery.id and q.organization_id is null
 for update;

 if v_delivery.delivery_fee_egp is not null then
  if v_approved_quote_id is distinct from v_quote.id
   or v_quote.approval_token is distinct from p_quote_token then
   raise exception 'A different delivery quote was already approved';
  end if;
  v_dispatch:=private.dispatch_ready_restaurant_food_order(v_delivery.id);
  return jsonb_build_object('success',true,'already_approved',true,
    'delivery_request_id',v_delivery.id,'delivery_fee_egp',v_delivery.delivery_fee_egp,
    'dispatch',coalesce(v_dispatch,'{}'::jsonb));
 end if;

 select * into v_quote from public.delivery_route_quotes q
 where q.approval_token=p_quote_token and q.delivery_request_id=v_delivery.id
  and q.organization_id is null and q.quote_expires_at>now()
  and q.delivery_fee_egp>=0
 for update;
 if v_quote.id is null then raise exception 'Delivery quote is missing or expired'; end if;

 -- Bind approval to the currently saved route snapshot, not merely to a quote row.
 -- A quote from an earlier address/GPS route is invalid even if its expiry has not passed.
 if v_route.delivery_request_id is null
  or v_route.route_provider is distinct from 'osrm'
  or v_route.road_distance_meters is null
  or v_route.pricing_rule_id is distinct from v_quote.pricing_rule_id
  or v_route.quoted_delivery_fee_egp is distinct from v_quote.delivery_fee_egp
  or v_route.quote_expires_at is distinct from v_quote.quote_expires_at
  or round(v_route.road_distance_meters::numeric/1000,2) is distinct from v_quote.road_distance_km then
  raise exception 'Delivery quote no longer matches the current road route. Recalculate the route.';
 end if;

 update public.service_requests
 set delivery_fee_egp=v_quote.delivery_fee_egp,updated_at=now()
 where id=v_delivery.id and delivery_fee_egp is null;

 -- Release the restaurant's configured delivery partners only after customer approval.
 insert into public.restaurant_external_delivery_dispatch(
  delivery_request_id,restaurant_organization_id,delivery_organization_id,partner_priority,status
 )
 select v_delivery.id,v_order.targeted_provider_organization_id,p.delivery_organization_id,p.priority,'pending'
 from public.restaurant_delivery_partners p
 join public.organizations d on d.id=p.delivery_organization_id
 where p.restaurant_organization_id=v_order.targeted_provider_organization_id
  and p.is_active=true and d.account_type='delivery_company' and d.is_listed=true
 on conflict(delivery_request_id,delivery_organization_id) do update
  set status='pending',partner_priority=excluded.partner_priority,responded_at=null,response_notes=null,updated_at=now()
  where public.restaurant_external_delivery_dispatch.status in ('cancelled','rejected');

 update public.delivery_route_details
 set quoted_delivery_fee_egp=v_quote.delivery_fee_egp,
     pricing_rule_id=v_quote.pricing_rule_id,
     quote_created_at=v_quote.quote_created_at,
     quote_expires_at=v_quote.quote_expires_at,
     customer_approved_quote_id=v_quote.id,
     updated_at=now()
 where delivery_request_id=v_delivery.id;

 v_dispatch:=private.dispatch_ready_restaurant_food_order(v_delivery.id);

 return jsonb_build_object('success',true,'already_approved',false,
  'delivery_request_id',v_delivery.id,'quote_id',v_quote.id,\n  'quote_token',v_quote.approval_token,
  'road_distance_km',v_quote.road_distance_km,
  'delivery_fee_egp',v_quote.delivery_fee_egp,
  'dispatch',coalesce(v_dispatch,'{}'::jsonb));
end;
$function$;

revoke all on function public.approve_restaurant_food_order_delivery_quote_v2(uuid,uuid) from public,anon;
grant execute on function public.approve_restaurant_food_order_delivery_quote_v2(uuid,uuid) to authenticated;


-- Background and manual dispatch paths must also respect the customer-approval gate.
create or replace function public.dispatch_waiting_restaurant_food_orders()
returns integer
language plpgsql
security definer
set search_path = ''
as $function$
declare v record; v_count integer:=0; v_result jsonb;
begin
 if (select auth.uid()) is null or not exists(
   select 1 from public.platform_courier_profiles p
   join public.platform_courier_presence pr on pr.user_id=p.user_id
   where p.user_id=(select auth.uid()) and p.approval_status='approved'
     and pr.is_available=true and pr.location_permission='granted'
     and pr.last_seen_at>now()-interval '3 minutes'
 ) then
  raise exception 'Approved online platform courier required' using errcode='42501';
 end if;
 for v in
  select d.id
  from public.service_requests d
  join public.service_requests parent on parent.id=d.parent_request_id and parent.request_type='food_order'
  join public.restaurant_order_operations op on op.request_id=parent.id and op.restaurant_organization_id=d.organization_id and op.status='ready'
  where d.request_type='delivery' and d.status in ('open','in_progress')
    and d.delivery_fee_egp is not null
    and not exists(select 1 from public.restaurant_external_delivery_dispatch x
      where x.delivery_request_id=d.id and x.status='accepted')
    and not exists(select 1 from public.delivery_courier_assignments a
      where a.delivery_request_id=d.id and a.status in ('offered','accepted','heading_to_pickup','picked_up','heading_to_customer','delivered'))
    and not exists(select 1 from public.platform_delivery_assignments a
      where a.delivery_request_id=d.id and a.status in ('accepted','heading_to_pickup','picked_up','heading_to_customer','delivered'))
  order by d.created_at
  limit 30
 loop
  v_result:=private.dispatch_ready_restaurant_food_order(v.id);
  if v_result->>'state'='offered' then v_count:=v_count+1; end if;
 end loop;
 return v_count;
end;
$function$;

create or replace function public.admin_dispatch_restaurant_food_courier(p_food_order_request_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare v_delivery_id uuid; v_result jsonb;
begin
 if auth.uid() is null or not public.admin_check_platform_permission('delivery.manage') then
  raise exception 'Delivery manage permission required' using errcode='42501';
 end if;
 select d.id into v_delivery_id from public.service_requests d
 join public.service_requests f on f.id=d.parent_request_id and f.request_type='food_order'
 join public.restaurant_order_operations op on op.request_id=f.id and op.status='ready'
 where f.id=p_food_order_request_id and d.request_type='delivery'
  and d.status in ('open','in_progress') and d.delivery_fee_egp is not null
 order by d.created_at desc limit 1;
 if v_delivery_id is null then
  return jsonb_build_object('state','awaiting_customer_quote','message','لا يمكن إرسال مندوب قبل حساب أجرة الطريق وموافقة العميل.');
 end if;
 v_result:=private.dispatch_ready_restaurant_food_order(v_delivery_id);
 insert into public.platform_admin_audit_log(actor_user_id,action,entity_type,entity_id,details)
 values(auth.uid(),'restaurant.delivery.manual_dispatch_attempt','service_request',v_delivery_id,
  jsonb_build_object('food_order_request_id',p_food_order_request_id,'result',v_result,'source','admin_dashboard'));
 return v_result||jsonb_build_object('delivery_request_id',v_delivery_id);
end;
$function$;

-- The insert-time partner inbox trigger must not expose a food-order task before approval.
create or replace function public.enqueue_restaurant_external_delivery_partners()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare v_restaurant uuid;
begin
 if new.request_type<>'delivery' then return new; end if;
 if new.parent_request_id is not null and new.delivery_fee_egp is null
   and exists(select 1 from public.service_requests p where p.id=new.parent_request_id and p.request_type='food_order') then
  return new;
 end if;
 v_restaurant:=new.organization_id;
 if not exists(select 1 from public.organizations o where o.id=v_restaurant and o.account_type='restaurant') then
  if new.parent_request_id is not null then
   select p.targeted_provider_organization_id into v_restaurant
   from public.service_requests p where p.id=new.parent_request_id and p.request_type='food_order';
  end if;
 end if;
 if v_restaurant is null or not exists(select 1 from public.organizations o where o.id=v_restaurant and o.account_type='restaurant') then
  return new;
 end if;
 insert into public.restaurant_external_delivery_dispatch(
  delivery_request_id,restaurant_organization_id,delivery_organization_id,partner_priority,status
 )
 select new.id,v_restaurant,p.delivery_organization_id,p.priority,'pending'
 from public.restaurant_delivery_partners p
 join public.organizations d on d.id=p.delivery_organization_id
 where p.restaurant_organization_id=v_restaurant and p.is_active=true
  and d.account_type='delivery_company' and d.is_listed=true
 on conflict(delivery_request_id,delivery_organization_id) do update
  set partner_priority=excluded.partner_priority,updated_at=now()
  where public.restaurant_external_delivery_dispatch.status='pending';
 return new;
end;
$function$;

-- Block stale/legacy pending partner and courier offers that predate the quote gate.
create or replace function private.guard_food_order_dispatch_requires_customer_quote()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare v_fee numeric; v_is_food_order boolean:=false;
begin
 if new.status in ('accepted','offered','heading_to_pickup','picked_up','heading_to_customer') then
  select d.delivery_fee_egp,(p.id is not null) into v_fee,v_is_food_order
  from public.service_requests d
  left join public.service_requests p on p.id=d.parent_request_id and p.request_type='food_order'
  where d.id=new.delivery_request_id and d.request_type='delivery';
  if v_is_food_order and v_fee is null then
   raise exception 'Customer delivery quote approval is required before dispatch';
  end if;
 end if;
 return new;
end;
$function$;

drop trigger if exists guard_food_order_quote_before_platform_assignment on public.platform_delivery_assignments;
create trigger guard_food_order_quote_before_platform_assignment
before insert or update of status on public.platform_delivery_assignments
for each row execute function private.guard_food_order_dispatch_requires_customer_quote();

drop trigger if exists guard_food_order_quote_before_company_assignment on public.delivery_courier_assignments;
create trigger guard_food_order_quote_before_company_assignment
before insert or update of status on public.delivery_courier_assignments
for each row execute function private.guard_food_order_dispatch_requires_customer_quote();

drop trigger if exists guard_food_order_quote_before_partner_acceptance on public.restaurant_external_delivery_dispatch;
create trigger guard_food_order_quote_before_partner_acceptance
before update of status on public.restaurant_external_delivery_dispatch
for each row execute function private.guard_food_order_dispatch_requires_customer_quote();


-- Platform/free-courier tariffs: 8 EGP/km in-city and 12 EGP/km intercity,
-- with no base or minimum fee. Company-specific rules remain untouched.
insert into public.delivery_pricing_rules(
 organization_id,trip_type,base_fee_egp,price_per_km_egp,minimum_fee_egp,is_active,effective_from
)
values
 (null,'in_city',0,8,0,true,now()),
 (null,'intercity',0,12,0,true,now());

commit;
