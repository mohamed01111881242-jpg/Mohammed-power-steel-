
create table if not exists public.platform_courier_operating_hours(
 user_id uuid not null references auth.users(id) on delete cascade,
 weekday smallint not null check(weekday between 0 and 6),
 opens_at time not null default '09:00',
 closes_at time not null default '02:00',
 is_off boolean not null default false,
 timezone text not null default 'Africa/Cairo',
 updated_at timestamptz not null default now(),
 primary key(user_id,weekday)
);
create table if not exists public.platform_courier_leave_requests(
 id uuid primary key default gen_random_uuid(),
 courier_user_id uuid not null references auth.users(id) on delete cascade,
 request_type text not null check(request_type in ('planned_leave','emergency_leave','temporary_pause')),
 starts_at timestamptz not null,
 ends_at timestamptz not null,
 reason text not null default '',
 status text not null default 'pending' check(status in ('pending','approved','rejected','cancelled')),
 reviewed_by uuid references auth.users(id),
 reviewed_at timestamptz,
 review_reason text not null default '',
 created_at timestamptz not null default now(),
 check(ends_at>starts_at)
);
create index if not exists platform_courier_leave_active_idx on public.platform_courier_leave_requests(courier_user_id,status,starts_at,ends_at);
alter table public.platform_courier_operating_hours enable row level security;
alter table public.platform_courier_leave_requests enable row level security;
revoke all on public.platform_courier_operating_hours,public.platform_courier_leave_requests from anon,authenticated;

create or replace function private.seed_platform_courier_hours()
returns trigger language plpgsql security definer set search_path=''
as $fn$
begin
 insert into public.platform_courier_operating_hours(user_id,weekday,opens_at,closes_at,is_off,timezone)
 select new.user_id,d,'09:00'::time,'02:00'::time,false,'Africa/Cairo' from generate_series(0,6) d
 on conflict(user_id,weekday) do nothing;
 return new;
end;
$fn$;
drop trigger if exists seed_platform_courier_hours_after_insert on public.platform_courier_profiles;
create trigger seed_platform_courier_hours_after_insert after insert on public.platform_courier_profiles
for each row execute function private.seed_platform_courier_hours();
insert into public.platform_courier_operating_hours(user_id,weekday,opens_at,closes_at,is_off,timezone)
select p.user_id,d,'09:00'::time,'02:00'::time,false,'Africa/Cairo'
from public.platform_courier_profiles p cross join generate_series(0,6) d
on conflict(user_id,weekday) do nothing;

create or replace function public.is_platform_courier_scheduled_now(p_courier_user_id uuid)
returns boolean language sql stable security definer set search_path=''
as $fn$
 with local_now as (
  select now() at time zone 'Africa/Cairo' as ts
 ), current_day as (
  select extract(dow from ts)::smallint as dow,ts::time as clock from local_now
 )
 select exists(
  select 1 from public.platform_courier_operating_hours h,current_day n
  where h.user_id=p_courier_user_id and not h.is_off and (
   (h.weekday=n.dow and (
    (h.opens_at<=h.closes_at and n.clock>=h.opens_at and n.clock<h.closes_at)
    or (h.opens_at>h.closes_at and n.clock>=h.opens_at)
   ))
   or (h.weekday=((n.dow+6)%7)::smallint and h.opens_at>h.closes_at and n.clock<h.closes_at)
  )
 );
$fn$;

create or replace function public.list_my_platform_courier_hours()
returns table(weekday smallint,opens_at time,closes_at time,is_off boolean,timezone text)
language sql stable security definer set search_path=''
as $fn$
 select h.weekday,h.opens_at,h.closes_at,h.is_off,h.timezone
 from public.platform_courier_operating_hours h where h.user_id=(select auth.uid()) order by h.weekday;
$fn$;

create or replace function public.save_my_platform_courier_hours(p_hours jsonb)
returns integer language plpgsql security definer set search_path=''
as $fn$
declare v_user uuid:=(select auth.uid()); v_count integer;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not exists(select 1 from public.platform_courier_profiles p where p.user_id=v_user and p.approval_status='approved') then
  raise exception 'اعتماد حساب المندوب مطلوب قبل تعديل الوردية' using errcode='42501';
 end if;
 if jsonb_typeof(p_hours)<>'array' or jsonb_array_length(p_hours)<>7 then raise exception 'يجب إرسال جدول الأيام السبعة'; end if;
 insert into public.platform_courier_operating_hours(user_id,weekday,opens_at,closes_at,is_off,timezone)
 select v_user,x.weekday,x.opens_at,x.closes_at,x.is_off,'Africa/Cairo'
 from jsonb_to_recordset(p_hours) as x(weekday smallint,opens_at time,closes_at time,is_off boolean)
 on conflict(user_id,weekday) do update set opens_at=excluded.opens_at,closes_at=excluded.closes_at,
  is_off=excluded.is_off,timezone='Africa/Cairo',updated_at=now();
 get diagnostics v_count=row_count;
 return v_count;
end;
$fn$;

create or replace function public.list_my_platform_courier_leave_requests()
returns table(id uuid,request_type text,starts_at timestamptz,ends_at timestamptz,reason text,status text,review_reason text,created_at timestamptz)
language sql stable security definer set search_path=''
as $fn$
 select l.id,l.request_type,l.starts_at,l.ends_at,l.reason,l.status,l.review_reason,l.created_at
 from public.platform_courier_leave_requests l where l.courier_user_id=(select auth.uid())
 order by l.created_at desc limit 50;
$fn$;

create or replace function public.create_platform_courier_leave_request(
 p_request_type text,p_starts_at timestamptz,p_ends_at timestamptz,p_reason text default ''
) returns uuid language plpgsql security definer set search_path=''
as $fn$
declare v_user uuid:=(select auth.uid());v_id uuid;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not exists(select 1 from public.platform_courier_profiles p where p.user_id=v_user and p.approval_status='approved') then
  raise exception 'حساب المندوب غير معتمد';
 end if;
 if p_request_type not in ('planned_leave','emergency_leave','temporary_pause') or p_starts_at is null or p_ends_at<=p_starts_at then
  raise exception 'بيانات الإجازة أو الإيقاف غير صحيحة';
 end if;
 insert into public.platform_courier_leave_requests(courier_user_id,request_type,starts_at,ends_at,reason)
 values(v_user,p_request_type,p_starts_at,p_ends_at,left(coalesce(p_reason,''),300)) returning id into v_id;
 return v_id;
end;
$fn$;

create or replace function public.admin_list_platform_courier_leaves()
returns table(id uuid,courier_user_id uuid,display_name text,request_type text,starts_at timestamptz,ends_at timestamptz,reason text,status text,created_at timestamptz)
language plpgsql stable security definer set search_path=''
as $fn$
begin
 if not private.is_platform_admin() then raise exception 'Platform admin access required' using errcode='42501'; end if;
 return query select l.id,l.courier_user_id,p.display_name,l.request_type,l.starts_at,l.ends_at,l.reason,l.status,l.created_at
 from public.platform_courier_leave_requests l join public.platform_courier_profiles p on p.user_id=l.courier_user_id
 order by case when l.status='pending' then 0 else 1 end,l.created_at desc limit 100;
end;
$fn$;

create or replace function public.admin_review_platform_courier_leave(p_request_id uuid,p_decision text,p_reason text default '')
returns jsonb language plpgsql security definer set search_path=''
as $fn$
declare v_user uuid;
begin
 if not private.is_platform_admin() then raise exception 'Platform admin access required' using errcode='42501'; end if;
 if p_decision not in ('approved','rejected') then raise exception 'Invalid decision'; end if;
 update public.platform_courier_leave_requests set status=p_decision,reviewed_by=(select auth.uid()),reviewed_at=now(),
  review_reason=left(coalesce(p_reason,''),300)
 where id=p_request_id and status='pending' returning courier_user_id into v_user;
 if v_user is null then raise exception 'طلب الإجازة غير موجود أو تمت مراجعته'; end if;
 if p_decision='approved' and exists(select 1 from public.platform_courier_leave_requests l
   where l.courier_user_id=v_user and l.status='approved' and l.starts_at<=now() and l.ends_at>now()) then
  update public.platform_courier_presence set is_available=false,updated_at=now() where user_id=v_user;
 end if;
 perform private.queue_maaref_notification(v_user,'platform-courier-leave:'||p_request_id::text||':'||p_decision,
  'delivery',case p_decision when 'approved' then 'تمت الموافقة على طلب الإجازة / الإيقاف' else 'تم رفض طلب الإجازة / الإيقاف' end,
  case p_decision when 'approved' then 'تم اعتماد طلبك. لن تستقبل مهام خلال الفترة المعتمدة.' else 'راجع إدارة معارف لمعرفة تفاصيل القرار.' end,
  'courier.html','{}');
 return jsonb_build_object('status',p_decision);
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
 if p_is_available and not public.is_platform_courier_scheduled_now(v_user) then raise exception 'خارج ساعات العمل المحددة لك حاليًا'; end if;
 if p_is_available and exists(select 1 from public.platform_courier_leave_requests l where l.courier_user_id=v_user
   and l.status='approved' and l.starts_at<=now() and l.ends_at>now()) then raise exception 'لديك إجازة أو إيقاف معتمد نشط'; end if;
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
    or exists(select 1 from public.restaurant_external_delivery_dispatch x where x.delivery_request_id=v_req.id)
    or exists(select 1 from public.organizations org where org.id=v_req.organization_id and org.account_type='restaurant') then
  return jsonb_build_object('state','restaurant_lane');
 end if;
 if exists(select 1 from public.delivery_courier_assignments a where a.delivery_request_id=v_req.id
   and a.status in ('offered','accepted','heading_to_pickup','picked_up','heading_to_customer','delivered')) then
  return jsonb_build_object('state','company_assignment_active');
 end if;
 if not (v_req.delivery_priority='urgent' or (v_req.status='open' and v_req.created_at<=now()-interval '30 minutes')) then
  return jsonb_build_object('state','not_due');
 end if;
 select * into v_assignment from public.platform_delivery_assignments where delivery_request_id=v_req.id for update;
 if v_assignment.id is not null and v_assignment.status='offered' then
  select * into v_current_attempt from public.platform_delivery_dispatch_attempts where assignment_id=v_assignment.id and outcome='offered' order by attempt_number desc limit 1 for update;
  if v_current_attempt.id is not null and v_current_attempt.expires_at>now() then return jsonb_build_object('state','waiting','seconds_left',ceil(extract(epoch from(v_current_attempt.expires_at-now())))::int); end if;
  if v_current_attempt.id is not null then update public.platform_delivery_dispatch_attempts set outcome='no_response',responded_at=now() where id=v_current_attempt.id; end if;
  update public.platform_delivery_assignments set status='declined',responded_at=now(),updated_at=now() where id=v_assignment.id;
 end if;
 select coalesce(rd.pickup_latitude,pl.pickup_latitude),coalesce(rd.pickup_longitude,pl.pickup_longitude) into v_pick_lat,v_pick_lng
 from public.service_requests r left join public.delivery_route_details rd on rd.delivery_request_id=r.id
 left join public.delivery_request_pickup_locations pl on pl.delivery_request_id=r.id where r.id=v_req.id;
 select p.user_id into v_next from public.platform_courier_profiles p
 join public.platform_courier_presence pr on pr.user_id=p.user_id
 where p.approval_status='approved' and pr.is_available=true and pr.location_permission='granted'
  and pr.last_seen_at>now()-interval '3 minutes' and pr.current_latitude is not null and pr.current_longitude is not null
  and public.is_platform_courier_scheduled_now(p.user_id)
  and not exists(select 1 from public.platform_courier_leave_requests l where l.courier_user_id=p.user_id
    and l.status='approved' and l.starts_at<=now() and l.ends_at>now())
  and not exists(select 1 from public.memberships m join public.organizations o on o.id=m.organization_id
    where m.user_id=p.user_id and m.member_role='staff' and o.account_type='delivery_company')
  and (cardinality(p.service_areas)=0 or exists(select 1 from unnest(p.service_areas) area
    where private.normalize_maaref_city(area)=private.normalize_maaref_city(coalesce(v_req.city,pr.current_city,''))
       or private.normalize_maaref_city(area) like '%'||private.normalize_maaref_city(coalesce(v_req.city,pr.current_city,''))||'%'
       or private.normalize_maaref_city(coalesce(v_req.city,pr.current_city,'')) like '%'||private.normalize_maaref_city(area)||'%'))
  and not exists(select 1 from public.platform_delivery_dispatch_attempts x where x.delivery_request_id=v_req.id and x.courier_user_id=p.user_id)
  and (select count(*) from public.platform_delivery_assignments a where a.courier_user_id=p.user_id
    and a.status in ('accepted','heading_to_pickup','picked_up','heading_to_customer'))<2
 order by case when v_pick_lat is not null then (pr.current_latitude-v_pick_lat)^2+power((pr.current_longitude-v_pick_lng)*cos(radians(v_pick_lat)),2) else 999999 end,
  (select count(*) from public.platform_delivery_assignments a where a.courier_user_id=p.user_id and a.status in ('accepted','heading_to_pickup','picked_up','heading_to_customer')),
  pr.last_seen_at desc limit 1;
 if v_next is null then return jsonb_build_object('state','no_available_courier'); end if;
 if v_assignment.id is null then
  insert into public.platform_delivery_assignments(delivery_request_id,courier_user_id,status,offered_at,updated_at) values(v_req.id,v_next,'offered',now(),now()) returning * into v_assignment;
 else
  update public.platform_delivery_assignments set courier_user_id=v_next,status='offered',offered_at=now(),responded_at=null,picked_up_at=null,delivered_at=null,updated_at=now() where id=v_assignment.id returning * into v_assignment;
 end if;
 select coalesce(max(attempt_number),0)+1 into v_next_no from public.platform_delivery_dispatch_attempts where delivery_request_id=v_req.id;
 insert into public.platform_delivery_dispatch_attempts(delivery_request_id,assignment_id,courier_user_id,attempt_number) values(v_req.id,v_assignment.id,v_next,v_next_no);
 insert into public.platform_delivery_events(assignment_id,event_type,details) values(v_assignment.id,'offered',jsonb_build_object('courier_user_id',v_next,'attempt_number',v_next_no,'response_seconds',45));
 perform private.queue_maaref_notification(v_next,'platform-courier-offer:'||v_assignment.id::text||':'||v_next_no::text,'delivery','مهمة توصيل جديدة من معارف',
  left(coalesce(v_req.title,'طلب توصيل')||' · أمامك 45 ثانية للقبول أو الاعتذار. افتح بوابة المندوب الآن.',220),
  'courier.html',jsonb_build_object('assignment_id',v_assignment.id,'request_id',v_req.id,'attempt_number',v_next_no,'response_seconds',45));
 return jsonb_build_object('state','offered','assignment_id',v_assignment.id,'courier_user_id',v_next,'attempt_number',v_next_no,'response_seconds',45);
end;
$fn$;
revoke all on function public.is_platform_courier_scheduled_now(uuid) from public,anon;
revoke all on function public.list_my_platform_courier_hours() from public,anon;
revoke all on function public.save_my_platform_courier_hours(jsonb) from public,anon;
revoke all on function public.list_my_platform_courier_leave_requests() from public,anon;
revoke all on function public.create_platform_courier_leave_request(text,timestamptz,timestamptz,text) from public,anon;
revoke all on function public.admin_list_platform_courier_leaves() from public,anon;
revoke all on function public.admin_review_platform_courier_leave(uuid,text,text) from public,anon;
grant execute on function public.is_platform_courier_scheduled_now(uuid) to authenticated,service_role;
grant execute on function public.list_my_platform_courier_hours() to authenticated;
grant execute on function public.save_my_platform_courier_hours(jsonb) to authenticated;
grant execute on function public.list_my_platform_courier_leave_requests() to authenticated;
grant execute on function public.create_platform_courier_leave_request(text,timestamptz,timestamptz,text) to authenticated;
grant execute on function public.admin_list_platform_courier_leaves() to authenticated;
grant execute on function public.admin_review_platform_courier_leave(uuid,text,text) to authenticated;
