-- Organization-side post-submission controls with immutable operational history.
-- Passenger edits/removals are blocked while any active/accepted allocation exists.
-- A single service date can be cancelled without cancelling the whole request.

alter table public.bus_commute_passengers
  add column if not exists is_active boolean not null default true;

create table if not exists public.bus_commute_cancelled_service_days (
  commute_request_id uuid not null references public.bus_commute_requests(id) on delete restrict,
  service_date date not null,
  cancelled_by uuid not null references auth.users(id) on delete restrict,
  cancelled_at timestamptz not null default now(),
  reason text,
  primary key (commute_request_id, service_date)
);

create table if not exists public.bus_commute_request_change_log (
  id uuid primary key default gen_random_uuid(),
  commute_request_id uuid not null references public.bus_commute_requests(id) on delete restrict,
  passenger_id uuid references public.bus_commute_passengers(id) on delete restrict,
  service_date date,
  actor_user_id uuid not null references auth.users(id) on delete restrict,
  action text not null check (action in ('passenger_renamed','passenger_removed','service_day_cancelled')),
  before_data jsonb not null default '{}'::jsonb,
  after_data jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);

alter table public.bus_commute_request_change_log
  drop constraint if exists bus_commute_request_change_log_action_check;
alter table public.bus_commute_request_change_log
  add constraint bus_commute_request_change_log_action_check
  check (action in ('passenger_renamed','passenger_removed','service_day_cancelled','distribution_reopened'));

create index if not exists bus_commute_change_log_request_created_idx
  on public.bus_commute_request_change_log(commute_request_id, created_at desc);

create or replace function public.bus_commute_requester_manage_passenger(
  p_passenger_id uuid,
  p_action text,
  p_display_name text default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_uid uuid := (select auth.uid());
  v_request_id uuid;
  v_old_name text;
  v_is_active boolean;
begin
  if v_uid is null then raise exception 'سجل الدخول أولاً' using errcode='42501'; end if;
  if p_passenger_id is null or p_action is null or p_action not in ('rename','remove') then
    raise exception 'طلب تعديل الراكب غير صحيح';
  end if;
  if p_action='rename' and (nullif(btrim(coalesce(p_display_name,'')),'') is null
     or char_length(btrim(p_display_name)) not between 2 and 120) then
    raise exception 'اسم الراكب يجب أن يكون من حرفين إلى 120 حرفًا';
  end if;

  select p.commute_request_id,p.display_name,p.is_active
    into v_request_id,v_old_name,v_is_active
  from public.bus_commute_passengers p
  join public.bus_commute_requests r on r.id=p.commute_request_id
  where p.id=p_passenger_id and r.requester_user_id=v_uid
  for update of r,p;
  if not found then raise exception 'الراكب غير موجود ضمن طلب تملكه'; end if;
  if not v_is_active then raise exception 'الراكب غير نشط بالفعل'; end if;

  if exists (
    select 1 from public.bus_commute_allocation_passengers ap
    join public.bus_commute_allocations a on a.id=ap.allocation_id and a.occurrence_id=ap.occurrence_id
    where ap.passenger_id=p_passenger_id
      and (a.status='accepted' or (a.status='offered' and a.expires_at>now()))
  ) then
    raise exception 'لا يمكن تعديل أو إزالة راكب لديه عرض نشط أو تخصيص مقبول؛ عالج التخصيص أولاً';
  end if;

  if p_action='rename' then
    update public.bus_commute_passengers set display_name=btrim(p_display_name)
    where id=p_passenger_id;
    insert into public.bus_commute_request_change_log(
      commute_request_id,passenger_id,actor_user_id,action,before_data,after_data
    ) values (
      v_request_id,p_passenger_id,v_uid,'passenger_renamed',
      jsonb_build_object('display_name',v_old_name),
      jsonb_build_object('display_name',btrim(p_display_name))
    );
  else
    update public.bus_commute_passengers set is_active=false where id=p_passenger_id;
    insert into public.bus_commute_request_change_log(
      commute_request_id,passenger_id,actor_user_id,action,before_data,after_data
    ) values (
      v_request_id,p_passenger_id,v_uid,'passenger_removed',
      jsonb_build_object('display_name',v_old_name,'is_active',true),
      jsonb_build_object('display_name',v_old_name,'is_active',false)
    );
  end if;
end;
$function$;

revoke all on function public.bus_commute_requester_manage_passenger(uuid,text,text)
  from public,anon;
grant execute on function public.bus_commute_requester_manage_passenger(uuid,text,text)
  to authenticated;

create or replace function public.bus_commute_requester_cancel_service_day(
  p_request_id uuid,
  p_service_date date,
  p_reason text default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_uid uuid := (select auth.uid());
  v_request public.bus_commute_requests;
begin
  if v_uid is null then raise exception 'سجل الدخول أولاً' using errcode='42501'; end if;
  if p_request_id is null or p_service_date is null then
    raise exception 'حدد الطلب وتاريخ التشغيل';
  end if;

  select * into v_request
  from public.bus_commute_requests
  where id=p_request_id and requester_user_id=v_uid
  for update;
  if not found then raise exception 'الطلب غير موجود أو لا تملكه' using errcode='42501'; end if;
  if v_request.status in ('cancelled','completed') then
    raise exception 'لا يمكن إلغاء يوم من طلب مغلق';
  end if;
  if p_service_date<v_request.starts_on or p_service_date>v_request.ends_on
     or extract(dow from p_service_date)::smallint <> all(v_request.weekdays) then
    raise exception 'التاريخ ليس من أيام تشغيل هذا الطلب';
  end if;
  if exists (
    select 1 from public.bus_commute_allocations a
    join public.bus_commute_occurrences o on o.id=a.occurrence_id
    where a.commute_request_id=v_request.id and o.service_date=p_service_date
      and a.status='accepted'
  ) then
    raise exception 'لا يمكن إلغاء هذا اليوم لوجود ركاب تم قبولهم؛ تواصل مع السائق لمعالجة التخصيص أولاً';
  end if;

  if exists (select 1 from public.bus_commute_cancelled_service_days c
             where c.commute_request_id=v_request.id and c.service_date=p_service_date) then
    raise exception 'يوم التشغيل ملغي بالفعل';
  end if;

  insert into public.bus_commute_cancelled_service_days(
    commute_request_id,service_date,cancelled_by,reason
  ) values (
    v_request.id,p_service_date,v_uid,nullif(btrim(coalesce(p_reason,'')),'')
  )
  on conflict (commute_request_id,service_date) do nothing;

  update public.bus_commute_allocations a
  set status='cancelled',responded_at=now(),updated_at=now()
  from public.bus_commute_occurrences o
  where o.id=a.occurrence_id and a.commute_request_id=v_request.id
    and o.service_date=p_service_date and a.status='offered' and a.expires_at>now();

  insert into public.bus_commute_request_change_log(
    commute_request_id,service_date,actor_user_id,action,before_data,after_data
  ) values (
    v_request.id,p_service_date,v_uid,'service_day_cancelled',
    jsonb_build_object('cancelled',false),
    jsonb_build_object('cancelled',true,'reason',nullif(btrim(coalesce(p_reason,'')),''))
  )
  on conflict do nothing;
end;
$function$;

revoke all on function public.bus_commute_requester_cancel_service_day(uuid,date,text)
  from public,anon;
grant execute on function public.bus_commute_requester_cancel_service_day(uuid,date,text)
  to authenticated;

-- Database-level guard closes the race between a day cancellation and a driver's offer.
create or replace function public.bus_commute_guard_allocation_request_state()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_service_date date;
begin
  select o.service_date into v_service_date
  from public.bus_commute_occurrences o
  where o.id=new.occurrence_id;
  if exists (
    select 1 from public.bus_commute_cancelled_service_days c
    where c.commute_request_id=new.commute_request_id
      and c.service_date=v_service_date
  ) then
    raise exception 'يوم التشغيل هذا ملغي من المنشأة';
  end if;
  return new;
end;
$function$;

drop trigger if exists bus_commute_allocation_request_state_guard
  on public.bus_commute_allocations;
create trigger bus_commute_allocation_request_state_guard
before insert or update of commute_request_id,occurrence_id
on public.bus_commute_allocations
for each row execute function public.bus_commute_guard_allocation_request_state();

create or replace function public.bus_commute_guard_active_passenger()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if not exists (
    select 1 from public.bus_commute_passengers p
    where p.id=new.passenger_id and p.commute_request_id=(
      select a.commute_request_id from public.bus_commute_allocations a
      where a.id=new.allocation_id and a.occurrence_id=new.occurrence_id
    ) and p.is_active
  ) then
    raise exception 'الراكب غير نشط أو لا يتبع طلب النقل المحدد';
  end if;
  return new;
end;
$function$;

drop trigger if exists bus_commute_active_passenger_guard
  on public.bus_commute_allocation_passengers;
create trigger bus_commute_active_passenger_guard
before insert or update of passenger_id,allocation_id,occurrence_id
on public.bus_commute_allocation_passengers
for each row execute function public.bus_commute_guard_active_passenger();

-- PostgreSQL cannot change OUT-column shape with CREATE OR REPLACE; drop/recreate this RPC.
drop function if exists public.bus_commute_requester_list_status();

-- Owner-scoped daily ledger now includes the day-cancellation state.
create function public.bus_commute_requester_list_status()
returns table (
  request_id uuid, request_name text, organization_name text, direction text,
  starts_on date, ends_on date, request_status text, passenger_id uuid,
  passenger_name text, service_date date, service_day_cancelled boolean,
  allocation_id uuid, allocation_status text, driver_name text, vehicle_type text,
  plate_number text, vehicle_seats integer, accepted_seats integer,
  offered_seats integer, remaining_seats integer, offer_expires_at timestamptz
)
language plpgsql
security definer
set search_path = ''
as $function$
declare v_uid uuid := (select auth.uid());
begin
  if v_uid is null then raise exception 'سجل الدخول أولاً' using errcode='42501'; end if;
  return query
  select r.id,r.request_name,r.organization_name,r.direction,r.starts_on,r.ends_on,r.status,
    p.id,p.display_name,calendar.service_date,(cancelled.service_date is not null),
    latest.allocation_id,latest.allocation_status,latest.driver_name,latest.vehicle_type,
    latest.plate_number,latest.vehicle_seats,coalesce(latest.accepted_seats,0),
    coalesce(latest.offered_seats,0),
    greatest(coalesce(latest.vehicle_seats,0)-coalesce(latest.accepted_seats,0)
      -coalesce(latest.offered_seats,0),0),latest.offer_expires_at
  from public.bus_commute_requests r
  join public.bus_commute_passengers p on p.commute_request_id=r.id and p.is_active
  cross join lateral (
    select dates.service_day::date as service_date
    from generate_series(r.starts_on::timestamp,r.ends_on::timestamp,interval '1 day')
      as dates(service_day)
    where extract(dow from dates.service_day)::smallint=any(r.weekdays)
  ) calendar
  left join public.bus_commute_cancelled_service_days cancelled
    on cancelled.commute_request_id=r.id and cancelled.service_date=calendar.service_date
  left join lateral (
    select a.id as allocation_id,
      case when a.status='offered' and a.expires_at<=now() then 'expired' else a.status end as allocation_status,
      coalesce(nullif(btrim(d.full_name),''),'سائق بدون اسم') as driver_name,
      d.vehicle_type,d.plate_number,d.vehicle_seats,
      (select count(*)::integer from public.bus_commute_allocation_passengers ap2
       join public.bus_commute_allocations a2 on a2.id=ap2.allocation_id and a2.occurrence_id=ap2.occurrence_id
       where a2.id=a.id and a2.status='accepted') as accepted_seats,
      (select count(*)::integer from public.bus_commute_allocation_passengers ap2
       join public.bus_commute_allocations a2 on a2.id=ap2.allocation_id and a2.occurrence_id=ap2.occurrence_id
       where a2.id=a.id and a2.status='offered' and a2.expires_at>now()) as offered_seats,
      a.expires_at as offer_expires_at
    from public.bus_commute_allocation_passengers ap
    join public.bus_commute_allocations a on a.id=ap.allocation_id and a.occurrence_id=ap.occurrence_id
    join public.bus_commute_occurrences o on o.id=a.occurrence_id
    join public.bus_driver_profiles d on d.user_id=a.driver_id
    where ap.passenger_id=p.id and o.service_date=calendar.service_date
      and a.commute_request_id=r.id
    order by a.offered_at desc,a.created_at desc,a.id desc
    limit 1
  ) latest on true
  where r.requester_user_id=v_uid
  order by r.created_at desc,calendar.service_date,p.created_at,p.id;
end;
$function$;

revoke all on function public.bus_commute_requester_list_status()
  from public,anon;
grant execute on function public.bus_commute_requester_list_status()
  to authenticated;

comment on function public.bus_commute_requester_list_status() is
  'Returns owner-scoped daily passenger status including cancelled service dates; removed passengers and account identifiers are not exposed.';


-- Keep inactive passengers and cancelled service dates out of driver discovery.
create or replace function public.bus_commute_driver_list_open_requests(
  p_occurrence_id uuid
)
returns table (
  commute_request_id uuid,
  request_name text,
  organization_name text,
  direction text,
  service_date date,
  pickup_stop_id uuid,
  dropoff_stop_id uuid,
  passenger_count integer,
  passengers jsonb,
  request_status text
)
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_uid uuid := (select auth.uid());
  v_occurrence public.bus_commute_occurrences;
  v_driver public.bus_driver_profiles;
begin
  if v_uid is null then
    raise exception 'سجل الدخول أولاً' using errcode='42501';
  end if;

  select * into v_driver
  from public.bus_driver_profiles
  where user_id=v_uid
  for share;

  if not found or v_driver.approval_status <> 'approved' or not v_driver.is_active then
    raise exception 'حساب السائق غير معتمد أو غير نشط' using errcode='42501';
  end if;

  select * into v_occurrence
  from public.bus_commute_occurrences
  where id=p_occurrence_id and driver_id=v_uid
    and status in ('scheduled','offered')
  for share;

  if not found then
    raise exception 'الرحلة غير متاحة لهذا السائق' using errcode='42501';
  end if;

  return query
  select
    r.id,
    r.request_name,
    r.organization_name,
    r.direction,
    v_occurrence.service_date,
    r.pickup_stop_id,
    r.dropoff_stop_id,
    count(p.id)::integer,
    jsonb_agg(
      jsonb_build_object('id',p.id,'display_name',p.display_name)
      order by p.created_at,p.id
    ),
    r.status
  from public.bus_commute_requests r
  join public.bus_commute_passengers p on p.commute_request_id=r.id
  where r.status in ('submitted','partially_allocated')
    and r.route_id=v_occurrence.route_id
    and v_occurrence.service_date between r.starts_on and r.ends_on
    and extract(dow from v_occurrence.service_date)::smallint=any(r.weekdays)
    and p.is_active
    and not exists (
      select 1 from public.bus_commute_cancelled_service_days cancelled_day
      where cancelled_day.commute_request_id=r.id
        and cancelled_day.service_date=v_occurrence.service_date
    )
    and not exists (
      select 1
      from public.bus_commute_allocation_passengers ap
      join public.bus_commute_allocations a
        on a.id=ap.allocation_id and a.occurrence_id=ap.occurrence_id
      join public.bus_commute_occurrences occupied
        on occupied.id=a.occurrence_id
      where ap.passenger_id=p.id
        and occupied.service_date=v_occurrence.service_date
        and (a.status='accepted' or (a.status='offered' and a.expires_at>now()))
    )
  group by r.id
  having count(p.id)>0
  order by r.created_at;
end;
$function$;

revoke all on function public.bus_commute_driver_list_open_requests(uuid) from public,anon;
grant execute on function public.bus_commute_driver_list_open_requests(uuid) to authenticated;

-- Explicitly reopen a request for driver discovery on one date when active
-- passengers remain unallocated; the existing driver flow then offers only those seats.
create or replace function public.bus_commute_requester_reopen_unallocated_day(
  p_request_id uuid,
  p_service_date date
)
returns integer
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_uid uuid := (select auth.uid());
  v_request public.bus_commute_requests;
  v_count integer;
begin
  if v_uid is null then raise exception 'سجل الدخول أولاً' using errcode='42501'; end if;
  select * into v_request from public.bus_commute_requests
  where id=p_request_id and requester_user_id=v_uid for update;
  if not found then raise exception 'الطلب غير موجود أو لا تملكه' using errcode='42501'; end if;
  if v_request.status in ('cancelled','completed') then raise exception 'الطلب مغلق'; end if;
  if p_service_date<v_request.starts_on or p_service_date>v_request.ends_on
     or extract(dow from p_service_date)::smallint <> all(v_request.weekdays) then
    raise exception 'التاريخ ليس من أيام تشغيل هذا الطلب';
  end if;
  if exists (select 1 from public.bus_commute_cancelled_service_days c
             where c.commute_request_id=v_request.id and c.service_date=p_service_date) then
    raise exception 'لا يمكن إعادة التوزيع ليوم ملغي';
  end if;

  select count(*)::integer into v_count
  from public.bus_commute_passengers p
  where p.commute_request_id=v_request.id and p.is_active
    and not exists (
      select 1 from public.bus_commute_allocation_passengers ap
      join public.bus_commute_allocations a on a.id=ap.allocation_id and a.occurrence_id=ap.occurrence_id
      join public.bus_commute_occurrences o on o.id=a.occurrence_id
      where ap.passenger_id=p.id and o.service_date=p_service_date
        and (a.status='accepted' or (a.status='offered' and a.expires_at>now()))
    );
  if v_count=0 then raise exception 'لا يوجد ركاب غير موزعين في هذا اليوم'; end if;

  update public.bus_commute_requests set status='partially_allocated',updated_at=now()
  where id=v_request.id;
  insert into public.bus_commute_request_change_log(
    commute_request_id,service_date,actor_user_id,action,before_data,after_data
  ) values (
    v_request.id,p_service_date,v_uid,'distribution_reopened',
    jsonb_build_object('request_status',v_request.status),
    jsonb_build_object('request_status','partially_allocated','unallocated_passengers',v_count)
  );
  return v_count;
end;
$function$;

revoke all on function public.bus_commute_requester_reopen_unallocated_day(uuid,date)
  from public,anon;
grant execute on function public.bus_commute_requester_reopen_unallocated_day(uuid,date)
  to authenticated;

