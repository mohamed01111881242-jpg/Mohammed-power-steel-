
alter table public.service_requests
  add column if not exists delivery_priority text not null default 'standard';
alter table public.service_requests
  drop constraint if exists service_requests_delivery_priority_check;
alter table public.service_requests
  add constraint service_requests_delivery_priority_check
  check (delivery_priority in ('standard','urgent'));

create table if not exists public.platform_courier_profiles (
  user_id uuid primary key references auth.users(id) on delete cascade,
  display_name text not null,
  phone text not null default '',
  vehicle_type text not null default '',
  service_areas text[] not null default '{}',
  approval_status text not null default 'pending'
    check (approval_status in ('pending','approved','suspended','rejected')),
  reviewed_by uuid references auth.users(id),
  reviewed_at timestamptz,
  review_note text not null default '',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.platform_courier_presence (
  user_id uuid primary key references auth.users(id) on delete cascade,
  is_available boolean not null default false,
  current_latitude double precision,
  current_longitude double precision,
  current_city text,
  location_permission text not null default 'unknown'
    check (location_permission in ('unknown','granted','denied','disabled')),
  last_seen_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check ((current_latitude is null) = (current_longitude is null)),
  check (current_latitude is null or current_latitude between -90 and 90),
  check (current_longitude is null or current_longitude between -180 and 180)
);

create table if not exists public.platform_delivery_assignments (
  id uuid primary key default gen_random_uuid(),
  delivery_request_id uuid not null unique references public.service_requests(id) on delete cascade,
  courier_user_id uuid not null references auth.users(id) on delete restrict,
  status text not null default 'offered'
    check (status in ('offered','accepted','declined','heading_to_pickup','picked_up','heading_to_customer','delivered','failed')),
  offered_at timestamptz not null default now(),
  responded_at timestamptz,
  picked_up_at timestamptz,
  delivered_at timestamptz,
  updated_at timestamptz not null default now()
);

create table if not exists public.platform_delivery_dispatch_attempts (
  id uuid primary key default gen_random_uuid(),
  delivery_request_id uuid not null references public.service_requests(id) on delete cascade,
  assignment_id uuid not null references public.platform_delivery_assignments(id) on delete cascade,
  courier_user_id uuid not null references auth.users(id) on delete restrict,
  attempt_number integer not null check (attempt_number > 0),
  offered_at timestamptz not null default now(),
  expires_at timestamptz not null default (now() + interval '45 seconds'),
  responded_at timestamptz,
  outcome text not null default 'offered'
    check (outcome in ('offered','accepted','rejected','no_response','cancelled')),
  unique(delivery_request_id,attempt_number),
  unique(delivery_request_id,courier_user_id)
);

create table if not exists public.platform_delivery_events (
  id uuid primary key default gen_random_uuid(),
  assignment_id uuid not null references public.platform_delivery_assignments(id) on delete cascade,
  actor_user_id uuid references auth.users(id),
  event_type text not null,
  details jsonb not null default '{}',
  created_at timestamptz not null default now()
);

create table if not exists public.platform_courier_wallet_ledger (
  id uuid primary key default gen_random_uuid(),
  courier_user_id uuid not null references auth.users(id) on delete cascade,
  delivery_request_id uuid references public.service_requests(id) on delete set null,
  entry_type text not null check (entry_type in ('earning','bonus','adjustment','deduction')),
  amount_egp numeric(12,2) not null,
  status text not null default 'pending' check (status in ('pending','approved','paid','reversed')),
  description text not null default '',
  created_at timestamptz not null default now()
);

create index if not exists platform_courier_presence_available_idx
  on public.platform_courier_presence(is_available,last_seen_at desc);
create index if not exists platform_courier_profiles_approval_idx
  on public.platform_courier_profiles(approval_status);
create index if not exists platform_delivery_attempts_request_idx
  on public.platform_delivery_dispatch_attempts(delivery_request_id,attempt_number desc);
create index if not exists platform_delivery_assignments_courier_idx
  on public.platform_delivery_assignments(courier_user_id,status);

alter table public.platform_courier_profiles enable row level security;
alter table public.platform_courier_presence enable row level security;
alter table public.platform_delivery_assignments enable row level security;
alter table public.platform_delivery_dispatch_attempts enable row level security;
alter table public.platform_delivery_events enable row level security;
alter table public.platform_courier_wallet_ledger enable row level security;

revoke all on public.platform_courier_profiles,public.platform_courier_presence,
 public.platform_delivery_assignments,public.platform_delivery_dispatch_attempts,
 public.platform_delivery_events,public.platform_courier_wallet_ledger
 from anon,authenticated;
grant select on public.platform_courier_profiles,public.platform_courier_presence,
 public.platform_delivery_assignments,public.platform_delivery_dispatch_attempts,
 public.platform_delivery_events,public.platform_courier_wallet_ledger to authenticated;

create or replace function public.register_platform_courier(
  p_display_name text,p_phone text,p_vehicle_type text,p_service_areas text[]
) returns jsonb language plpgsql security definer set search_path=''
as $fn$
declare v_user uuid := (select auth.uid()); v_status text;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if length(trim(coalesce(p_display_name,'')))<3 then raise exception 'الاسم بالكامل مطلوب'; end if;
 if length(trim(coalesce(p_phone,'')))<7 then raise exception 'رقم هاتف صحيح مطلوب'; end if;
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

create or replace function public.set_platform_courier_presence(
 p_is_available boolean,p_latitude double precision,p_longitude double precision,
 p_city text,p_location_permission text default 'granted'
) returns jsonb language plpgsql security definer set search_path=''
as $fn$
declare v_user uuid := (select auth.uid()); v_approval text;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 select approval_status into v_approval from public.platform_courier_profiles where user_id=v_user;
 if v_approval is distinct from 'approved' then raise exception 'حساب المندوب الحر يحتاج اعتماد الإدارة أولاً' using errcode='42501'; end if;
 if p_location_permission not in ('unknown','granted','denied','disabled') then raise exception 'Invalid location permission'; end if;
 if p_is_available and (p_latitude is null or p_longitude is null or p_location_permission<>'granted') then
   raise exception 'يجب تفعيل الموقع ومنح الإذن قبل استقبال المهام';
 end if;
 insert into public.platform_courier_presence(user_id,is_available,current_latitude,current_longitude,current_city,location_permission,last_seen_at,updated_at)
 values(v_user,p_is_available,p_latitude,p_longitude,nullif(trim(p_city),''),p_location_permission,now(),now())
 on conflict(user_id) do update set
  is_available=excluded.is_available,
  current_latitude=case when excluded.is_available then excluded.current_latitude else public.platform_courier_presence.current_latitude end,
  current_longitude=case when excluded.is_available then excluded.current_longitude else public.platform_courier_presence.current_longitude end,
  current_city=coalesce(excluded.current_city,public.platform_courier_presence.current_city),
  location_permission=excluded.location_permission,last_seen_at=now(),updated_at=now();
 return jsonb_build_object('available',p_is_available,'last_seen_at',now());
end;
$fn$;

create or replace function public.list_my_platform_delivery_tasks()
returns table(
 assignment_id uuid,delivery_request_id uuid,request_title text,request_details text,
 request_city text,delivery_priority text,assignment_status text,offered_at timestamptz,
 attempt_expires_at timestamptz,attempt_number integer
) language sql stable security definer set search_path=''
as $fn$
 select a.id,a.delivery_request_id,r.title,r.details,r.city,r.delivery_priority,
  a.status,a.offered_at,d.expires_at,d.attempt_number
 from public.platform_delivery_assignments a
 join public.service_requests r on r.id=a.delivery_request_id
 left join lateral (
  select x.expires_at,x.attempt_number from public.platform_delivery_dispatch_attempts x
  where x.assignment_id=a.id and x.courier_user_id=(select auth.uid())
  order by x.attempt_number desc limit 1
 ) d on true
 where a.courier_user_id=(select auth.uid())
   and (a.status<>'offered' or d.expires_at>now())
 order by a.offered_at desc limit 50;
$fn$;

create or replace function public.respond_to_platform_delivery_offer(
 p_assignment_id uuid,p_decision text
) returns jsonb language plpgsql security definer set search_path=''
as $fn$
declare v_user uuid := (select auth.uid()); v_a public.platform_delivery_assignments%rowtype; v_d public.platform_delivery_dispatch_attempts%rowtype;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if p_decision not in ('accepted','declined') then raise exception 'Invalid decision'; end if;
 select * into v_a from public.platform_delivery_assignments where id=p_assignment_id for update;
 if v_a.id is null or v_a.courier_user_id<>v_user then raise exception 'هذه المهمة ليست مسندة إليك' using errcode='42501'; end if;
 if v_a.status<>'offered' then return jsonb_build_object('state',v_a.status); end if;
 select * into v_d from public.platform_delivery_dispatch_attempts
 where assignment_id=v_a.id and courier_user_id=v_user and outcome='offered'
 order by attempt_number desc limit 1 for update;
 if v_d.id is null or v_d.expires_at<=now() then
  if v_d.id is not null then update public.platform_delivery_dispatch_attempts set outcome='no_response',responded_at=now() where id=v_d.id; end if;
  update public.platform_delivery_assignments set status='declined',responded_at=now(),updated_at=now() where id=v_a.id;
  insert into public.platform_delivery_events(assignment_id,actor_user_id,event_type,details)
  values(v_a.id,v_user,'offer_expired','{"response_seconds":45}');
  return jsonb_build_object('state','expired');
 end if;
 update public.platform_delivery_dispatch_attempts set outcome=case when p_decision='accepted' then 'accepted' else 'rejected' end,responded_at=now() where id=v_d.id;
 update public.platform_delivery_assignments set status=p_decision,responded_at=now(),updated_at=now() where id=v_a.id;
 insert into public.platform_delivery_events(assignment_id,actor_user_id,event_type,details)
 values(v_a.id,v_user,p_decision,jsonb_build_object('attempt_number',v_d.attempt_number));
 if p_decision='accepted' then
  perform private.queue_maaref_notification((select created_by from public.service_requests where id=v_a.delivery_request_id),
   'platform-delivery-accepted:'||v_a.delivery_request_id::text,'delivery','تم تأكيد مندوب طلبك',
   'قبل مندوب معارف الحر تنفيذ طلب التوصيل وسيبدأ متابعة الاستلام.','customer.html',
   jsonb_build_object('request_id',v_a.delivery_request_id,'assignment_id',v_a.id));
 else
  perform public.dispatch_next_platform_courier(v_a.delivery_request_id);
 end if;
 return jsonb_build_object('state',p_decision);
end;
$fn$;

create or replace function public.update_platform_delivery_status(
 p_assignment_id uuid,p_next_status text
) returns jsonb language plpgsql security definer set search_path=''
as $fn$
declare v_user uuid := (select auth.uid()); v_a public.platform_delivery_assignments%rowtype;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 select * into v_a from public.platform_delivery_assignments where id=p_assignment_id for update;
 if v_a.id is null or v_a.courier_user_id<>v_user then raise exception 'هذه المهمة ليست مسندة إليك' using errcode='42501'; end if;
 if not ((v_a.status='accepted' and p_next_status='heading_to_pickup')
  or (v_a.status='heading_to_pickup' and p_next_status='picked_up')
  or (v_a.status='picked_up' and p_next_status='heading_to_customer')
  or (v_a.status='heading_to_customer' and p_next_status='delivered')
  or (v_a.status in ('accepted','heading_to_pickup','picked_up','heading_to_customer') and p_next_status='failed')) then
  raise exception 'تسلسل حالة المهمة غير صحيح';
 end if;
 update public.platform_delivery_assignments set status=p_next_status,
  picked_up_at=case when p_next_status='picked_up' then now() else picked_up_at end,
  delivered_at=case when p_next_status='delivered' then now() else delivered_at end,
  updated_at=now() where id=v_a.id;
 insert into public.platform_delivery_events(assignment_id,actor_user_id,event_type)
 values(v_a.id,v_user,p_next_status);
 if p_next_status='delivered' then
  perform private.queue_maaref_notification((select created_by from public.service_requests where id=v_a.delivery_request_id),
   'platform-delivery-complete:'||v_a.delivery_request_id::text,'delivery','تم تسليم طلب التوصيل',
   'تم تأكيد تسليم طلبك بواسطة مندوب معارف.','customer.html',
   jsonb_build_object('request_id',v_a.delivery_request_id,'assignment_id',v_a.id));
 end if;
 return jsonb_build_object('state',p_next_status);
end;
$fn$;

create or replace function public.admin_list_platform_couriers()
returns table(user_id uuid,display_name text,phone text,vehicle_type text,service_areas text[],
 approval_status text,is_available boolean,current_city text,last_seen_at timestamptz,
 current_latitude double precision,current_longitude double precision,active_tasks bigint,created_at timestamptz)
language plpgsql stable security definer set search_path=''
as $fn$
begin
 if not private.is_platform_admin() then raise exception 'Platform admin access required' using errcode='42501'; end if;
 return query
 select p.user_id,p.display_name,p.phone,p.vehicle_type,p.service_areas,p.approval_status,
  coalesce(pr.is_available,false),pr.current_city,pr.last_seen_at,pr.current_latitude,pr.current_longitude,
  (select count(*) from public.platform_delivery_assignments a where a.courier_user_id=p.user_id
   and a.status in ('accepted','heading_to_pickup','picked_up','heading_to_customer')),
  p.created_at
 from public.platform_courier_profiles p
 left join public.platform_courier_presence pr on pr.user_id=p.user_id
 order by case p.approval_status when 'pending' then 0 when 'approved' then 1 else 2 end,p.created_at desc;
end;
$fn$;

create or replace function public.admin_review_platform_courier(
 p_user_id uuid,p_decision text,p_note text default ''
) returns jsonb language plpgsql security definer set search_path=''
as $fn$
begin
 if not private.is_platform_admin() then raise exception 'Platform admin access required' using errcode='42501'; end if;
 if p_decision not in ('approved','rejected','suspended') then raise exception 'Invalid decision'; end if;
 update public.platform_courier_profiles set approval_status=p_decision,reviewed_by=(select auth.uid()),
  reviewed_at=now(),review_note=coalesce(p_note,''),updated_at=now() where user_id=p_user_id;
 if not found then raise exception 'Courier profile not found'; end if;
 if p_decision<>'approved' then
  update public.platform_courier_presence set is_available=false,updated_at=now() where user_id=p_user_id;
 end if;
 perform private.queue_maaref_notification(p_user_id,'platform-courier-review:'||p_decision||':'||p_user_id::text,
  'delivery',case p_decision when 'approved' then 'تم اعتماد حساب المندوب الحر' when 'suspended' then 'تم إيقاف حساب المندوب الحر' else 'لم تتم الموافقة على طلب المندوب الحر' end,
  case p_decision when 'approved' then 'يمكنك الآن تفعيل التوفر واستقبال مهام معارف.' when 'suspended' then 'تم إيقاف استقبال المهام مؤقتًا. راجع إدارة معارف.' else 'يمكنك مراجعة الإدارة لمعرفة سبب عدم الموافقة.' end,
  'courier.html','{}');
 return jsonb_build_object('status',p_decision);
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
 -- Restaurant orders stay in their dedicated fast-delivery lane.
 if exists(select 1 from public.delivery_request_pickup_locations x where x.delivery_request_id=v_req.id)
    or exists(select 1 from public.restaurant_external_delivery_dispatch x where x.delivery_request_id=v_req.id) then
  return jsonb_build_object('state','restaurant_lane');
 end if;
 -- Never race a company courier who already owns an active assignment.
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

create or replace function public.process_platform_free_courier_dispatches()
returns integer language plpgsql security definer set search_path=''
as $fn$
declare v record; v_count integer:=0;
begin
 if current_setting('request.jwt.claim.role',true) is distinct from 'service_role'
    and current_user not in ('postgres','supabase_admin') then
  raise exception 'Service role required' using errcode='42501';
 end if;
 for v in
  select r.id from public.service_requests r
  where r.request_type='delivery' and r.status in ('open','in_progress')
   and (
    r.delivery_priority='urgent'
    or (r.status='open' and r.created_at<=now()-interval '30 minutes')
    or exists(select 1 from public.offers o where o.request_id=r.id and o.status='accepted'
       and coalesce(o.accepted_at,o.updated_at)<=now()-interval '30 minutes')
   )
   and not exists(select 1 from public.delivery_request_pickup_locations x where x.delivery_request_id=r.id)
   and not exists(select 1 from public.restaurant_external_delivery_dispatch x where x.delivery_request_id=r.id)
   and not exists(select 1 from public.delivery_courier_assignments a where a.delivery_request_id=r.id
      and a.status in ('offered','accepted','heading_to_pickup','picked_up','heading_to_customer','delivered'))
  order by case when r.delivery_priority='urgent' then 0 else 1 end,r.created_at
  limit 100
  for update of r skip locked
 loop
  perform public.dispatch_next_platform_courier(v.id);
  v_count:=v_count+1;
 end loop;
 return v_count;
end;
$fn$;

revoke all on function public.register_platform_courier(text,text,text,text[]) from public,anon;
revoke all on function public.set_platform_courier_presence(boolean,double precision,double precision,text,text) from public,anon;
revoke all on function public.list_my_platform_delivery_tasks() from public,anon;
revoke all on function public.respond_to_platform_delivery_offer(uuid,text) from public,anon;
revoke all on function public.update_platform_delivery_status(uuid,text) from public,anon;
revoke all on function public.admin_list_platform_couriers() from public,anon;
revoke all on function public.admin_review_platform_courier(uuid,text,text) from public,anon;
revoke all on function public.dispatch_next_platform_courier(uuid) from public,anon,authenticated;
revoke all on function public.process_platform_free_courier_dispatches() from public,anon,authenticated;
grant execute on function public.register_platform_courier(text,text,text,text[]) to authenticated;
grant execute on function public.set_platform_courier_presence(boolean,double precision,double precision,text,text) to authenticated;
grant execute on function public.list_my_platform_delivery_tasks() to authenticated;
grant execute on function public.respond_to_platform_delivery_offer(uuid,text) to authenticated;
grant execute on function public.update_platform_delivery_status(uuid,text) to authenticated;
grant execute on function public.admin_list_platform_couriers() to authenticated;
grant execute on function public.admin_review_platform_courier(uuid,text,text) to authenticated;
grant execute on function public.dispatch_next_platform_courier(uuid) to service_role;
grant execute on function public.process_platform_free_courier_dispatches() to service_role;

do $cron$
begin
 if exists(select 1 from pg_extension where extname='pg_cron') then
  perform cron.unschedule(jobid) from cron.job where jobname='maaref-platform-free-courier-dispatch';
  perform cron.schedule('maaref-platform-free-courier-dispatch','15 seconds',
    'select public.process_platform_free_courier_dispatches();');
 end if;
end
$cron$;
