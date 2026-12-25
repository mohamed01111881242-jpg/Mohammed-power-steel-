-- Group commute requests and partial offers to multiple vehicles.
-- Additive RPC layer; legacy one-off bus booking flow is not modified.

create or replace function public.bus_commute_submit_group_request(
  p_request_name text,
  p_organization_name text,
  p_route_id uuid,
  p_direction text,
  p_pickup_stop_id uuid,
  p_dropoff_stop_id uuid,
  p_starts_on date,
  p_ends_on date,
  p_weekdays smallint[],
  p_passengers jsonb
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_uid uuid := (select auth.uid());
  v_route public.bus_routes;
  v_request_id uuid;
  v_item jsonb;
  v_name text;
  v_passenger_uid uuid;
  v_count integer := 0;
begin
  if v_uid is null then raise exception 'سجل الدخول أولاً' using errcode='42501'; end if;
  if nullif(btrim(coalesce(p_request_name,'')),'') is null
     or char_length(btrim(p_request_name)) not between 3 and 160 then
    raise exception 'اكتب اسمًا صحيحًا لطلب المجموعة';
  end if;
  if p_direction not in ('outbound','return') or p_route_id is null then
    raise exception 'حدد اتجاه الرحلة وخط السير';
  end if;
  if p_starts_on is null or p_ends_on is null or p_ends_on < p_starts_on
     or p_ends_on > p_starts_on + 90 then
    raise exception 'فترة الطلب يجب أن تكون من يوم إلى 90 يومًا';
  end if;
  if p_weekdays is null or cardinality(p_weekdays) not between 1 and 7
     or not (p_weekdays <@ array[0,1,2,3,4,5,6]::smallint[]) then
    raise exception 'حدد أيام التشغيل بشكل صحيح';
  end if;
  if jsonb_typeof(p_passengers) <> 'array'
     or jsonb_array_length(p_passengers) < 1
     or jsonb_array_length(p_passengers) > 100 then
    raise exception 'أدخل أسماء من راكب واحد إلى 100 راكب';
  end if;

  select * into v_route from public.bus_routes
  where id=p_route_id and is_active and direction=p_direction
  for share;
  if not found then raise exception 'خط السير غير نشط أو لا يطابق اتجاه الرحلة'; end if;

  if p_pickup_stop_id is not null and not exists (
    select 1 from public.bus_route_stops s where s.id=p_pickup_stop_id
      and s.route_id=p_route_id and s.is_active
  ) then raise exception 'محطة الركوب لا تتبع خط السير النشط'; end if;
  if p_dropoff_stop_id is not null and not exists (
    select 1 from public.bus_route_stops s where s.id=p_dropoff_stop_id
      and s.route_id=p_route_id and s.is_active
  ) then raise exception 'محطة النزول لا تتبع خط السير النشط'; end if;
  if p_pickup_stop_id is not null and p_pickup_stop_id=p_dropoff_stop_id then
    raise exception 'محطة الركوب والنزول يجب أن يختلفا';
  end if;

  insert into public.bus_commute_requests(
    requester_user_id, organization_name, request_name, route_id, direction,
    pickup_stop_id, dropoff_stop_id, starts_on, ends_on, weekdays, status
  ) values (
    v_uid, nullif(btrim(p_organization_name),''), btrim(p_request_name),
    p_route_id, p_direction, p_pickup_stop_id, p_dropoff_stop_id,
    p_starts_on, p_ends_on,
    (select array_agg(distinct d order by d) from unnest(p_weekdays) d),
    'submitted'
  ) returning id into v_request_id;

  for v_item in select value from jsonb_array_elements(p_passengers)
  loop
    v_name := nullif(btrim(coalesce(v_item->>'display_name','')),'');
    if v_name is null or char_length(v_name) not between 2 and 120 then
      raise exception 'اسم أحد الركاب غير صحيح';
    end if;
    v_passenger_uid := nullif(v_item->>'passenger_user_id','')::uuid;
    insert into public.bus_commute_passengers(
      commute_request_id, passenger_user_id, display_name
    ) values (v_request_id, v_passenger_uid, v_name);
    v_count := v_count + 1;
  end loop;

  return v_request_id;
end;
$function$;

revoke all on function public.bus_commute_submit_group_request(
  text,text,uuid,text,uuid,uuid,date,date,smallint[],jsonb
) from public, anon;
grant execute on function public.bus_commute_submit_group_request(
  text,text,uuid,text,uuid,uuid,date,date,smallint[],jsonb
) to authenticated;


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

  if exists (
    select 1 from public.bus_commute_allocation_passengers ap
    where ap.passenger_id=any(p_passenger_ids)
      and ap.occurrence_id=v_occurrence.id
  ) then
    raise exception 'أحد الركاب تم توزيعه بالفعل على هذه الرحلة';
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
      select 1 from public.bus_commute_passengers p
      where p.commute_request_id=r.id
        and not exists (
          select 1 from public.bus_commute_allocation_passengers ap
          join public.bus_commute_allocations a
            on a.id=ap.allocation_id and a.occurrence_id=ap.occurrence_id
          where ap.passenger_id=p.id and a.status in ('offered','accepted')
        )
    ) then 'allocated'
    else 'partially_allocated'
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

comment on function public.bus_commute_submit_group_request(text,text,uuid,text,uuid,uuid,date,date,smallint[],jsonb) is
  'Creates a recurring group commute request and passenger roster atomically.';
comment on function public.bus_commute_driver_offer_passengers(uuid,uuid,uuid[]) is
  'Driver offers a selected passenger subset for a matching dated occurrence; offered and accepted seats reserve vehicle capacity.';
