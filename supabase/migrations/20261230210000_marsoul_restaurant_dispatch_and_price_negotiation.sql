-- Restaurant-initiated Marsoul dispatch, GPS proximity/ETA and courier price negotiation.
-- Additive candidate migration. Never applied to production by this PR.

alter table public.marsoul_jobs
  add column if not exists job_kind text not null default 'food_order'
    check (job_kind in ('food_order','restaurant_standalone')),
  add column if not exists restaurant_organization_id uuid references public.organizations(id) on delete restrict,
  add column if not exists restaurant_requested_by uuid references auth.users(id),
  add column if not exists restaurant_approved_fee_egp numeric(12,2) check (restaurant_approved_fee_egp is null or restaurant_approved_fee_egp>=0),
  add column if not exists pickup_area text not null default '',
  add column if not exists dropoff_area text not null default '',
  add column if not exists recipient_name text not null default '',
  add column if not exists recipient_phone text not null default '',
  add column if not exists ready_at timestamptz,
  add column if not exists pricing_mode text not null default 'distance'
    check (pricing_mode in ('distance','zone_tariff')),
  add column if not exists zone_tariff_id uuid,
  add column if not exists dispatch_requested_at timestamptz;

create unique index if not exists marsoul_one_active_food_order_job
  on public.marsoul_jobs(food_order_request_id)
  where food_order_request_id is not null and status not in ('delivered','cancelled','failed');

alter table public.marsoul_jobs
  drop constraint if exists marsoul_jobs_road_distance_km_check;
alter table public.marsoul_jobs
  add constraint marsoul_jobs_road_distance_km_nonnegative check (road_distance_km>=0);

alter table public.marsoul_delivery_assignments
  add column if not exists courier_proposed_fee_egp numeric(12,2) check (courier_proposed_fee_egp is null or courier_proposed_fee_egp>=0),
  add column if not exists courier_price_reason text not null default '',
  add column if not exists restaurant_price_decision_at timestamptz,
  add column if not exists restaurant_price_decision_by uuid references auth.users(id),
  add column if not exists pickup_distance_km numeric(10,2),
  add column if not exists pickup_eta_minutes integer;

alter table public.marsoul_delivery_assignments
  drop constraint if exists marsoul_delivery_assignments_status_check;
alter table public.marsoul_delivery_assignments
  add constraint marsoul_delivery_assignments_status_check
  check (status in ('offered','price_change_requested','accepted','declined','expired','heading_to_pickup','picked_up','heading_to_customer','delivered','cancelled','failed'));

drop index if exists public.marsoul_one_live_offer_per_job_courier;
create unique index marsoul_one_live_offer_per_job_courier
  on public.marsoul_delivery_assignments(job_id,courier_user_id)
  where status in ('offered','price_change_requested','accepted','heading_to_pickup','picked_up','heading_to_customer');

drop index if exists public.marsoul_one_live_assignment_per_job;
create unique index marsoul_one_live_assignment_per_job
  on public.marsoul_delivery_assignments(job_id)
  where status in ('accepted','heading_to_pickup','picked_up','heading_to_customer');

-- Optional GPS for standalone restaurant tasks. If no route distance exists, the restaurant must choose a configured area tariff.
alter table public.delivery_route_details
  alter column pickup_latitude drop not null,
  alter column pickup_longitude drop not null,
  alter column dropoff_latitude drop not null,
  alter column dropoff_longitude drop not null;

create table if not exists public.marsoul_zone_tariffs (
  id uuid primary key default gen_random_uuid(),
  version integer not null,
  city text not null,
  pickup_area text not null,
  dropoff_area text not null,
  label text not null,
  fee_egp numeric(12,2) not null check (fee_egp>=0),
  is_active boolean not null default true,
  created_by uuid references auth.users(id),
  created_at timestamptz not null default now(),
  unique(version,city,pickup_area,dropoff_area)
);
alter table public.marsoul_zone_tariffs enable row level security;
revoke all on public.marsoul_zone_tariffs from anon,authenticated;
alter table public.marsoul_jobs
  add constraint marsoul_jobs_zone_tariff_fk foreign key(zone_tariff_id)
  references public.marsoul_zone_tariffs(id) on delete restrict;

insert into public.marsoul_settings(setting_key,numeric_value)
values ('courier_price_increase_max_percent',30),('courier_eta_average_speed_kmh',20)
on conflict(setting_key) do nothing;

-- Return the closest fresh couriers with a transparent GPS-derived estimate.
-- ETA is approximate (straight-line distance with a 1.3 road factor), not a road-routing-provider ETA.
create or replace function public.marsoul_restaurant_nearby_couriers(p_job_id uuid)
returns table(courier_user_id uuid,courier_name text,vehicle_type text,distance_km numeric,eta_minutes integer,last_seen_at timestamptz)
language plpgsql stable security definer set search_path=''
as $$
declare v_job public.marsoul_jobs%rowtype; v_speed numeric;
begin
  select * into v_job from public.marsoul_jobs where id=p_job_id;
  if v_job.id is null or v_job.restaurant_organization_id is null
     or not (private.has_org_role(v_job.restaurant_organization_id,array['owner','admin','manager'])
       or (v_job.customer_user_id=(select auth.uid())
         and v_job.customer_approved_fee_egp is not null
         and v_job.customer_approved_fee_egp=v_job.delivery_fee_egp)) then
    raise exception 'Restaurant manager or approved delivery customer access required' using errcode='42501';
  end if;
  select numeric_value into v_speed from public.marsoul_settings where setting_key='courier_eta_average_speed_kmh';
  v_speed:=greatest(5,coalesce(v_speed,20));
  return query
  select p.user_id,p.display_name,p.vehicle_type,
    case when v_job.pickup_latitude is null then null else round((2*6371*asin(sqrt(least(1,
      power(sin(radians((s.latitude-v_job.pickup_latitude)/2)),2)
      +cos(radians(v_job.pickup_latitude))*cos(radians(s.latitude))
      *power(sin(radians((s.longitude-v_job.pickup_longitude)/2)),2)
    ))))::numeric,2) end as distance_km,
    case when v_job.pickup_latitude is null then null else greatest(1,ceil((2*6371*asin(sqrt(least(1,
      power(sin(radians((s.latitude-v_job.pickup_latitude)/2)),2)
      +cos(radians(v_job.pickup_latitude))*cos(radians(s.latitude))
      *power(sin(radians((s.longitude-v_job.pickup_longitude)/2)),2)
    ))))*1.3/v_speed*60)::integer) end as eta_minutes,
    s.last_seen_at
  from public.marsoul_courier_profiles p
  join public.marsoul_courier_presence s on s.courier_user_id=p.user_id
  where p.approval_status='approved' and s.is_available
    and s.location_permission='granted' and s.latitude is not null
    and s.last_seen_at>now()-interval '90 seconds'
    and exists(select 1 from unnest(p.service_cities) c where lower(trim(c))=lower(trim(v_job.pickup_city)))
    and not exists(select 1 from public.marsoul_delivery_assignments a
      where a.courier_user_id=p.user_id and a.status in ('accepted','heading_to_pickup','picked_up','heading_to_customer')
      group by a.courier_user_id having count(*)>=2)
  order by distance_km asc nulls last,s.last_seen_at desc limit 10;
end;
$$;

-- Automatically offer newly customer-approved non-restaurant Marsoul jobs to the three nearest eligible couriers.
-- Restaurant-originated orders remain gated by the restaurant's own dispatch approval.
create or replace function public.marsoul_auto_dispatch_approved_job(p_job_id uuid)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare
  v_job public.marsoul_jobs%rowtype;
  v_candidate record;
  v_active integer;
  v_live_offers integer:=0;
  v_created integer:=0;
  v_speed numeric;
  v_assignment uuid;
begin
  select * into v_job from public.marsoul_jobs where id=p_job_id for update;
  if v_job.id is null or v_job.customer_user_id is distinct from (select auth.uid()) then
    raise exception 'Customer-owned delivery job required' using errcode='42501';
  end if;
  if v_job.restaurant_organization_id is not null then
    return jsonb_build_object('status','restaurant_dispatch_required','offers_created',0);
  end if;
  if v_job.status not in ('ready','dispatching') or not v_job.quote_valid
     or v_job.customer_approved_fee_egp is distinct from v_job.delivery_fee_egp then
    raise exception 'Current customer-approved quote is required before dispatch';
  end if;
  if exists(select 1 from public.marsoul_delivery_assignments
    where job_id=p_job_id and status in ('accepted','heading_to_pickup','picked_up','heading_to_customer')) then
    return jsonb_build_object('status','already_assigned','offers_created',0);
  end if;

  update public.marsoul_delivery_assignments set status='expired',responded_at=now(),updated_at=now()
  where job_id=p_job_id and status='offered' and expires_at<=now();
  select count(*) into v_live_offers from public.marsoul_delivery_assignments
  where job_id=p_job_id and status='offered' and expires_at>now();
  if v_live_offers>=3 then
    return jsonb_build_object('status','dispatching','offers_created',0,'offer_window_seconds',45);
  end if;
  select numeric_value into v_speed from public.marsoul_settings where setting_key='courier_eta_average_speed_kmh';
  v_speed:=greatest(5,coalesce(v_speed,20));

  for v_candidate in
    select p.user_id,
      round((2*6371*asin(sqrt(least(1,
        power(sin(radians((s.latitude-v_job.pickup_latitude)/2)),2)
        +cos(radians(v_job.pickup_latitude))*cos(radians(s.latitude))
        *power(sin(radians((s.longitude-v_job.pickup_longitude)/2)),2)
      ))))::numeric,2) as distance_km
    from public.marsoul_courier_profiles p
    join public.marsoul_courier_presence s on s.courier_user_id=p.user_id
    where p.approval_status='approved' and s.is_available
      and s.location_permission='granted' and s.latitude is not null
      and s.last_seen_at>now()-interval '90 seconds'
      and exists(select 1 from unnest(p.service_cities) c where lower(trim(c))=lower(trim(v_job.pickup_city)))
      and not exists(select 1 from public.marsoul_delivery_assignments a
        where a.courier_user_id=p.user_id and a.status in ('accepted','heading_to_pickup','picked_up','heading_to_customer')
        group by a.courier_user_id having count(*)>=2)
      and not exists(select 1 from public.marsoul_delivery_assignments a
        where a.job_id=p_job_id and a.courier_user_id=p.user_id and a.status='offered' and a.expires_at>now())
    order by distance_km asc,s.last_seen_at desc
    limit 10
  loop
    perform 1 from public.marsoul_courier_profiles where user_id=v_candidate.user_id for update;
    select count(*) into v_active from public.marsoul_delivery_assignments
    where courier_user_id=v_candidate.user_id
      and status in ('accepted','heading_to_pickup','picked_up','heading_to_customer');
    if v_active>=2 then continue; end if;
    if exists(select 1 from public.marsoul_delivery_assignments
      where job_id=p_job_id and courier_user_id=v_candidate.user_id and status='offered' and expires_at>now()) then
      continue;
    end if;

    insert into public.marsoul_delivery_assignments(job_id,courier_user_id,pickup_distance_km,pickup_eta_minutes)
    values(p_job_id,v_candidate.user_id,v_candidate.distance_km,
      greatest(1,ceil(v_candidate.distance_km*1.3/v_speed*60)::integer))
    returning id into v_assignment;
    insert into public.marsoul_delivery_events(job_id,assignment_id,actor_user_id,event_type,details)
    values(p_job_id,v_assignment,(select auth.uid()),'auto_geo_offer_created',
      jsonb_build_object('distance_km',v_candidate.distance_km,'offer_window_seconds',45));
    v_created:=v_created+1;
    exit when v_live_offers+v_created>=3;
  end loop;

  if v_live_offers+v_created>0 then
    update public.marsoul_jobs set status='dispatching',updated_at=now() where id=p_job_id;
  end if;
  return jsonb_build_object('status',case when v_live_offers+v_created>0 then 'dispatching' else 'ready' end,
    'offers_created',v_created,'offer_window_seconds',45);
end;
$$;
revoke all on function public.marsoul_auto_dispatch_approved_job(uuid) from public,anon,authenticated;

create or replace function public.marsoul_restaurant_create_job(
  p_restaurant_organization_id uuid,
  p_job_kind text,
  p_food_order_request_id uuid,
  p_title text,
  p_pickup_city text,
  p_pickup_area text,
  p_pickup_address text,
  p_pickup_latitude double precision,
  p_pickup_longitude double precision,
  p_dropoff_city text,
  p_dropoff_area text,
  p_dropoff_address text,
  p_dropoff_latitude double precision,
  p_dropoff_longitude double precision,
  p_recipient_name text,
  p_recipient_phone text,
  p_zone_tariff_id uuid,
  p_ready_at timestamptz
) returns jsonb
language plpgsql security definer set search_path=''
as $$
declare
  v_user uuid := (select auth.uid());
  v_order public.service_requests%rowtype;
  v_handoff public.delivery_handoff_details%rowtype;
  v_request uuid;
  v_job uuid;
  v_customer uuid;
  v_city text;
  v_trip text;
  v_tariff public.marsoul_zone_tariffs%rowtype;
  v_rule public.marsoul_pricing_rules%rowtype;
  v_fee numeric(12,2);
  v_food_total numeric(12,2):=0;
  v_existing_job uuid;
begin
  if v_user is null or not private.has_org_role(p_restaurant_organization_id,array['owner','admin','manager'])
     or not exists(select 1 from public.organizations where id=p_restaurant_organization_id and account_type='restaurant') then
    raise exception 'Restaurant manager access required' using errcode='42501';
  end if;
  if p_job_kind not in ('food_order','restaurant_standalone') then raise exception 'Invalid restaurant job kind'; end if;
  if length(trim(coalesce(p_title,'')))<3 or length(trim(coalesce(p_pickup_city,'')))<2
     or length(trim(coalesce(p_pickup_address,'')))<4 or length(trim(coalesce(p_dropoff_city,'')))<2
     or length(trim(coalesce(p_dropoff_address,'')))<4 or length(trim(coalesce(p_pickup_area,'')))<2
     or length(trim(coalesce(p_dropoff_area,'')))<2 then
    raise exception 'يجب إدخال المدينة والمنطقة وعنوان الاستلام والتسليم';
  end if;
  if (p_pickup_latitude is null)<>(p_pickup_longitude is null)
     or (p_dropoff_latitude is null)<>(p_dropoff_longitude is null)
     or (p_pickup_latitude is not null and (p_pickup_latitude not between -90 and 90 or p_pickup_longitude not between -180 and 180))
     or (p_dropoff_latitude is not null and (p_dropoff_latitude not between -90 and 90 or p_dropoff_longitude not between -180 and 180)) then
    raise exception 'إحداثيات GPS غير صحيحة';
  end if;
  if p_job_kind='food_order' then
    select * into v_order from public.service_requests r
    where r.id=p_food_order_request_id and r.request_type='food_order'
      and r.targeted_provider_organization_id=p_restaurant_organization_id
      and r.status in ('open','in_progress') for update;
    if v_order.id is null or (exists(select 1 from public.restaurant_order_operations op
      where op.request_id=v_order.id and op.restaurant_organization_id=p_restaurant_organization_id)
      and not exists(select 1 from public.restaurant_order_operations op
      where op.request_id=v_order.id and op.restaurant_organization_id=p_restaurant_organization_id
        and op.status in ('confirmed','preparing','ready')))
      or not exists(select 1 from public.restaurant_order_items i where i.request_id=v_order.id and i.restaurant_organization_id=p_restaurant_organization_id) then
      raise exception 'لا يوجد طلب طعام مقبول لدى هذا المطعم';
    end if;
    select id into v_existing_job from public.marsoul_jobs where food_order_request_id=v_order.id and status not in ('delivered','cancelled','failed') limit 1;
    if v_existing_job is not null then return jsonb_build_object('job_id',v_existing_job,'status','already_exists'); end if;
    select * into v_handoff from public.delivery_handoff_details where request_id=v_order.id;
    if v_handoff.request_id is null then raise exception 'بيانات عنوان العميل غير متاحة لهذا الطلب'; end if;
    v_customer:=v_order.created_by;
    p_dropoff_city:=coalesce(nullif(trim(v_handoff.dropoff_city),''),p_dropoff_city);
    p_dropoff_address:=v_handoff.dropoff_address;
    p_dropoff_latitude:=v_handoff.dropoff_latitude;
    p_dropoff_longitude:=v_handoff.dropoff_longitude;
    p_recipient_name:=v_handoff.contact_name;
    p_recipient_phone:=v_handoff.contact_phone;
    select coalesce(sum(line_total_egp),0)::numeric(12,2) into v_food_total
    from public.restaurant_order_items where request_id=v_order.id and restaurant_organization_id=p_restaurant_organization_id;
  else
    v_customer:=v_user;
    if length(trim(coalesce(p_recipient_name,'')))<2 or length(trim(coalesce(p_recipient_phone,'')))<7 then
      raise exception 'أدخل اسم ورقم هاتف مستلم الشحنة';
    end if;
  end if;
  v_city:=trim(p_pickup_city);
  v_trip:=case when lower(trim(v_city))=lower(trim(p_dropoff_city)) then 'intra_city' else 'inter_city' end;
  select * into v_rule from public.marsoul_pricing_rules where trip_type=v_trip and is_active
    and effective_from<=now() and (effective_until is null or effective_until>now()) order by version desc limit 1;
  if v_rule.id is null then raise exception 'لا توجد تسعيرة نشطة لهذا المسار'; end if;
  select * into v_tariff from public.marsoul_zone_tariffs
    where id=p_zone_tariff_id and is_active and lower(trim(city))=lower(v_city)
      and lower(trim(pickup_area))=lower(trim(p_pickup_area))
      and lower(trim(dropoff_area))=lower(trim(p_dropoff_area));
  if v_tariff.id is null then
    raise exception 'اختر تسعيرة معتمدة للمنطقة من القائمة';
  end if;
  v_fee:=v_tariff.fee_egp;
  if p_job_kind='food_order' then
    -- A food order may already have its one permitted delivery child from the legacy
    -- restaurant handoff flow. Reuse it instead of violating the unique parent index.
    select id into v_request from public.service_requests
    where request_type='delivery' and parent_request_id=p_food_order_request_id
    order by created_at desc limit 1 for update;
  end if;
  if v_request is null then
    insert into public.service_requests(organization_id,created_by,request_type,title,details,city,status,is_public,parent_request_id)
    values(p_restaurant_organization_id,v_user,'delivery',left(trim(p_title),150),
      case when p_job_kind='food_order' then 'توصيل طلب طعام من المطعم عبر مرسول.' else 'طلب توصيل مستقل أنشأه المطعم عبر مرسول.' end,
      v_city,'open',false,case when p_job_kind='food_order' then p_food_order_request_id else null end)
    returning id into v_request;
  else
    update public.service_requests set organization_id=p_restaurant_organization_id,
      title=left(trim(p_title),150),
      details='توصيل طلب طعام من المطعم عبر مرسول.',city=v_city,status='open',is_public=false
    where id=v_request;
  end if;
  insert into public.delivery_route_details(
    delivery_request_id,created_by,trip_type,pickup_address,pickup_latitude,pickup_longitude,
    dropoff_address,dropoff_latitude,dropoff_longitude,dropoff_city
  ) values(v_request,v_user,case when v_trip='intra_city' then 'in_city' else 'intercity' end,
    trim(p_pickup_address),p_pickup_latitude,p_pickup_longitude,
    trim(p_dropoff_address),p_dropoff_latitude,p_dropoff_longitude,trim(p_dropoff_city))
  on conflict(delivery_request_id) do update set
    created_by=excluded.created_by,trip_type=excluded.trip_type,
    pickup_address=excluded.pickup_address,pickup_latitude=excluded.pickup_latitude,
    pickup_longitude=excluded.pickup_longitude,dropoff_address=excluded.dropoff_address,
    dropoff_latitude=excluded.dropoff_latitude,dropoff_longitude=excluded.dropoff_longitude,
    dropoff_city=excluded.dropoff_city;
  insert into public.marsoul_jobs(
    source_request_id,trip_type,road_distance_km,pricing_rule_id,delivery_fee_egp,customer_user_id,
    route_change_delta_fee_egp,quote_valid,customer_approved_fee_egp,
    pickup_city,pickup_address,pickup_latitude,pickup_longitude,
    dropoff_city,dropoff_address,dropoff_latitude,dropoff_longitude,created_by,status,
    job_kind,restaurant_organization_id,restaurant_requested_by,restaurant_approved_fee_egp,
    pickup_area,dropoff_area,recipient_name,recipient_phone,ready_at,pricing_mode,zone_tariff_id
  ) values(
    v_request,v_trip,0,v_rule.id,v_fee,v_customer,v_fee,true,case when p_job_kind='food_order' then null else v_fee end,
    v_city,trim(p_pickup_address),p_pickup_latitude,p_pickup_longitude,
    trim(p_dropoff_city),trim(p_dropoff_address),p_dropoff_latitude,p_dropoff_longitude,
    v_user,case when p_job_kind='food_order' then 'awaiting_customer_approval' else 'ready' end,p_job_kind,p_restaurant_organization_id,v_user,v_fee,
    trim(p_pickup_area),trim(p_dropoff_area),coalesce(p_recipient_name,''),coalesce(p_recipient_phone,''),
    coalesce(p_ready_at,now()),'zone_tariff',v_tariff.id
  ) returning id into v_job;
  insert into public.marsoul_delivery_events(job_id,actor_user_id,event_type,details)
  values(v_job,v_user,'restaurant_dispatch_requested',jsonb_build_object(
    'restaurant_organization_id',p_restaurant_organization_id,'job_kind',p_job_kind,
    'zone_tariff_id',v_tariff.id,'fee_egp',v_fee,'food_total_egp',v_food_total
  ));
  return jsonb_build_object('job_id',v_job,'source_request_id',v_request,'fee_egp',v_fee,
    'status',case when p_job_kind='food_order' then 'awaiting_customer_approval' else 'ready' end);
end;
$$;

create or replace function public.marsoul_restaurant_dispatch_job(p_job_id uuid)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare
  v_job public.marsoul_jobs%rowtype;
  v_courier record;
  v_assignment uuid;
  v_count integer:=0;
begin
  select * into v_job from public.marsoul_jobs where id=p_job_id for update;
  if v_job.id is null or v_job.restaurant_organization_id is null
     or not (private.has_org_role(v_job.restaurant_organization_id,array['owner','admin','manager'])
       or (v_job.customer_user_id=(select auth.uid())
         and v_job.customer_approved_fee_egp is not null
         and v_job.customer_approved_fee_egp=v_job.delivery_fee_egp)) then
    raise exception 'Restaurant manager or approved delivery customer access required' using errcode='42501';
  end if;
  if v_job.status not in ('ready','dispatching') or v_job.restaurant_approved_fee_egp is null
     or v_job.customer_approved_fee_egp is distinct from v_job.delivery_fee_egp then
    raise exception 'يجب اعتماد المطعم والعميل لسعر التوصيل قبل الإرسال للمندوبين';
  end if;
  update public.marsoul_delivery_assignments set status='expired',responded_at=now(),updated_at=now()
  where job_id=p_job_id and status='offered' and expires_at<=now();
  select count(*) into v_count from public.marsoul_delivery_assignments
    where job_id=p_job_id and status in ('offered','price_change_requested');

  if exists(select 1 from public.marsoul_delivery_assignments where job_id=p_job_id
    and status in ('accepted','heading_to_pickup','picked_up','heading_to_customer')) then
    return jsonb_build_object('status','already_assigned','job_id',p_job_id);
  end if;
  for v_courier in
    select * from public.marsoul_restaurant_nearby_couriers(p_job_id)
    order by distance_km limit 3
  loop
    if not exists(select 1 from public.marsoul_delivery_assignments where job_id=p_job_id
      and courier_user_id=v_courier.courier_user_id and status in ('offered','price_change_requested')) then
      insert into public.marsoul_delivery_assignments(
        job_id,courier_user_id,pickup_distance_km,pickup_eta_minutes
      ) values(p_job_id,v_courier.courier_user_id,v_courier.distance_km,v_courier.eta_minutes)
      returning id into v_assignment;
      insert into public.marsoul_delivery_events(job_id,assignment_id,actor_user_id,event_type,details)
      values(p_job_id,v_assignment,(select auth.uid()),'restaurant_offer_created',
        jsonb_build_object('distance_km',v_courier.distance_km,'eta_minutes',v_courier.eta_minutes));
      v_count:=v_count+1;
    end if;
  end loop;
  update public.marsoul_jobs set status=case when v_count>0 then 'dispatching' else 'ready' end,
    dispatch_requested_at=now(),updated_at=now() where id=p_job_id;
  return jsonb_build_object('status',case when v_count>0 then 'offers_sent' else 'no_couriers_available' end,
    'offers_sent',v_count,'job_id',p_job_id);
end;
$$;

create or replace function public.marsoul_courier_propose_price(
  p_assignment_id uuid,p_proposed_fee_egp numeric,p_reason text
) returns jsonb language plpgsql security definer set search_path=''
as $$
declare
  v_user uuid := (select auth.uid());
  v_a public.marsoul_delivery_assignments%rowtype;
  v_j public.marsoul_jobs%rowtype;
  v_max numeric;
begin
  select * into v_a from public.marsoul_delivery_assignments
  where id=p_assignment_id and courier_user_id=v_user for update;
  if v_a.id is null or v_a.status<>'offered' or v_a.expires_at<=now() then
    raise exception 'العرض غير متاح أو انتهت مهلة الرد';
  end if;
  select * into v_j from public.marsoul_jobs where id=v_a.job_id for update;
  select numeric_value into v_max from public.marsoul_settings where setting_key='courier_price_increase_max_percent';
  v_max:=coalesce(v_max,30);
  if p_proposed_fee_egp<=v_j.delivery_fee_egp
     or p_proposed_fee_egp>v_j.delivery_fee_egp*(1+v_max/100)
     or length(trim(coalesce(p_reason,'')))<5 then
    raise exception 'السعر المقترح يجب أن يكون أعلى من المعروض وبحد أقصى % مع توضيح السبب',v_max;
  end if;
  update public.marsoul_delivery_assignments set status='price_change_requested',
    courier_proposed_fee_egp=round(p_proposed_fee_egp,2),courier_price_reason=left(trim(p_reason),300),
    updated_at=now() where id=v_a.id;
  insert into public.marsoul_delivery_events(job_id,assignment_id,actor_user_id,event_type,details)
  values(v_j.id,v_a.id,v_user,'courier_price_change_requested',
    jsonb_build_object('base_fee_egp',v_j.delivery_fee_egp,'proposed_fee_egp',round(p_proposed_fee_egp,2),'reason',left(trim(p_reason),300)));
  return jsonb_build_object('status','price_change_requested','proposed_fee_egp',round(p_proposed_fee_egp,2));
end;
$$;

create or replace function public.marsoul_restaurant_list_dispatches(p_restaurant_organization_id uuid)
returns table(job_id uuid,source_request_id uuid,job_kind text,title text,pickup_city text,pickup_area text,
  dropoff_city text,dropoff_area text,delivery_fee_egp numeric,restaurant_approved_fee_egp numeric,
  status text,ready_at timestamptz,assignment_id uuid,courier_name text,assignment_status text,
  pickup_distance_km numeric,pickup_eta_minutes integer,courier_proposed_fee_egp numeric,courier_price_reason text,
  food_order_request_id uuid,created_at timestamptz)
language plpgsql stable security definer set search_path=''
as $$
declare v_speed numeric;
begin
  if not private.has_org_role(p_restaurant_organization_id,array['owner','admin','manager']) then
    raise exception 'Restaurant manager access required' using errcode='42501';
  end if;
  select numeric_value into v_speed from public.marsoul_settings where setting_key='courier_eta_average_speed_kmh';
  v_speed:=greatest(5,coalesce(v_speed,20));
  return query
  select j.id,j.source_request_id,j.job_kind,r.title,j.pickup_city,j.pickup_area,j.dropoff_city,j.dropoff_area,
    j.delivery_fee_egp,j.restaurant_approved_fee_egp,j.status,j.ready_at,a.id,p.display_name,a.status,
    case when j.pickup_latitude is null or s.last_seen_at<=now()-interval '90 seconds' then null else
      round((2*6371*asin(sqrt(least(1,
        power(sin(radians((s.latitude-j.pickup_latitude)/2)),2)
        +cos(radians(j.pickup_latitude))*cos(radians(s.latitude))
        *power(sin(radians((s.longitude-j.pickup_longitude)/2)),2)
      ))))::numeric,2) end,
    case when j.pickup_latitude is null or s.last_seen_at<=now()-interval '90 seconds' then null else
      greatest(1,ceil((2*6371*asin(sqrt(least(1,
        power(sin(radians((s.latitude-j.pickup_latitude)/2)),2)
        +cos(radians(j.pickup_latitude))*cos(radians(s.latitude))
        *power(sin(radians((s.longitude-j.pickup_longitude)/2)),2)
      ))))*1.3/v_speed*60)::integer) end,
    a.courier_proposed_fee_egp,a.courier_price_reason,j.food_order_request_id,j.created_at
  from public.marsoul_jobs j
  join public.service_requests r on r.id=j.source_request_id
  left join public.marsoul_delivery_assignments a on a.job_id=j.id
    and a.status in ('offered','price_change_requested','accepted','heading_to_pickup','picked_up','heading_to_customer')
  left join public.marsoul_courier_profiles p on p.user_id=a.courier_user_id
  left join public.marsoul_courier_presence s on s.courier_user_id=a.courier_user_id
  where j.restaurant_organization_id=p_restaurant_organization_id
  order by j.created_at desc,
    case when s.last_seen_at>now()-interval '90 seconds' and j.pickup_latitude is not null then
      2*6371*asin(sqrt(least(1,power(sin(radians((s.latitude-j.pickup_latitude)/2)),2)
      +cos(radians(j.pickup_latitude))*cos(radians(s.latitude))*power(sin(radians((s.longitude-j.pickup_longitude)/2)),2)))) end asc nulls last
  limit 100;
end;
$$;

create or replace function public.marsoul_restaurant_review_price(
  p_assignment_id uuid,p_approve boolean
) returns jsonb language plpgsql security definer set search_path=''
as $$
declare
  v_a public.marsoul_delivery_assignments%rowtype;
  v_j public.marsoul_jobs%rowtype;
  v_user uuid := (select auth.uid());
begin
  select * into v_a from public.marsoul_delivery_assignments where id=p_assignment_id for update;
  if v_a.id is null or v_a.status<>'price_change_requested' then
    raise exception 'لا يوجد طلب تغيير سعر معلق';
  end if;
  select * into v_j from public.marsoul_jobs where id=v_a.job_id for update;
  if not private.has_org_role(v_j.restaurant_organization_id,array['owner','admin','manager']) then
    raise exception 'Restaurant manager access required' using errcode='42501';
  end if;

  if p_approve then
    if v_j.job_kind='restaurant_standalone' then
      update public.marsoul_jobs set delivery_fee_egp=v_a.courier_proposed_fee_egp,
        previous_approved_fee_egp=v_j.delivery_fee_egp,
        restaurant_approved_fee_egp=v_a.courier_proposed_fee_egp,
        customer_approved_fee_egp=v_a.courier_proposed_fee_egp,
        quote_valid=true,route_change_delta_fee_egp=v_a.courier_proposed_fee_egp-v_j.delivery_fee_egp,
        status='assigned',updated_at=now()
      where id=v_j.id;
      update public.marsoul_delivery_assignments set status='accepted',
        restaurant_price_decision_at=now(),restaurant_price_decision_by=v_user,
        accepted_at=now(),responded_at=now(),updated_at=now()
      where id=v_a.id;
      update public.marsoul_delivery_assignments set status='expired',
        responded_at=now(),updated_at=now()
      where job_id=v_j.id and id<>v_a.id and status in ('offered','price_change_requested');
      insert into public.marsoul_delivery_events(job_id,assignment_id,actor_user_id,event_type,details)
      values(v_j.id,v_a.id,v_user,'restaurant_approved_standalone_courier_price',
        jsonb_build_object('previous_fee_egp',v_j.delivery_fee_egp,
          'approved_fee_egp',v_a.courier_proposed_fee_egp,'customer_approval_required',false));
      return jsonb_build_object('status','assigned','fee_egp',v_a.courier_proposed_fee_egp,
        'customer_approval_required',false);
    end if;

    -- For a food order, restaurant acceptance cannot increase the customer's approved price alone.
    update public.marsoul_jobs set delivery_fee_egp=v_a.courier_proposed_fee_egp,
      previous_approved_fee_egp=v_j.delivery_fee_egp,
      restaurant_approved_fee_egp=v_a.courier_proposed_fee_egp,
      customer_approved_fee_egp=null,quote_valid=true,
      route_change_delta_fee_egp=v_a.courier_proposed_fee_egp-v_j.delivery_fee_egp,
      status='awaiting_customer_approval',updated_at=now()
    where id=v_j.id and status in ('ready','dispatching');

    update public.marsoul_delivery_assignments set
      restaurant_price_decision_at=now(),restaurant_price_decision_by=v_user,
      expires_at=now()+interval '10 minutes',updated_at=now()
    where id=v_a.id;

    update public.marsoul_delivery_assignments set status='expired',
      responded_at=now(),updated_at=now()
    where job_id=v_j.id and id<>v_a.id and status in ('offered','price_change_requested');
  else
    update public.marsoul_delivery_assignments set status='declined',responded_at=now(),
      restaurant_price_decision_at=now(),restaurant_price_decision_by=v_user,updated_at=now()
    where id=v_a.id;
    update public.marsoul_jobs set status=case when exists(
      select 1 from public.marsoul_delivery_assignments
      where job_id=v_j.id and id<>v_a.id
        and status in ('offered','price_change_requested') and expires_at>now()
    ) then 'dispatching' else 'ready' end,updated_at=now()
    where id=v_j.id;
  end if;

  insert into public.marsoul_delivery_events(job_id,assignment_id,actor_user_id,event_type,details)
  values(v_j.id,v_a.id,v_user,
    case when p_approve then 'restaurant_approved_courier_price_pending_customer' else 'restaurant_rejected_courier_price' end,
    jsonb_build_object('previous_fee_egp',v_j.delivery_fee_egp,
      'proposed_fee_egp',v_a.courier_proposed_fee_egp,
      'customer_approval_required',p_approve));
  return jsonb_build_object(
    'status',case when p_approve then 'awaiting_customer_approval' else 'rejected' end,
    'fee_egp',case when p_approve then v_a.courier_proposed_fee_egp else v_j.delivery_fee_egp end,
    'customer_approval_required',p_approve
  );
end;
$$;

create or replace function public.marsoul_restaurant_dispatch_status_for_order(p_food_order_request_id uuid)
returns jsonb language plpgsql stable security definer set search_path=''
as $$
declare v_org uuid; v_job uuid;
begin
  select targeted_provider_organization_id into v_org from public.service_requests
  where id=p_food_order_request_id and request_type='food_order';
  if v_org is null or not private.has_org_role(v_org,array['owner','admin','manager']) then
    raise exception 'Restaurant manager access required' using errcode='42501';
  end if;
  select id into v_job from public.marsoul_jobs where food_order_request_id=p_food_order_request_id
  order by created_at desc limit 1;
  if v_job is null then return jsonb_build_object('status','not_requested'); end if;
  return (select to_jsonb(x) from public.marsoul_restaurant_list_dispatches(v_org) x where x.job_id=v_job limit 1);
end;
$$;

grant execute on function public.marsoul_restaurant_nearby_couriers(uuid) to authenticated;
grant execute on function public.marsoul_restaurant_create_job(uuid,text,uuid,text,text,text,text,double precision,double precision,text,text,text,double precision,double precision,text,text,uuid,timestamptz) to authenticated;
grant execute on function public.marsoul_restaurant_dispatch_job(uuid) to authenticated;
grant execute on function public.marsoul_courier_propose_price(uuid,numeric,text) to authenticated;
grant execute on function public.marsoul_restaurant_list_dispatches(uuid) to authenticated;
grant execute on function public.marsoul_restaurant_review_price(uuid,boolean) to authenticated;
grant execute on function public.marsoul_restaurant_dispatch_status_for_order(uuid) to authenticated;

revoke all on function public.marsoul_restaurant_nearby_couriers(uuid) from public,anon;
revoke all on function public.marsoul_restaurant_create_job(uuid,text,uuid,text,text,text,text,double precision,double precision,text,text,text,double precision,double precision,text,text,uuid,timestamptz) from public,anon;
revoke all on function public.marsoul_restaurant_dispatch_job(uuid) from public,anon;
revoke all on function public.marsoul_courier_propose_price(uuid,numeric,text) from public,anon;
revoke all on function public.marsoul_restaurant_list_dispatches(uuid) from public,anon;
revoke all on function public.marsoul_restaurant_review_price(uuid,boolean) from public,anon;
revoke all on function public.marsoul_restaurant_dispatch_status_for_order(uuid) from public,anon;


create or replace function public.marsoul_admin_save_zone_tariff(
  p_version integer,p_city text,p_pickup_area text,p_dropoff_area text,p_label text,p_fee_egp numeric
) returns uuid language plpgsql security definer set search_path=''
as $$
declare v_id uuid;
begin
  if not private.is_platform_admin() then raise exception 'Platform admin access required' using errcode='42501'; end if;
  if p_version<=0 or length(trim(coalesce(p_city,'')))<2 or length(trim(coalesce(p_pickup_area,'')))<2
     or length(trim(coalesce(p_dropoff_area,'')))<2 or length(trim(coalesce(p_label,'')))<2
     or p_fee_egp<0 then raise exception 'بيانات تعريفة المناطق غير صحيحة'; end if;
  update public.marsoul_zone_tariffs set is_active=false
  where lower(trim(city))=lower(trim(p_city))
    and lower(trim(pickup_area))=lower(trim(p_pickup_area))
    and lower(trim(dropoff_area))=lower(trim(p_dropoff_area))
    and is_active;
  insert into public.marsoul_zone_tariffs(version,city,pickup_area,dropoff_area,label,fee_egp,created_by)
  values(p_version,trim(p_city),trim(p_pickup_area),trim(p_dropoff_area),trim(p_label),p_fee_egp,(select auth.uid()))
  returning id into v_id;
  return v_id;
end;
$$;

create or replace function public.marsoul_restaurant_list_zone_tariffs(
  p_restaurant_organization_id uuid,p_city text,p_pickup_area text,p_dropoff_area text
) returns table(tariff_id uuid,label text,fee_egp numeric,version integer)
language plpgsql stable security definer set search_path=''
as $$
begin
  if not private.has_org_role(p_restaurant_organization_id,array['owner','admin','manager']) then
    raise exception 'Restaurant manager access required' using errcode='42501';
  end if;
  return query select t.id,t.label,t.fee_egp,t.version
  from public.marsoul_zone_tariffs t
  where t.is_active and lower(trim(t.city))=lower(trim(p_city))
    and lower(trim(t.pickup_area))=lower(trim(p_pickup_area))
    and lower(trim(t.dropoff_area))=lower(trim(p_dropoff_area))
  order by t.fee_egp,t.version desc;
end;
$$;


-- Customer must explicitly accept a courier-proposed price before the assignment is accepted.
create or replace function public.marsoul_customer_approve_fee(p_job_id uuid,p_approved_fee_egp numeric)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare
  v_job public.marsoul_jobs%rowtype;
  v_user uuid := (select auth.uid());
  v_assignment public.marsoul_delivery_assignments%rowtype;
  v_dispatch jsonb;
begin
  if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
  select * into v_job from public.marsoul_jobs
  where id=p_job_id and customer_user_id=v_user for update;
  if v_job.id is null then raise exception 'Delivery quote not found' using errcode='42501'; end if;
  if v_job.status<>'awaiting_customer_approval' then
    return jsonb_build_object('status',v_job.status);
  end if;
  if not v_job.quote_valid then raise exception 'تم تغيير مسار التوصيل؛ انتظر إعادة احتساب السعر'; end if;
  if p_approved_fee_egp is distinct from v_job.delivery_fee_egp then
    raise exception 'يجب الموافقة على قيمة عرض التوصيل المعروض بالكامل';
  end if;

  select * into v_assignment from public.marsoul_delivery_assignments
  where job_id=p_job_id and status='price_change_requested'
    and restaurant_price_decision_at is not null
    and restaurant_price_decision_by is not null
  order by restaurant_price_decision_at desc
  limit 1 for update;

  if v_assignment.id is not null then
    if v_assignment.expires_at<=now() then
      raise exception 'انتهت مهلة عرض المندوب؛ اطلب عرضًا جديدًا من المطعم';
    end if;
    update public.marsoul_delivery_assignments set status='accepted',
      accepted_at=now(),responded_at=now(),updated_at=now()
    where id=v_assignment.id;
    update public.marsoul_jobs set customer_approved_fee_egp=p_approved_fee_egp,
      status='assigned',updated_at=now() where id=p_job_id;
    insert into public.marsoul_delivery_events(job_id,assignment_id,actor_user_id,event_type,details)
    values(p_job_id,v_assignment.id,v_user,'customer_approved_courier_price',
      jsonb_build_object('approved_fee_egp',p_approved_fee_egp,'courier_user_id',v_assignment.courier_user_id));
    return jsonb_build_object('status','assigned','approved_fee_egp',p_approved_fee_egp);
  end if;

  update public.marsoul_jobs set customer_approved_fee_egp=p_approved_fee_egp,
    status='ready',updated_at=now() where id=p_job_id;
  insert into public.marsoul_delivery_events(job_id,actor_user_id,event_type,details)
  values(p_job_id,v_user,'customer_fee_approved',jsonb_build_object('approved_fee_egp',p_approved_fee_egp));
  if v_job.restaurant_organization_id is not null then
    v_dispatch:=public.marsoul_restaurant_dispatch_job(p_job_id);
  else
    v_dispatch:=public.marsoul_auto_dispatch_approved_job(p_job_id);
  end if;
  return jsonb_build_object('status',coalesce(v_dispatch->>'status','ready'),
    'approved_fee_egp',p_approved_fee_egp,
    'offers_created',coalesce((v_dispatch->>'offers_created')::integer,(v_dispatch->>'offers_sent')::integer,0),
    'dispatch',v_dispatch);
end;
$$;

-- Include the courier's proposed amount and reason in the customer approval quote.
drop function if exists public.marsoul_customer_list_pending_fees();
create function public.marsoul_customer_list_pending_fees()
returns table(
  job_id uuid,source_request_id uuid,trip_type text,road_distance_km numeric,
  delivery_fee_egp numeric,previous_approved_fee_egp numeric,route_change_delta_fee_egp numeric,
  pickup_city text,pickup_address text,dropoff_city text,dropoff_address text,created_at timestamptz,
  courier_price_reason text,courier_proposed_fee_egp numeric
)
language sql stable security definer set search_path=''
as $$
  select j.id,j.source_request_id,j.trip_type,j.road_distance_km,j.delivery_fee_egp,
    j.previous_approved_fee_egp,j.route_change_delta_fee_egp,
    j.pickup_city,j.pickup_address,j.dropoff_city,j.dropoff_address,j.created_at,
    a.courier_price_reason,a.courier_proposed_fee_egp
  from public.marsoul_jobs j
  left join lateral (
    select da.courier_price_reason,da.courier_proposed_fee_egp
    from public.marsoul_delivery_assignments da
    where da.job_id=j.id and da.status='price_change_requested'
      and da.restaurant_price_decision_at is not null
      and da.restaurant_price_decision_by is not null
    order by da.restaurant_price_decision_at desc
    limit 1
  ) a on true
  where j.customer_user_id=(select auth.uid())
    and j.status='awaiting_customer_approval' and j.quote_valid
  order by j.created_at desc limit 50;
$$;
revoke all on function public.marsoul_customer_list_pending_fees() from public,anon;
grant execute on function public.marsoul_customer_list_pending_fees() to authenticated;

grant execute on function public.marsoul_admin_save_zone_tariff(integer,text,text,text,text,numeric) to authenticated;
grant execute on function public.marsoul_restaurant_list_zone_tariffs(uuid,text,text,text) to authenticated;
revoke all on function public.marsoul_admin_save_zone_tariff(integer,text,text,text,text,numeric) from public,anon;
revoke all on function public.marsoul_restaurant_list_zone_tariffs(uuid,text,text,text) from public,anon;


create or replace function public.marsoul_expire_other_offers_after_accept()
returns trigger language plpgsql security definer set search_path=''
as $$
begin
  if new.status='accepted' and old.status is distinct from 'accepted' then
    update public.marsoul_delivery_assignments
      set status='expired',responded_at=now(),updated_at=now()
    where job_id=new.job_id and id<>new.id and status in ('offered','price_change_requested');
  end if;
  return new;
end;
$$;
drop trigger if exists marsoul_expire_other_offers_after_accept on public.marsoul_delivery_assignments;
create trigger marsoul_expire_other_offers_after_accept
after update of status on public.marsoul_delivery_assignments
for each row execute function public.marsoul_expire_other_offers_after_accept();
revoke all on function public.marsoul_expire_other_offers_after_accept() from public,anon,authenticated;


-- Preserve the restaurant owner for standalone delivery requests; the COD snapshot trigger
-- must clear food-order COD only, not the restaurant tenant that owns the standalone task.
create or replace function public.marsoul_capture_cod_snapshot()
returns trigger
language plpgsql
security definer
set search_path=''
as $$
declare
  v_food_request_id uuid;
  v_restaurant_count integer;
  v_restaurant_id uuid;
  v_total numeric(12,2);
begin
  select case when parent.request_type='food_order' then parent.id else null end
    into v_food_request_id
  from public.service_requests delivery
  left join public.service_requests parent on parent.id=delivery.parent_request_id
  where delivery.id=new.source_request_id;

  if v_food_request_id is null then
    new.food_order_request_id:=null;
    new.cod_order_total_egp:=0;
    new.cod_snapshot_at:=null;
    return new;
  end if;

  select count(distinct restaurant_organization_id),
         (array_agg(distinct restaurant_organization_id))[1],
         coalesce(sum(line_total_egp),0)::numeric(12,2)
    into v_restaurant_count,v_restaurant_id,v_total
  from public.restaurant_order_items
  where request_id=v_food_request_id;

  if v_restaurant_count<>1 or v_total<=0 then
    raise exception 'طلب الطعام غير مكتمل أو مرتبط بأكثر من مطعم؛ لا يمكن إنشاء تحصيل COD';
  end if;

  new.food_order_request_id:=v_food_request_id;
  new.restaurant_organization_id:=v_restaurant_id;
  new.cod_order_total_egp:=v_total;
  new.cod_snapshot_at:=now();
  return new;
end;
$$;
revoke all on function public.marsoul_capture_cod_snapshot() from public,anon,authenticated;


-- Courier offer payload includes the pickup GPS estimate and the state/value of any price proposal.
drop function if exists public.marsoul_list_my_offers();
create function public.marsoul_list_my_offers()
returns table(
  assignment_id uuid,job_id uuid,trip_type text,road_distance_km numeric,
  delivery_fee_egp numeric,courier_estimated_net_egp numeric,
  pickup_city text,dropoff_city text,ready_at timestamptz,offered_at timestamptz,expires_at timestamptz,status text,
  pickup_distance_km numeric,pickup_eta_minutes integer,courier_proposed_fee_egp numeric,courier_price_reason text,
  restaurant_price_decision_at timestamptz
) language sql stable security definer set search_path=''
as $$
  select a.id,j.id,j.trip_type,j.road_distance_km,j.delivery_fee_egp,
    round(j.delivery_fee_egp*0.85,2) + coalesce((select numeric_value from public.marsoul_settings where setting_key='courier_incentive_per_delivered_order_egp'),4),
    j.pickup_city,j.dropoff_city,j.ready_at,a.offered_at,a.expires_at,a.status,
    a.pickup_distance_km,a.pickup_eta_minutes,a.courier_proposed_fee_egp,a.courier_price_reason,a.restaurant_price_decision_at
  from public.marsoul_delivery_assignments a join public.marsoul_jobs j on j.id=a.job_id
  where a.courier_user_id=(select auth.uid())
    and (a.status <> 'offered' or a.expires_at > now())
  order by a.offered_at desc limit 50;
$$;
revoke all on function public.marsoul_list_my_offers() from public,anon;
grant execute on function public.marsoul_list_my_offers() to authenticated;


-- Expose the courier's stated reason and the restaurant-approved proposed fee to the customer.
drop function if exists public.marsoul_customer_list_pending_fees();
create function public.marsoul_customer_list_pending_fees()
returns table(job_id uuid,source_request_id uuid,trip_type text,road_distance_km numeric,
  delivery_fee_egp numeric,previous_approved_fee_egp numeric,route_change_delta_fee_egp numeric,
  pickup_city text,pickup_address text,dropoff_city text,dropoff_address text,created_at timestamptz,
  courier_price_reason text,courier_proposed_fee_egp numeric)
language sql stable security definer set search_path=''
as $$
  select j.id,j.source_request_id,j.trip_type,j.road_distance_km,j.delivery_fee_egp,
    j.previous_approved_fee_egp,j.route_change_delta_fee_egp,
    j.pickup_city,j.pickup_address,j.dropoff_city,j.dropoff_address,j.created_at,
    a.courier_price_reason,a.courier_proposed_fee_egp
  from public.marsoul_jobs j
  left join lateral (
    select x.courier_price_reason,x.courier_proposed_fee_egp
    from public.marsoul_delivery_assignments x
    where x.job_id=j.id and x.status='price_change_requested'
      and x.restaurant_price_decision_at is not null
    order by x.restaurant_price_decision_at desc limit 1
  ) a on true
  where j.customer_user_id=(select auth.uid())
    and j.status='awaiting_customer_approval' and j.quote_valid
  order by j.created_at desc limit 50;
$$;
revoke all on function public.marsoul_customer_list_pending_fees() from public,anon;
grant execute on function public.marsoul_customer_list_pending_fees() to authenticated;


-- Do not expose a handoff code until the courier has actually picked up the parcel/order.
create or replace function public.marsoul_customer_issue_delivery_code(p_job_id uuid)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare
  v_user uuid := (select auth.uid());
  v_job public.marsoul_jobs%rowtype;
  v_code text;
  v_random bytea;
begin
  if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
  select * into v_job from public.marsoul_jobs
   where id=p_job_id and customer_user_id=v_user for update;
  if v_job.id is null then raise exception 'Delivery task not found' using errcode='42501'; end if;
  if v_job.status<>'picked_up' then
    raise exception 'رمز التسليم سيظهر بعد أن يؤكد المندوب استلام الطلب من المطعم';
  end if;
  if v_job.customer_delivery_confirmed_at is not null then
    raise exception 'تم تأكيد التسليم بالفعل';
  end if;
  if v_job.delivery_proof_issued_at is not null and v_job.delivery_proof_issued_at > now()-interval '60 seconds' then
    raise exception 'انتظر دقيقة قبل إصدار رمز جديد';
  end if;
  v_random:=extensions.gen_random_bytes(4);
  v_code:=lpad(
    (
      (
        get_byte(v_random,0)::bigint*16777216
        +get_byte(v_random,1)::bigint*65536
        +get_byte(v_random,2)::bigint*256
        +get_byte(v_random,3)::bigint
      )%1000000
    )::text,
    6,
    '0'
  );
  update public.marsoul_jobs
    set delivery_proof_code_hash=extensions.crypt(v_code,extensions.gen_salt('bf',10)),
        delivery_proof_issued_at=now(),delivery_proof_attempts=0,updated_at=now()
  where id=p_job_id;
  insert into public.marsoul_delivery_events(job_id,actor_user_id,event_type)
  values(p_job_id,v_user,'customer_delivery_code_issued');
  return jsonb_build_object('delivery_code',v_code,'expires_in_seconds',600);
end;
$$;
revoke all on function public.marsoul_customer_issue_delivery_code(uuid) from public,anon;
grant execute on function public.marsoul_customer_issue_delivery_code(uuid) to authenticated;


-- Customer approval is the final dispatch gate. Once the customer approves the exact
-- current quote, immediately create courier offers for either restaurant food orders
-- or ordinary customer-created Marsoul jobs.
create or replace function public.marsoul_customer_approve_fee(
  p_job_id uuid,p_approved_fee_egp numeric
) returns jsonb
language plpgsql security definer set search_path=''
as $$
declare
  v_job public.marsoul_jobs%rowtype;
  v_user uuid:=(select auth.uid());
  v_dispatch jsonb;
  v_assignment uuid;
begin
  if v_user is null then
    raise exception 'Authentication required' using errcode='42501';
  end if;
  select * into v_job from public.marsoul_jobs
  where id=p_job_id and customer_user_id=v_user for update;
  if v_job.id is null then
    raise exception 'Delivery quote not found' using errcode='42501';
  end if;
  if v_job.status<>'awaiting_customer_approval' then
    return jsonb_build_object('status',v_job.status);
  end if;
  if not v_job.quote_valid then
    raise exception 'تم تغيير مسار التوصيل؛ انتظر إعادة احتساب السعر';
  end if;
  if p_approved_fee_egp is distinct from v_job.delivery_fee_egp then
    raise exception 'يجب الموافقة على قيمة عرض التوصيل المعروض بالكامل';
  end if;

  update public.marsoul_jobs
  set customer_approved_fee_egp=p_approved_fee_egp,status='ready',updated_at=now()
  where id=p_job_id;
  insert into public.marsoul_delivery_events(job_id,actor_user_id,event_type,details)
  values(p_job_id,v_user,'customer_fee_approved',
    jsonb_build_object('approved_fee_egp',p_approved_fee_egp));

  if v_job.restaurant_organization_id is not null then
    -- If this approval completes a courier price negotiation, release that exact
    -- courier instead of skipping their pending price-change assignment during redispatch.
    select a.id into v_assignment
    from public.marsoul_delivery_assignments a
    where a.job_id=p_job_id
      and a.status='price_change_requested'
      and a.courier_proposed_fee_egp=p_approved_fee_egp
      and a.restaurant_price_decision_at is not null
      and a.restaurant_price_decision_by is not null
    order by a.restaurant_price_decision_at desc
    limit 1;
    if v_assignment is not null then
      perform 1 from public.marsoul_delivery_assignments
      where id=v_assignment for update;
      update public.marsoul_delivery_assignments
      set status='accepted',accepted_at=now(),responded_at=now(),updated_at=now()
      where id=v_assignment;
      update public.marsoul_delivery_assignments
      set status='expired',responded_at=now(),updated_at=now()
      where job_id=p_job_id and id<>v_assignment
        and status in ('offered','price_change_requested');
      update public.marsoul_jobs set status='assigned',updated_at=now()
      where id=p_job_id;
      insert into public.marsoul_delivery_events(job_id,assignment_id,actor_user_id,event_type,details)
      values(p_job_id,v_assignment,v_user,'customer_approved_courier_price',
        jsonb_build_object('approved_fee_egp',p_approved_fee_egp));
      return jsonb_build_object('status','assigned','fee_egp',p_approved_fee_egp,
        'assignment_id',v_assignment,'customer_approval_required',false);
    end if;
    v_dispatch:=public.marsoul_restaurant_dispatch_job(p_job_id);
  else
    v_dispatch:=public.marsoul_auto_dispatch_approved_job(p_job_id);
  end if;
  return v_dispatch;
end;
$$;


-- Expose the pending courier price proposal to the customer approval screen.
-- Keep the original quote fields and append the courier's reason and proposed amount.
drop function public.marsoul_customer_list_pending_fees();
create function public.marsoul_customer_list_pending_fees()
returns table(
  job_id uuid,source_request_id uuid,trip_type text,road_distance_km numeric,
  delivery_fee_egp numeric,previous_approved_fee_egp numeric,route_change_delta_fee_egp numeric,
  pickup_city text,pickup_address text,dropoff_city text,dropoff_address text,created_at timestamptz,
  courier_price_reason text,courier_proposed_fee_egp numeric
)
language sql stable security definer set search_path=''
as $$
  select j.id,j.source_request_id,j.trip_type,j.road_distance_km,j.delivery_fee_egp,
    j.previous_approved_fee_egp,j.route_change_delta_fee_egp,
    j.pickup_city,j.pickup_address,j.dropoff_city,j.dropoff_address,j.created_at,
    proposal.courier_price_reason,proposal.courier_proposed_fee_egp
  from public.marsoul_jobs j
  left join lateral (
    select a.courier_price_reason,a.courier_proposed_fee_egp
    from public.marsoul_delivery_assignments a
    where a.job_id=j.id and a.status='price_change_requested'
    order by a.created_at desc limit 1
  ) proposal on true
  where j.customer_user_id=(select auth.uid())
    and j.status='awaiting_customer_approval' and j.quote_valid
  order by j.created_at desc limit 50;
$$;
revoke all on function public.marsoul_customer_list_pending_fees() from public,anon;
grant execute on function public.marsoul_customer_list_pending_fees() to authenticated;
