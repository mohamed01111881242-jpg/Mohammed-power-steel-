-- Marsoul independent courier lane.
-- This migration is intentionally isolated from platform_courier_* and delivery_courier_*.
-- It is not applied to production by this PR.

create table public.marsoul_courier_profiles (
  user_id uuid primary key references auth.users(id) on delete cascade,
  display_name text not null check (length(trim(display_name)) >= 3),
  phone text not null check (length(trim(phone)) >= 7),
  vehicle_type text not null default '',
  service_cities text[] not null default '{}',
  approval_status text not null default 'pending'
    check (approval_status in ('pending','approved','suspended','rejected')),
  reviewed_by uuid references auth.users(id),
  reviewed_at timestamptz,
  review_note text not null default '',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table public.marsoul_courier_presence (
  courier_user_id uuid primary key references public.marsoul_courier_profiles(user_id) on delete cascade,
  is_available boolean not null default false,
  latitude double precision,
  longitude double precision,
  city text,
  location_permission text not null default 'unknown'
    check (location_permission in ('unknown','granted','denied','disabled')),
  last_seen_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check ((latitude is null) = (longitude is null)),
  check (latitude is null or latitude between -90 and 90),
  check (longitude is null or longitude between -180 and 180)
);

create table public.marsoul_pricing_rules (
  id uuid primary key default gen_random_uuid(),
  version integer not null unique check (version > 0),
  trip_type text not null check (trip_type in ('intra_city','inter_city')),
  base_fee_egp numeric(12,2) not null default 0 check (base_fee_egp >= 0),
  price_per_km_egp numeric(12,2) not null check (price_per_km_egp >= 0),
  minimum_fee_egp numeric(12,2) not null default 0 check (minimum_fee_egp >= 0),
  effective_from timestamptz not null,
  effective_until timestamptz,
  is_active boolean not null default true,
  created_by uuid references auth.users(id),
  created_at timestamptz not null default now(),
  check (effective_until is null or effective_until > effective_from)
);

create table public.marsoul_settings (
  setting_key text primary key,
  numeric_value numeric(12,2) not null check (numeric_value >= 0),
  updated_by uuid references auth.users(id),
  updated_at timestamptz not null default now()
);

insert into public.marsoul_pricing_rules
  (version,trip_type,base_fee_egp,price_per_km_egp,minimum_fee_egp,effective_from)
values
  (1,'intra_city',0,8,0,now()),
  (2,'inter_city',0,12,0,now());

insert into public.marsoul_settings(setting_key,numeric_value)
values ('courier_incentive_per_delivered_order_egp',4);

create table public.marsoul_jobs (
  id uuid primary key default gen_random_uuid(),
  source_request_id uuid not null unique references public.service_requests(id) on delete restrict,
  trip_type text not null check (trip_type in ('intra_city','inter_city')),
  road_distance_km numeric(10,2) not null check (road_distance_km > 0),
  pricing_rule_id uuid not null references public.marsoul_pricing_rules(id),
  delivery_fee_egp numeric(12,2) not null check (delivery_fee_egp >= 0),
  customer_user_id uuid not null references auth.users(id) on delete restrict,
  customer_approved_fee_egp numeric(12,2) check (customer_approved_fee_egp is null or customer_approved_fee_egp >= 0),
  previous_approved_fee_egp numeric(12,2),
  previous_approved_distance_km numeric(10,2),
  route_change_delta_fee_egp numeric(12,2) not null default 0,
  quote_valid boolean not null default false,
  pickup_city text not null,
  pickup_address text not null,
  pickup_latitude double precision,
  pickup_longitude double precision,
  dropoff_city text not null,
  dropoff_address text not null,
  dropoff_latitude double precision,
  dropoff_longitude double precision,
  status text not null default 'awaiting_customer_approval'
    check (status in ('awaiting_customer_approval','ready','dispatching','assigned','picked_up','delivered','cancelled','failed')),
  created_by uuid not null references auth.users(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check ((pickup_latitude is null) = (pickup_longitude is null)),
  check ((dropoff_latitude is null) = (dropoff_longitude is null)),
  check (pickup_latitude is null or pickup_latitude between -90 and 90),
  check (pickup_longitude is null or pickup_longitude between -180 and 180),
  check (dropoff_latitude is null or dropoff_latitude between -90 and 90),
  check (dropoff_longitude is null or dropoff_longitude between -180 and 180),
  check (customer_approved_fee_egp is null or customer_approved_fee_egp = delivery_fee_egp)
);

create or replace function public.marsoul_guard_customer_route_change()
returns trigger language plpgsql security definer set search_path=''
as $marsoul$
begin
  if old.trip_type is distinct from new.trip_type
     or old.pickup_address is distinct from new.pickup_address
     or old.pickup_latitude is distinct from new.pickup_latitude
     or old.pickup_longitude is distinct from new.pickup_longitude
     or old.dropoff_address is distinct from new.dropoff_address
     or old.dropoff_latitude is distinct from new.dropoff_latitude
     or old.dropoff_longitude is distinct from new.dropoff_longitude then
    if exists(
      select 1 from public.marsoul_jobs j
      where j.source_request_id=new.delivery_request_id
        and j.status in ('dispatching','assigned','picked_up','delivered')
    ) then
      raise exception 'لا يمكن تغيير العنوان بعد إرسال عرض مرسول أو قبول المهمة';
    end if;
    update public.marsoul_jobs
      set previous_approved_fee_egp=coalesce(customer_approved_fee_egp,previous_approved_fee_egp),
        previous_approved_distance_km=road_distance_km,customer_approved_fee_egp=null,
        quote_valid=false,status='awaiting_customer_approval',updated_at=now()
    where source_request_id=new.delivery_request_id
      and status in ('awaiting_customer_approval','ready');
  end if;
  return new;
end;
$marsoul$;

create trigger marsoul_guard_customer_route_change
before update on public.delivery_route_details
for each row execute function public.marsoul_guard_customer_route_change();

revoke all on function public.marsoul_guard_customer_route_change() from public,anon,authenticated;

create table public.marsoul_delivery_assignments (
  id uuid primary key default gen_random_uuid(),
  job_id uuid not null references public.marsoul_jobs(id) on delete restrict,
  courier_user_id uuid not null references public.marsoul_courier_profiles(user_id) on delete restrict,
  status text not null default 'offered'
    check (status in ('offered','accepted','declined','expired','heading_to_pickup','picked_up','heading_to_customer','delivered','cancelled','failed')),
  offered_at timestamptz not null default now(),
  expires_at timestamptz not null default (now() + interval '45 seconds'),
  responded_at timestamptz,
  accepted_at timestamptz,
  picked_up_at timestamptz,
  delivered_at timestamptz,
  updated_at timestamptz not null default now()
);

create unique index marsoul_one_live_assignment_per_job
  on public.marsoul_delivery_assignments(job_id)
  where status in ('accepted','heading_to_pickup','picked_up','heading_to_customer');

create unique index marsoul_one_live_offer_per_job_courier
  on public.marsoul_delivery_assignments(job_id,courier_user_id)
  where status in ('offered','accepted','heading_to_pickup','picked_up','heading_to_customer');

create index marsoul_assignments_courier_active
  on public.marsoul_delivery_assignments(courier_user_id,status,offered_at desc);

create table public.marsoul_delivery_events (
  id uuid primary key default gen_random_uuid(),
  job_id uuid not null references public.marsoul_jobs(id) on delete restrict,
  assignment_id uuid references public.marsoul_delivery_assignments(id) on delete restrict,
  actor_user_id uuid references auth.users(id),
  event_type text not null,
  details jsonb not null default '{}',
  created_at timestamptz not null default now()
);

create table public.marsoul_courier_wallet_ledger (
  id uuid primary key default gen_random_uuid(),
  courier_user_id uuid not null references public.marsoul_courier_profiles(user_id) on delete restrict,
  job_id uuid references public.marsoul_jobs(id) on delete restrict,
  account_type text not null check (account_type in ('custody','collection_due','earnings')),
  entry_type text not null check (entry_type in ('delivery_earning','platform_share','incentive','custody_received','custody_returned','collection_due','collection_remitted','adjustment','payout')),
  amount_egp numeric(12,2) not null check (amount_egp <> 0),
  idempotency_key text not null unique,
  description text not null default '',
  created_at timestamptz not null default now()
);

create index marsoul_wallet_courier_created
  on public.marsoul_courier_wallet_ledger(courier_user_id,created_at desc);

create table public.marsoul_platform_wallet_ledger (
  id uuid primary key default gen_random_uuid(),
  job_id uuid references public.marsoul_jobs(id) on delete restrict,
  entry_type text not null check (entry_type in ('delivery_share','adjustment')),
  amount_egp numeric(12,2) not null check (amount_egp <> 0),
  idempotency_key text not null unique,
  description text not null default '',
  created_at timestamptz not null default now()
);

create table public.marsoul_courier_payout_requests (
  id uuid primary key default gen_random_uuid(),
  courier_user_id uuid not null references public.marsoul_courier_profiles(user_id) on delete restrict,
  amount_egp numeric(12,2) not null check (amount_egp > 0),
  payout_method text not null check (payout_method in ('e_wallet','instapay')),
  destination_label text not null,
  destination_reference text not null,
  status text not null default 'pending'
    check (status in ('pending','approved','rejected','paid')),
  review_note text not null default '',
  reviewed_by uuid references auth.users(id),
  reviewed_at timestamptz,
  paid_at timestamptz,
  created_at timestamptz not null default now()
);

create index marsoul_payout_courier_created
  on public.marsoul_courier_payout_requests(courier_user_id,created_at desc);

alter table public.marsoul_courier_profiles enable row level security;
alter table public.marsoul_courier_presence enable row level security;
alter table public.marsoul_pricing_rules enable row level security;
alter table public.marsoul_settings enable row level security;
alter table public.marsoul_jobs enable row level security;
alter table public.marsoul_delivery_assignments enable row level security;
alter table public.marsoul_delivery_events enable row level security;
alter table public.marsoul_courier_wallet_ledger enable row level security;
alter table public.marsoul_courier_payout_requests enable row level security;
alter table public.marsoul_platform_wallet_ledger enable row level security;

-- All reads and writes go through narrowly scoped RPCs; no direct table access.
revoke all on public.marsoul_courier_profiles, public.marsoul_courier_presence,
  public.marsoul_pricing_rules, public.marsoul_settings, public.marsoul_jobs,
  public.marsoul_delivery_assignments, public.marsoul_delivery_events,
  public.marsoul_courier_wallet_ledger, public.marsoul_courier_payout_requests,
  public.marsoul_platform_wallet_ledger
from anon, authenticated;

create or replace function public.marsoul_register_courier(
  p_display_name text,p_phone text,p_vehicle_type text,p_service_cities text[]
) returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_user uuid := (select auth.uid()); v_status text;
begin
  if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
  if length(trim(coalesce(p_display_name,''))) < 3 or length(trim(coalesce(p_phone,''))) < 7 then
    raise exception 'بيانات المندوب غير مكتملة';
  end if;
  insert into public.marsoul_courier_profiles(user_id,display_name,phone,vehicle_type,service_cities)
  values(v_user,trim(p_display_name),trim(p_phone),coalesce(trim(p_vehicle_type),''),coalesce(p_service_cities,'{}'))
  on conflict(user_id) do update set
    display_name=excluded.display_name,phone=excluded.phone,vehicle_type=excluded.vehicle_type,
    service_cities=excluded.service_cities,updated_at=now()
  where public.marsoul_courier_profiles.approval_status in ('pending','rejected');
  select approval_status into v_status from public.marsoul_courier_profiles where user_id=v_user;
  return jsonb_build_object('approval_status',v_status);
end;
$$;

create or replace function public.marsoul_get_my_profile()
returns table(display_name text,phone text,vehicle_type text,service_cities text[],approval_status text,is_available boolean)
language sql stable security definer set search_path=''
as $$
  select p.display_name,p.phone,p.vehicle_type,p.service_cities,p.approval_status,
    coalesce(s.is_available,false)
  from public.marsoul_courier_profiles p
  left join public.marsoul_courier_presence s on s.courier_user_id=p.user_id
  where p.user_id=(select auth.uid());
$$;

create or replace function public.marsoul_admin_review_courier(
  p_courier_user_id uuid,p_decision text,p_note text default ''
) returns void language plpgsql security definer set search_path=''
as $$
begin
  if not private.is_platform_admin() then raise exception 'Platform admin access required' using errcode='42501'; end if;
  if p_decision not in ('approved','suspended','rejected') then raise exception 'Invalid decision'; end if;
  update public.marsoul_courier_profiles
    set approval_status=p_decision,reviewed_by=(select auth.uid()),reviewed_at=now(),
        review_note=left(coalesce(p_note,''),500),updated_at=now()
  where user_id=p_courier_user_id;
  if not found then raise exception 'Courier not found'; end if;
  if p_decision <> 'approved' then
    update public.marsoul_courier_presence set is_available=false,updated_at=now()
    where courier_user_id=p_courier_user_id;
  end if;
end;
$$;

create or replace function public.marsoul_set_presence(
  p_is_available boolean,p_latitude double precision,p_longitude double precision,
  p_city text,p_location_permission text
) returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_user uuid := (select auth.uid());
begin
  if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
  if not exists(select 1 from public.marsoul_courier_profiles where user_id=v_user and approval_status='approved') then
    raise exception 'حساب المندوب غير معتمد' using errcode='42501';
  end if;
  if p_location_permission not in ('unknown','granted','denied','disabled') then raise exception 'Invalid location permission'; end if;
  if p_is_available and (p_location_permission <> 'granted' or p_latitude is null or p_longitude is null) then
    raise exception 'تفعيل الموقع ومنح الإذن مطلوب قبل استقبال المهام';
  end if;
  insert into public.marsoul_courier_presence(courier_user_id,is_available,latitude,longitude,city,location_permission,last_seen_at,updated_at)
  values(v_user,p_is_available,p_latitude,p_longitude,nullif(trim(p_city),''),p_location_permission,now(),now())
  on conflict(courier_user_id) do update set
    is_available=excluded.is_available,latitude=excluded.latitude,longitude=excluded.longitude,
    city=excluded.city,location_permission=excluded.location_permission,last_seen_at=now(),updated_at=now();
  return jsonb_build_object('is_available',p_is_available,'last_seen_at',now());
end;
$$;

create or replace function public.marsoul_admin_create_job(p_source_request_id uuid)
returns jsonb language plpgsql security definer set search_path=''
as $marsoul$
declare
  v_rule public.marsoul_pricing_rules%rowtype;
  v_fee numeric(12,2);
  v_job uuid;
  v_customer_user_id uuid;
  v_request_type text;
  v_request_status text;
  v_pickup_city text;
  v_dropoff_city text;
  v_trip_type text;
  v_road_distance_km numeric(10,2);
  v_pickup_address text;
  v_pickup_latitude double precision;
  v_pickup_longitude double precision;
  v_dropoff_address text;
  v_dropoff_latitude double precision;
  v_dropoff_longitude double precision;
begin
  if not private.is_platform_admin() then
    raise exception 'Platform admin access required' using errcode='42501';
  end if;

  -- Use the saved road route and private handoff record; never trust address or distance typed into an admin form.
  select r.request_type,r.status,coalesce(parent.created_by,r.created_by),r.city,
    d.dropoff_city,d.road_distance_meters,d.pickup_address,d.pickup_latitude,d.pickup_longitude,
    d.dropoff_address,d.dropoff_latitude,d.dropoff_longitude
  into v_request_type,v_request_status,v_customer_user_id,v_pickup_city,
    v_dropoff_city,v_road_distance_km,v_pickup_address,v_pickup_latitude,v_pickup_longitude,
    v_dropoff_address,v_dropoff_latitude,v_dropoff_longitude
  from public.service_requests r
  left join public.service_requests parent on parent.id=r.parent_request_id
  join public.delivery_route_details d on d.delivery_request_id=r.id
  where r.id=p_source_request_id
  for update of r;

  if v_request_type is distinct from 'delivery' or v_request_status is distinct from 'open'
     or v_customer_user_id is null then
    raise exception 'Only an open delivery request with an identified customer can enter Marsoul';
  end if;
  if nullif(trim(coalesce(v_pickup_city,'')),'') is null
     or nullif(trim(coalesce(v_dropoff_city,'')),'') is null
     or nullif(trim(coalesce(v_pickup_address,'')),'') is null
     or nullif(trim(coalesce(v_dropoff_address,'')),'') is null
     or v_pickup_latitude is null or v_pickup_longitude is null
     or v_dropoff_latitude is null or v_dropoff_longitude is null
     or v_road_distance_km is null or v_road_distance_km <= 0 then
    raise exception 'Saved pickup, dropoff, GPS and road distance details are required';
  end if;

  v_road_distance_km:=round(v_road_distance_km::numeric/1000,2);
  v_trip_type:=case
    when lower(trim(v_pickup_city))=lower(trim(v_dropoff_city))
      then 'intra_city'
    else 'inter_city'
  end;

  select * into v_rule from public.marsoul_pricing_rules
  where trip_type=v_trip_type and is_active and effective_from<=now()
    and (effective_until is null or effective_until>now())
  order by version desc limit 1;
  if v_rule.id is null then raise exception 'No active Marsoul pricing rule'; end if;

  v_fee:=greatest(v_rule.minimum_fee_egp,v_rule.base_fee_egp+(v_rule.price_per_km_egp*v_road_distance_km));

  insert into public.marsoul_jobs(
    source_request_id,trip_type,road_distance_km,pricing_rule_id,delivery_fee_egp,customer_user_id,
    route_change_delta_fee_egp,quote_valid,
    pickup_city,pickup_address,pickup_latitude,pickup_longitude,
    dropoff_city,dropoff_address,dropoff_latitude,dropoff_longitude,created_by,status
  ) values (
    p_source_request_id,v_trip_type,v_road_distance_km,v_rule.id,v_fee,v_customer_user_id,v_fee,true,
    trim(v_pickup_city),trim(v_pickup_address),v_pickup_latitude,v_pickup_longitude,
    trim(v_dropoff_city),trim(v_dropoff_address),v_dropoff_latitude,v_dropoff_longitude,
    (select auth.uid()),'awaiting_customer_approval'
  )
  on conflict(source_request_id) do update set
    trip_type=excluded.trip_type,road_distance_km=excluded.road_distance_km,
    pricing_rule_id=excluded.pricing_rule_id,delivery_fee_egp=excluded.delivery_fee_egp,
    customer_user_id=excluded.customer_user_id,customer_approved_fee_egp=null,
    route_change_delta_fee_egp=excluded.delivery_fee_egp-coalesce(public.marsoul_jobs.previous_approved_fee_egp,0),quote_valid=true,
    pickup_city=excluded.pickup_city,pickup_address=excluded.pickup_address,
    pickup_latitude=excluded.pickup_latitude,pickup_longitude=excluded.pickup_longitude,
    dropoff_city=excluded.dropoff_city,dropoff_address=excluded.dropoff_address,
    dropoff_latitude=excluded.dropoff_latitude,dropoff_longitude=excluded.dropoff_longitude,
    created_by=excluded.created_by,status='awaiting_customer_approval',updated_at=now()
  where public.marsoul_jobs.status='awaiting_customer_approval' and not public.marsoul_jobs.quote_valid
  returning id into v_job;

  if v_job is null then raise exception 'لا يمكن إعادة تسعير مهمة بعد بدء التوزيع'; end if;

  insert into public.marsoul_delivery_events(job_id,actor_user_id,event_type,details)
  values(v_job,(select auth.uid()),'job_created',
    jsonb_build_object('pricing_rule_version',v_rule.version,'road_distance_km',v_road_distance_km,'delivery_fee_egp',v_fee));

  return jsonb_build_object('job_id',v_job,'trip_type',v_trip_type,
    'road_distance_km',v_road_distance_km,'delivery_fee_egp',v_fee,'status','awaiting_customer_approval');
end;
$marsoul$;

create or replace function public.marsoul_customer_list_pending_fees()
returns table(job_id uuid,source_request_id uuid,trip_type text,road_distance_km numeric,
  delivery_fee_egp numeric,previous_approved_fee_egp numeric,route_change_delta_fee_egp numeric,
  pickup_city text,pickup_address text,dropoff_city text,dropoff_address text,created_at timestamptz)
language sql stable security definer set search_path=''
as $$
  select j.id,j.source_request_id,j.trip_type,j.road_distance_km,j.delivery_fee_egp,
    j.previous_approved_fee_egp,j.route_change_delta_fee_egp,
    j.pickup_city,j.pickup_address,j.dropoff_city,j.dropoff_address,j.created_at
  from public.marsoul_jobs j
  where j.customer_user_id=(select auth.uid()) and j.status='awaiting_customer_approval' and j.quote_valid
  order by j.created_at desc limit 50;
$$;

create or replace function public.marsoul_customer_approve_fee(p_job_id uuid,p_approved_fee_egp numeric)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_job public.marsoul_jobs%rowtype; v_user uuid:=(select auth.uid());
begin
  if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
  select * into v_job from public.marsoul_jobs where id=p_job_id and customer_user_id=v_user for update;
  if v_job.id is null then raise exception 'Delivery quote not found' using errcode='42501'; end if;
  if v_job.status<>'awaiting_customer_approval' then return jsonb_build_object('status',v_job.status); end if;
  if not v_job.quote_valid then raise exception 'تم تغيير مسار التوصيل؛ انتظر إعادة احتساب السعر'; end if;
  if p_approved_fee_egp is distinct from v_job.delivery_fee_egp then
    raise exception 'يجب الموافقة على قيمة عرض التوصيل المعروض بالكامل';
  end if;
  update public.marsoul_jobs set customer_approved_fee_egp=p_approved_fee_egp,status='ready',updated_at=now()
    where id=p_job_id;
  insert into public.marsoul_delivery_events(job_id,actor_user_id,event_type,details)
  values(p_job_id,v_user,'customer_fee_approved',jsonb_build_object('approved_fee_egp',p_approved_fee_egp));
  return jsonb_build_object('status','ready','approved_fee_egp',p_approved_fee_egp);
end;
$$;

create or replace function public.marsoul_admin_save_pricing_rule(
  p_version integer,p_trip_type text,p_base_fee_egp numeric,p_price_per_km_egp numeric,
  p_minimum_fee_egp numeric,p_effective_from timestamptz
) returns uuid language plpgsql security definer set search_path=''
as $$
declare v_id uuid;
begin
  if not private.is_platform_admin() then raise exception 'Platform admin access required' using errcode='42501'; end if;
  if p_trip_type not in ('intra_city','inter_city') or p_version <= 0 or
     p_base_fee_egp < 0 or p_price_per_km_egp < 0 or p_minimum_fee_egp < 0 then
    raise exception 'Invalid pricing rule';
  end if;
  insert into public.marsoul_pricing_rules(version,trip_type,base_fee_egp,price_per_km_egp,minimum_fee_egp,effective_from,created_by)
  values(p_version,p_trip_type,p_base_fee_egp,p_price_per_km_egp,p_minimum_fee_egp,p_effective_from,(select auth.uid()))
  returning id into v_id;
  return v_id;
end;
$$;

create or replace function public.marsoul_admin_set_incentive(p_amount_egp numeric)
returns void language plpgsql security definer set search_path=''
as $$
begin
  if not private.is_platform_admin() then raise exception 'Platform admin access required' using errcode='42501'; end if;
  if p_amount_egp < 0 then raise exception 'Invalid incentive'; end if;
  update public.marsoul_settings set numeric_value=p_amount_egp,updated_by=(select auth.uid()),updated_at=now()
  where setting_key='courier_incentive_per_delivered_order_egp';
end;
$$;

create or replace function public.marsoul_admin_offer_job(p_job_id uuid,p_courier_user_id uuid)
returns uuid language plpgsql security definer set search_path=''
as $$
declare v_assignment uuid; v_job_status text; v_pickup_city text; v_active integer; v_quote_valid boolean; v_approved_fee numeric(12,2);
begin
  if not private.is_platform_admin() then raise exception 'Platform admin access required' using errcode='42501'; end if;
  select status,pickup_city,quote_valid,customer_approved_fee_egp
    into v_job_status,v_pickup_city,v_quote_valid,v_approved_fee
  from public.marsoul_jobs where id=p_job_id for update;
  if v_job_status is null or v_job_status not in ('ready','dispatching') or not v_quote_valid or v_approved_fee is null then
    raise exception 'Job is not dispatchable until the current customer quote is approved';
  end if;
  if not exists(
    select 1 from public.marsoul_courier_profiles p join public.marsoul_courier_presence s on s.courier_user_id=p.user_id
    where p.user_id=p_courier_user_id and p.approval_status='approved' and s.is_available
      and s.last_seen_at > now()-interval '2 minutes'
      and exists(select 1 from unnest(p.service_cities) as city_name where lower(trim(city_name))=lower(trim(v_pickup_city)))
  ) then raise exception 'Courier is not approved, online, or serving the pickup city'; end if;
  perform 1 from public.marsoul_courier_profiles where user_id=p_courier_user_id for update;
  select count(*) into v_active from public.marsoul_delivery_assignments
   where courier_user_id=p_courier_user_id and status in ('accepted','heading_to_pickup','picked_up','heading_to_customer');
  if v_active >= 2 then raise exception 'Courier has reached the two-active-task limit'; end if;
  if exists(select 1 from public.marsoul_delivery_assignments where job_id=p_job_id and status in ('accepted','heading_to_pickup','picked_up','heading_to_customer')) then
    raise exception 'Job already has an accepted assignment';
  end if;
  update public.marsoul_delivery_assignments set status='expired',updated_at=now()
    where job_id=p_job_id and status='offered' and expires_at <= now();
  if exists(select 1 from public.marsoul_delivery_assignments where job_id=p_job_id and courier_user_id=p_courier_user_id and status='offered') then
    raise exception 'Courier already has an active offer for this job';
  end if;
  insert into public.marsoul_delivery_assignments(job_id,courier_user_id)
  values(p_job_id,p_courier_user_id) returning id into v_assignment;
  update public.marsoul_jobs set status='dispatching',updated_at=now() where id=p_job_id;
  insert into public.marsoul_delivery_events(job_id,assignment_id,actor_user_id,event_type)
  values(p_job_id,v_assignment,(select auth.uid()),'offer_created');
  return v_assignment;
end;
$$;

create or replace function public.marsoul_list_my_offers()
returns table(
  assignment_id uuid,job_id uuid,trip_type text,road_distance_km numeric,
  delivery_fee_egp numeric,courier_estimated_net_egp numeric,
  pickup_city text,dropoff_city text,offered_at timestamptz,expires_at timestamptz,status text
) language sql stable security definer set search_path=''
as $$
  select a.id,j.id,j.trip_type,j.road_distance_km,j.delivery_fee_egp,
    round(j.delivery_fee_egp*0.85,2) + coalesce((select numeric_value from public.marsoul_settings where setting_key='courier_incentive_per_delivered_order_egp'),4),
    j.pickup_city,j.dropoff_city,a.offered_at,a.expires_at,a.status
  from public.marsoul_delivery_assignments a join public.marsoul_jobs j on j.id=a.job_id
  where a.courier_user_id=(select auth.uid())
    and (a.status <> 'offered' or a.expires_at > now())
  order by a.offered_at desc limit 50;
$$;

create or replace function public.marsoul_respond_to_offer(p_assignment_id uuid,p_accept boolean)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_user uuid := (select auth.uid()); v_a public.marsoul_delivery_assignments%rowtype; v_count integer;
begin
  if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
  select * into v_a from public.marsoul_delivery_assignments where id=p_assignment_id for update;
  if v_a.id is null or v_a.courier_user_id <> v_user then raise exception 'Offer not found' using errcode='42501'; end if;
  if v_a.status <> 'offered' then return jsonb_build_object('status',v_a.status); end if;
  if v_a.expires_at <= now() then
    update public.marsoul_delivery_assignments set status='expired',responded_at=now(),updated_at=now() where id=v_a.id;
    update public.marsoul_jobs set status=case when exists(
      select 1 from public.marsoul_delivery_assignments x where x.job_id=v_a.job_id and x.id<>v_a.id
        and x.status='offered' and x.expires_at>now()
    ) then 'dispatching' else 'ready' end,updated_at=now() where id=v_a.job_id;
    return jsonb_build_object('status','expired');
  end if;
  if p_accept then
    perform 1 from public.marsoul_courier_profiles where user_id=v_user for update;
    if not exists(select 1 from public.marsoul_courier_profiles p join public.marsoul_courier_presence s on s.courier_user_id=p.user_id
      where p.user_id=v_user and p.approval_status='approved' and s.is_available and s.last_seen_at>now()-interval '2 minutes') then
      raise exception 'يجب أن يكون حسابك معتمدًا ومتاحًا وموقعك محدثًا لقبول المهمة';
    end if;
    perform 1 from public.marsoul_jobs where id=v_a.job_id for update;
    if exists(select 1 from public.marsoul_delivery_assignments where job_id=v_a.job_id and id<>v_a.id and status in ('accepted','heading_to_pickup','picked_up','heading_to_customer')) then
      raise exception 'تم قبول المهمة بواسطة مندوب آخر';
    end if;
    select count(*) into v_count from public.marsoul_delivery_assignments
     where courier_user_id=v_user and status in ('accepted','heading_to_pickup','picked_up','heading_to_customer');
    if v_count >= 2 then raise exception 'وصلت للحد الأقصى لمهمتين نشطتين'; end if;
    update public.marsoul_delivery_assignments set status='accepted',responded_at=now(),accepted_at=now(),updated_at=now()
    where id=v_a.id;
    update public.marsoul_jobs set status='assigned',updated_at=now() where id=v_a.job_id;
    insert into public.marsoul_delivery_events(job_id,assignment_id,actor_user_id,event_type)
    values(v_a.job_id,v_a.id,v_user,'offer_accepted');
  else
    update public.marsoul_delivery_assignments set status='declined',responded_at=now(),updated_at=now() where id=v_a.id;
    insert into public.marsoul_delivery_events(job_id,assignment_id,actor_user_id,event_type)
    values(v_a.job_id,v_a.id,v_user,'offer_declined');
    update public.marsoul_jobs set status=case when exists(
      select 1 from public.marsoul_delivery_assignments x where x.job_id=v_a.job_id and x.id<>v_a.id
        and x.status='offered' and x.expires_at>now()
    ) then 'dispatching' else 'ready' end,updated_at=now() where id=v_a.job_id;
  end if;
  return jsonb_build_object('status',case when p_accept then 'accepted' else 'declined' end);
end;
$$;

create or replace function public.marsoul_get_my_job_route(p_assignment_id uuid)
returns jsonb language plpgsql stable security definer set search_path=''
as $$
declare v_user uuid := (select auth.uid()); v_a public.marsoul_delivery_assignments%rowtype; v_j public.marsoul_jobs%rowtype;
begin
  select * into v_a from public.marsoul_delivery_assignments where id=p_assignment_id and courier_user_id=v_user;
  if v_a.id is null or v_a.status not in ('accepted','heading_to_pickup','picked_up','heading_to_customer','delivered') then
    raise exception 'Route details are available only after accepting the offer' using errcode='42501';
  end if;
  select * into v_j from public.marsoul_jobs where id=v_a.job_id;
  return jsonb_build_object(
    'pickup_address',v_j.pickup_address,'pickup_latitude',v_j.pickup_latitude,'pickup_longitude',v_j.pickup_longitude,
    'dropoff_address',v_j.dropoff_address,'dropoff_latitude',v_j.dropoff_latitude,'dropoff_longitude',v_j.dropoff_longitude
  );
end;
$$;

create or replace function public.marsoul_update_job_status(p_assignment_id uuid,p_next_status text)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_user uuid := (select auth.uid()); v_a public.marsoul_delivery_assignments%rowtype; v_incentive numeric(12,2); v_net numeric(12,2);
begin
  select * into v_a from public.marsoul_delivery_assignments where id=p_assignment_id and courier_user_id=v_user for update;
  if v_a.id is null then raise exception 'Assignment not found' using errcode='42501'; end if;
  if not (
    (v_a.status='accepted' and p_next_status='heading_to_pickup') or
    (v_a.status='heading_to_pickup' and p_next_status='picked_up') or
    (v_a.status='picked_up' and p_next_status='heading_to_customer') or
    (v_a.status='heading_to_customer' and p_next_status='delivered')
  ) then raise exception 'Invalid status transition'; end if;
  if p_next_status='delivered' then
    select numeric_value into v_incentive from public.marsoul_settings where setting_key='courier_incentive_per_delivered_order_egp';
    select round(delivery_fee_egp*0.85,2) into v_net from public.marsoul_jobs where id=v_a.job_id;
    update public.marsoul_delivery_assignments set status='delivered',delivered_at=now(),updated_at=now() where id=v_a.id;
    update public.marsoul_jobs set status='delivered',updated_at=now() where id=v_a.job_id;
    insert into public.marsoul_courier_wallet_ledger(courier_user_id,job_id,account_type,entry_type,amount_egp,idempotency_key,description)
    values
      (v_user,v_a.job_id,'earnings','delivery_earning',v_net,'marsoul:job:'||v_a.job_id::text||':courier-earning','85% courier share'),
      (v_user,v_a.job_id,'earnings','incentive',coalesce(v_incentive,4),'marsoul:job:'||v_a.job_id::text||':incentive','Admin-controlled completion incentive')
    on conflict(idempotency_key) do nothing;
    insert into public.marsoul_platform_wallet_ledger(job_id,entry_type,amount_egp,idempotency_key,description)
    select v_a.job_id,'delivery_share',round(delivery_fee_egp*0.15,2),
      'marsoul:job:'||v_a.job_id::text||':platform-share','15% Maaref share'
    from public.marsoul_jobs where id=v_a.job_id
    on conflict(idempotency_key) do nothing;
  else
    update public.marsoul_delivery_assignments set status=p_next_status,updated_at=now(),
      picked_up_at=case when p_next_status='picked_up' then now() else picked_up_at end
    where id=v_a.id;
  end if;
  insert into public.marsoul_delivery_events(job_id,assignment_id,actor_user_id,event_type)
  values(v_a.job_id,v_a.id,v_user,p_next_status);
  return jsonb_build_object('status',p_next_status);
end;
$$;

create or replace function public.marsoul_get_my_wallet_summary()
returns jsonb language plpgsql stable security definer set search_path=''
as $$
declare v_user uuid := (select auth.uid()); v_earnings numeric(12,2); v_custody numeric(12,2); v_collection numeric(12,2); v_reserved numeric(12,2);
begin
  if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
  select coalesce(sum(amount_egp) filter(where account_type='earnings'),0),
         coalesce(sum(amount_egp) filter(where account_type='custody'),0),
         coalesce(sum(amount_egp) filter(where account_type='collection_due'),0)
    into v_earnings,v_custody,v_collection
  from public.marsoul_courier_wallet_ledger where courier_user_id=v_user;
  select coalesce(sum(amount_egp),0) into v_reserved from public.marsoul_courier_payout_requests
   where courier_user_id=v_user and status in ('pending','approved');
  return jsonb_build_object('earnings_balance',v_earnings-v_reserved,'custody_balance',v_custody,
    'collection_due_balance',v_collection,'reserved_payouts',v_reserved);
end;
$$;

create or replace function public.marsoul_request_payout(
  p_amount_egp numeric,p_payout_method text,p_destination_label text,p_destination_reference text
) returns uuid language plpgsql security definer set search_path=''
as $$
declare v_user uuid := (select auth.uid()); v_wallet jsonb; v_id uuid;
begin
  if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
  perform 1 from public.marsoul_courier_profiles where user_id=v_user for update;
  if p_amount_egp <= 0 or p_payout_method not in ('e_wallet','instapay') or
     length(trim(coalesce(p_destination_label,''))) < 2 or length(trim(coalesce(p_destination_reference,''))) < 5 then
    raise exception 'بيانات طلب الصرف غير صحيحة';
  end if;
  v_wallet:=public.marsoul_get_my_wallet_summary();
  if p_amount_egp > (v_wallet->>'earnings_balance')::numeric then raise exception 'الرصيد المتاح لا يكفي'; end if;
  insert into public.marsoul_courier_payout_requests(courier_user_id,amount_egp,payout_method,destination_label,destination_reference)
  values(v_user,p_amount_egp,p_payout_method,trim(p_destination_label),trim(p_destination_reference))
  returning id into v_id;
  return v_id;
end;
$$;

create or replace function public.marsoul_admin_review_payout(
  p_payout_id uuid,p_decision text,p_note text default ''
) returns void language plpgsql security definer set search_path=''
as $$
declare v_status text;
begin
  if not private.is_platform_admin() then raise exception 'Platform admin access required' using errcode='42501'; end if;
  if p_decision not in ('approved','rejected','paid') then raise exception 'Invalid decision'; end if;
  select status into v_status from public.marsoul_courier_payout_requests where id=p_payout_id for update;
  if v_status is null then raise exception 'Payout not found'; end if;
  if (p_decision in ('approved','rejected') and v_status<>'pending') or (p_decision='paid' and v_status<>'approved') then
    raise exception 'Invalid payout transition';
  end if;
  update public.marsoul_courier_payout_requests set status=p_decision,reviewed_by=(select auth.uid()),
    reviewed_at=now(),review_note=left(coalesce(p_note,''),500),
    paid_at=case when p_decision='paid' then now() else paid_at end
  where id=p_payout_id;
  if p_decision='paid' then
    insert into public.marsoul_courier_wallet_ledger(courier_user_id,account_type,entry_type,amount_egp,idempotency_key,description)
    select courier_user_id,'earnings','payout',-amount_egp,'marsoul:payout:'||id::text,'Approved payout paid'
    from public.marsoul_courier_payout_requests where id=p_payout_id
    on conflict(idempotency_key) do nothing;
  end if;
end;
$$;

create or replace function public.marsoul_admin_post_courier_ledger_entry(
  p_courier_user_id uuid,p_account_type text,p_entry_type text,p_amount_egp numeric,
  p_idempotency_key text,p_description text
) returns uuid language plpgsql security definer set search_path=''
as $$
declare v_id uuid;
begin
  if not private.is_platform_admin() then raise exception 'Platform admin access required' using errcode='42501'; end if;
  if p_account_type not in ('custody','collection_due','earnings') or p_amount_egp=0 or
     length(trim(coalesce(p_idempotency_key,'')))<8 then raise exception 'Invalid ledger entry'; end if;
  if not exists(select 1 from public.marsoul_courier_profiles where user_id=p_courier_user_id) then
    raise exception 'Courier not found';
  end if;
  insert into public.marsoul_courier_wallet_ledger(
    courier_user_id,account_type,entry_type,amount_egp,idempotency_key,description
  ) values(p_courier_user_id,p_account_type,p_entry_type,p_amount_egp,p_idempotency_key,left(coalesce(p_description,''),500))
  on conflict(idempotency_key) do update set idempotency_key=excluded.idempotency_key
  returning id into v_id;
  return v_id;
end;
$$;

create or replace function public.marsoul_admin_list_unassigned_requests()
returns table(request_id uuid,title text,request_type text,city text,status text,created_at timestamptz)
language plpgsql stable security definer set search_path=''
as $$
begin
  if not private.is_platform_admin() then raise exception 'Platform admin access required' using errcode='42501'; end if;
  return query
  select r.id,r.title,r.request_type,r.city,r.status,r.created_at
  from public.service_requests r
  where r.request_type='delivery' and r.status='open'
    and not exists(select 1 from public.marsoul_jobs j where j.source_request_id=r.id)
  order by r.created_at desc limit 200;
end;
$$;

create or replace function public.marsoul_admin_list_couriers()
returns table(
  courier_user_id uuid,display_name text,phone text,vehicle_type text,service_cities text[],
  approval_status text,is_available boolean,last_seen_at timestamptz,active_tasks bigint
) language plpgsql stable security definer set search_path=''
as $$
begin
  if not private.is_platform_admin() then raise exception 'Platform admin access required' using errcode='42501'; end if;
  return query
  select p.user_id,p.display_name,p.phone,p.vehicle_type,p.service_cities,p.approval_status,
    coalesce(s.is_available,false),s.last_seen_at,
    (select count(*) from public.marsoul_delivery_assignments a
      where a.courier_user_id=p.user_id and a.status in ('accepted','heading_to_pickup','picked_up','heading_to_customer'))
  from public.marsoul_courier_profiles p
  left join public.marsoul_courier_presence s on s.courier_user_id=p.user_id
  order by case p.approval_status when 'pending' then 0 when 'approved' then 1 else 2 end,p.created_at desc
  limit 500;
end;
$$;

create or replace function public.marsoul_admin_list_payouts()
returns table(
  payout_id uuid,courier_user_id uuid,display_name text,amount_egp numeric,
  payout_method text,destination_label text,destination_reference text,status text,review_note text,created_at timestamptz
) language plpgsql stable security definer set search_path=''
as $$
begin
  if not private.is_platform_admin() then raise exception 'Platform admin access required' using errcode='42501'; end if;
  return query
  select p.id,p.courier_user_id,c.display_name,p.amount_egp,p.payout_method,
    p.destination_label,p.destination_reference,p.status,p.review_note,p.created_at
  from public.marsoul_courier_payout_requests p
  join public.marsoul_courier_profiles c on c.user_id=p.courier_user_id
  order by case p.status when 'pending' then 0 when 'approved' then 1 else 2 end,p.created_at desc
  limit 500;
end;
$$;

create or replace function public.marsoul_admin_list_jobs()
returns table(job_id uuid,source_request_id uuid,status text,trip_type text,road_distance_km numeric,
  delivery_fee_egp numeric,created_at timestamptz,active_assignment_id uuid,courier_user_id uuid,courier_name text)
language plpgsql stable security definer set search_path=''
as $$
begin
  if not private.is_platform_admin() then raise exception 'Platform admin access required' using errcode='42501'; end if;
  return query
  select j.id,j.source_request_id,j.status,j.trip_type,j.road_distance_km,j.delivery_fee_egp,j.created_at,
    a.id,a.courier_user_id,p.display_name
  from public.marsoul_jobs j
  left join lateral (
    select x.* from public.marsoul_delivery_assignments x where x.job_id=j.id
      and x.status in ('offered','accepted','heading_to_pickup','picked_up','heading_to_customer')
    order by x.offered_at desc limit 1
  ) a on true
  left join public.marsoul_courier_profiles p on p.user_id=a.courier_user_id
  order by j.created_at desc limit 200;
end;
$$;

revoke all on function public.marsoul_register_courier(text,text,text,text[]) from public,anon;
revoke all on function public.marsoul_get_my_profile() from public,anon;
revoke all on function public.marsoul_admin_review_courier(uuid,text,text) from public,anon;
revoke all on function public.marsoul_set_presence(boolean,double precision,double precision,text,text) from public,anon;
revoke all on function public.marsoul_admin_create_job(uuid) from public,anon;
revoke all on function public.marsoul_customer_list_pending_fees() from public,anon;
revoke all on function public.marsoul_customer_approve_fee(uuid,numeric) from public,anon;
revoke all on function public.marsoul_admin_save_pricing_rule(integer,text,numeric,numeric,numeric,timestamptz) from public,anon;
revoke all on function public.marsoul_admin_set_incentive(numeric) from public,anon;
revoke all on function public.marsoul_admin_offer_job(uuid,uuid) from public,anon;
revoke all on function public.marsoul_list_my_offers() from public,anon;
revoke all on function public.marsoul_respond_to_offer(uuid,boolean) from public,anon;
revoke all on function public.marsoul_get_my_job_route(uuid) from public,anon;
revoke all on function public.marsoul_update_job_status(uuid,text) from public,anon;
revoke all on function public.marsoul_get_my_wallet_summary() from public,anon;
revoke all on function public.marsoul_request_payout(numeric,text,text,text) from public,anon;
revoke all on function public.marsoul_admin_review_payout(uuid,text,text) from public,anon;
revoke all on function public.marsoul_admin_list_jobs() from public,anon;
revoke all on function public.marsoul_admin_list_unassigned_requests() from public,anon;
revoke all on function public.marsoul_admin_list_couriers() from public,anon;
revoke all on function public.marsoul_admin_list_payouts() from public,anon;
revoke all on function public.marsoul_admin_post_courier_ledger_entry(uuid,text,text,numeric,text,text) from public,anon;

grant execute on function public.marsoul_register_courier(text,text,text,text[]) to authenticated;
grant execute on function public.marsoul_get_my_profile() to authenticated;
grant execute on function public.marsoul_admin_review_courier(uuid,text,text) to authenticated;
grant execute on function public.marsoul_set_presence(boolean,double precision,double precision,text,text) to authenticated;
grant execute on function public.marsoul_admin_create_job(uuid) to authenticated;
grant execute on function public.marsoul_customer_list_pending_fees() to authenticated;
grant execute on function public.marsoul_customer_approve_fee(uuid,numeric) to authenticated;
grant execute on function public.marsoul_admin_save_pricing_rule(integer,text,numeric,numeric,numeric,timestamptz) to authenticated;
grant execute on function public.marsoul_admin_set_incentive(numeric) to authenticated;
grant execute on function public.marsoul_admin_offer_job(uuid,uuid) to authenticated;
grant execute on function public.marsoul_list_my_offers() to authenticated;
grant execute on function public.marsoul_respond_to_offer(uuid,boolean) to authenticated;
grant execute on function public.marsoul_get_my_job_route(uuid) to authenticated;
grant execute on function public.marsoul_update_job_status(uuid,text) to authenticated;
grant execute on function public.marsoul_get_my_wallet_summary() to authenticated;
grant execute on function public.marsoul_request_payout(numeric,text,text,text) to authenticated;
grant execute on function public.marsoul_admin_review_payout(uuid,text,text) to authenticated;
grant execute on function public.marsoul_admin_list_jobs() to authenticated;
grant execute on function public.marsoul_admin_list_unassigned_requests() to authenticated;
grant execute on function public.marsoul_admin_list_couriers() to authenticated;
grant execute on function public.marsoul_admin_list_payouts() to authenticated;
grant execute on function public.marsoul_admin_post_courier_ledger_entry(uuid,text,text,numeric,text,text) to authenticated;
