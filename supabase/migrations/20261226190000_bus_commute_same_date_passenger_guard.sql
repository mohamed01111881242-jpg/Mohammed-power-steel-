-- Prevent one passenger from being reserved by multiple vehicles on the same service date.
-- Passenger rows are locked in deterministic order before checking dated allocations,
-- so competing drivers serialize on the same passenger even when occurrences differ.
-- Rejected and expired allocations remain historical and do not block a later offer.

create or replace function public.bus_commute_driver_offer_passengers(
  p_commute_request_id uuid,
  p_occurrence_id uuid,
  p_passenger_ids uuid[]
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_uid uuid := (select auth.uid());
  v_driver public.bus_driver_profiles;
  v_occurrence public.bus_commute_occurrences;
  v_request public.bus_commute_requests;
  v_offer_id uuid;
  v_existing_reserved integer := 0;
  v_requested integer := 0;
begin
  if v_uid is null then raise exception 'سجل الدخول أولاً' using errcode='42501'; end if;
  if p_commute_request_id is null or p_occurrence_id is null
     or p_passenger_ids is null or cardinality(p_passenger_ids) < 1
     or cardinality(p_passenger_ids) > 100 then
    raise exception 'بيانات توزيع الركاب غير مكتملة';
  end if;
  if cardinality(p_passenger_ids) <> (select count(distinct x) from unnest(p_passenger_ids) x) then
    raise exception 'قائمة الركاب تحتوي على تكرار';
  end if;

  select * into v_driver from public.bus_driver_profiles
  where user_id=v_uid for update;
  if not found or v_driver.approval_status <> 'approved' or not v_driver.is_active
     or coalesce(v_driver.vehicle_seats,0) < 1 then
    raise exception 'حساب السائق أو سعة المركبة غير معتمدين';
  end if;

  select * into v_occurrence from public.bus_commute_occurrences
  where id=p_occurrence_id and driver_id=v_uid
  for update;
  if not found or v_occurrence.status not in ('scheduled','offered') then
    raise exception 'الرحلة غير متاحة لهذا السائق';
  end if;

  select * into v_request from public.bus_commute_requests
  where id=p_commute_request_id and status in ('submitted','partially_allocated')
  for share;
  if not found or v_request.route_id <> v_occurrence.route_id
     or v_occurrence.service_date < v_request.starts_on
     or v_occurrence.service_date > v_request.ends_on
     or extract(dow from v_occurrence.service_date)::smallint <> all(v_request.weekdays) then
    raise exception 'الرحلة لا تطابق طلب المجموعة أو أيامه';
  end if;

  select count(*)::integer into v_requested
  from public.bus_commute_passengers p
  where p.id=any(p_passenger_ids) and p.commute_request_id=v_request.id;
  if v_requested <> cardinality(p_passenger_ids) then
    raise exception 'بعض الركاب لا يتبعون طلب المجموعة';
  end if;

  -- Serialize competing drivers by locking the same passenger rows in a stable order.
  perform p.id
  from public.bus_commute_passengers p
  where p.id=any(p_passenger_ids)
    and p.commute_request_id=v_request.id
  order by p.id
  for update;

  -- A passenger may have only one active offer/accepted seat on a given service date,
  -- regardless of which occurrence or driver owns that allocation.
  if exists (
    select 1
    from public.bus_commute_allocation_passengers ap
    join public.bus_commute_allocations a
      on a.id=ap.allocation_id and a.occurrence_id=ap.occurrence_id
    join public.bus_commute_occurrences occupied
      on occupied.id=a.occurrence_id
    where ap.passenger_id=any(p_passenger_ids)
      and occupied.service_date=v_occurrence.service_date
      and (a.status='accepted' or (a.status='offered' and a.expires_at>now()))
  ) then
    raise exception 'أحد الركاب لديه بالفعل عرض نشط أو مقعد مقبول في سيارة أخرى في تاريخ الخدمة نفسه';
  end if;

  select count(*)::integer into v_existing_reserved
  from public.bus_commute_allocation_passengers ap
  join public.bus_commute_allocations a
    on a.id=ap.allocation_id and a.occurrence_id=ap.occurrence_id
  where a.driver_id=v_uid and a.occurrence_id=v_occurrence.id
    and (a.status='accepted' or (a.status='offered' and a.expires_at>now()));

  if v_existing_reserved + v_requested > v_driver.vehicle_seats then
    raise exception 'المقاعد المتاحة لهذه السيارة % من إجمالي %',
      greatest(v_driver.vehicle_seats-v_existing_reserved,0), v_driver.vehicle_seats;
  end if;

  insert into public.bus_commute_allocations(
    commute_request_id, occurrence_id, driver_id, status, expires_at
  ) values (
    v_request.id, v_occurrence.id, v_uid, 'offered', now()+interval '15 minutes'
  ) returning id into v_offer_id;

  insert into public.bus_commute_allocation_passengers(
    allocation_id, occurrence_id, passenger_id
  )
  select v_offer_id, v_occurrence.id, p.id
  from public.bus_commute_passengers p
  where p.id=any(p_passenger_ids) and p.commute_request_id=v_request.id;

  update public.bus_commute_occurrences
  set status='offered', updated_at=now()
  where id=v_occurrence.id and status='scheduled';

  update public.bus_commute_requests r
  set status=case
    when not exists (
      select 1
      from public.bus_commute_passengers p
      where p.commute_request_id=r.id
        and not exists (
          select 1
          from public.bus_commute_allocation_passengers ap
          join public.bus_commute_allocations a
            on a.id=ap.allocation_id and a.occurrence_id=ap.occurrence_id
          where ap.passenger_id=p.id
            and (a.status='accepted' or (a.status='offered' and a.expires_at>now()))
        )
    ) then 'allocated'
    when exists (
      select 1
      from public.bus_commute_passengers p
      join public.bus_commute_allocation_passengers ap on ap.passenger_id=p.id
      join public.bus_commute_allocations a
        on a.id=ap.allocation_id and a.occurrence_id=ap.occurrence_id
      where p.commute_request_id=r.id
        and (a.status='accepted' or (a.status='offered' and a.expires_at>now()))
    ) then 'partially_allocated'
    else 'submitted'
  end,
  updated_at=now()
  where r.id=v_request.id;

  return v_offer_id;
end;
$function$;

revoke all on function public.bus_commute_driver_offer_passengers(uuid,uuid,uuid[])
  from public, anon;
grant execute on function public.bus_commute_driver_offer_passengers(uuid,uuid,uuid[])
  to authenticated;

comment on function public.bus_commute_driver_offer_passengers(uuid,uuid,uuid[]) is
  'Offers passengers only when they have no active offer or accepted allocation on the same service date; passenger row locks serialize competing drivers.';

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

revoke all on function public.bus_commute_driver_list_open_requests(uuid)
  from public, anon;
grant execute on function public.bus_commute_driver_list_open_requests(uuid)
  to authenticated;

comment on function public.bus_commute_driver_list_open_requests(uuid) is
  'Lists only passengers without an active offer or accepted allocation on the selected occurrence service date, regardless of assigned driver.';



-- Return one row per passenger per scheduled service date, including dates
-- with no occurrence/offer yet. This gives the organization a daily ledger.
create or replace function public.bus_commute_requester_list_status()
returns table (
  request_id uuid,
  request_name text,
  organization_name text,
  direction text,
  starts_on date,
  ends_on date,
  request_status text,
  passenger_id uuid,
  passenger_name text,
  service_date date,
  allocation_id uuid,
  allocation_status text,
  driver_name text,
  vehicle_type text,
  plate_number text,
  vehicle_seats integer,
  accepted_seats integer,
  offered_seats integer,
  remaining_seats integer,
  offer_expires_at timestamptz
)
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_uid uuid := (select auth.uid());
begin
  if v_uid is null then
    raise exception 'سجل الدخول أولاً' using errcode='42501';
  end if;

  return query
  select
    r.id,r.request_name,r.organization_name,r.direction,r.starts_on,r.ends_on,r.status,
    p.id,p.display_name,calendar.service_date,
    latest.allocation_id,latest.allocation_status,latest.driver_name,
    latest.vehicle_type,latest.plate_number,latest.vehicle_seats,
    coalesce(latest.accepted_seats,0),coalesce(latest.offered_seats,0),
    greatest(coalesce(latest.vehicle_seats,0)-coalesce(latest.accepted_seats,0)
      -coalesce(latest.offered_seats,0),0),
    latest.offer_expires_at
  from public.bus_commute_requests r
  join public.bus_commute_passengers p on p.commute_request_id=r.id
  cross join lateral (
    select dates.service_day::date as service_date
    from generate_series(r.starts_on::timestamp,r.ends_on::timestamp,interval '1 day')
      as dates(service_day)
    where extract(dow from dates.service_day)::smallint=any(r.weekdays)
  ) calendar
  left join lateral (
    select a.id as allocation_id,
      case when a.status='offered' and a.expires_at<=now() then 'expired' else a.status end as allocation_status,
      coalesce(nullif(btrim(d.full_name),''),'سائق بدون اسم') as driver_name,
      d.vehicle_type,d.plate_number,d.vehicle_seats,
      (select count(*)::integer
       from public.bus_commute_allocation_passengers ap2
       join public.bus_commute_allocations a2 on a2.id=ap2.allocation_id and a2.occurrence_id=ap2.occurrence_id
       where a2.id=a.id and a2.status='accepted') as accepted_seats,
      (select count(*)::integer
       from public.bus_commute_allocation_passengers ap2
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
  from public, anon;
grant execute on function public.bus_commute_requester_list_status()
  to authenticated;

comment on function public.bus_commute_requester_list_status() is
  'Returns an owner-scoped daily passenger ledger for each requested service date, including the latest offer/driver/vehicle and seat availability without exposing auth identifiers.';
