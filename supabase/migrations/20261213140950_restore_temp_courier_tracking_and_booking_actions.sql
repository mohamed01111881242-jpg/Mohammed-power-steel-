-- Restore hosted temporary-courier actions and live-location schema required by
-- the later RPC hardening migration. All access is scoped to the assigned courier
-- and the active booking participants.
create table if not exists public.maaref_temp_courier_live_locations (
  booking_id uuid primary key references public.maaref_temp_courier_bookings(id) on delete cascade,
  courier_user_id uuid not null references auth.users(id) on delete restrict,
  latitude double precision not null check (latitude between -90 and 90),
  longitude double precision not null check (longitude between -180 and 180),
  accuracy_m double precision,
  recorded_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists maaref_temp_live_courier_updated_idx
  on public.maaref_temp_courier_live_locations(courier_user_id,updated_at desc);

alter table public.maaref_temp_courier_live_locations enable row level security;
revoke all on public.maaref_temp_courier_live_locations from public,anon,authenticated;
grant select on public.maaref_temp_courier_live_locations to authenticated;
grant all on public.maaref_temp_courier_live_locations to service_role;

drop policy if exists maaref_temp_live_location_active_participant_read
  on public.maaref_temp_courier_live_locations;
create policy maaref_temp_live_location_active_participant_read
on public.maaref_temp_courier_live_locations for select to authenticated
using (
  exists (
    select 1
    from public.maaref_temp_courier_bookings b
    where b.id=maaref_temp_courier_live_locations.booking_id
      and b.status='active'
      and (
        b.selected_courier_user_id=(select auth.uid())
        or b.requester_user_id=(select auth.uid())
        or exists (
          select 1 from public.memberships m
          where m.organization_id=b.requester_organization_id
            and m.user_id=(select auth.uid())
            and m.member_role=any(array['owner','admin','manager'])
        )
      )
      and exists (
        select 1 from public.maaref_temp_courier_attendance a
        where a.booking_id=b.id
          and a.work_date=timezone('Africa/Cairo',now())::date
          and a.checked_in_at is not null
          and a.checked_out_at is null
      )
  )
);

create or replace function public.cancel_temp_courier_booking(
  p_booking_id uuid,
  p_reason text default ''
)
returns jsonb
language plpgsql
security definer
set search_path=''
as $function$
declare
  b public.maaref_temp_courier_bookings%rowtype;
begin
  if auth.uid() is null then raise exception 'يجب تسجيل الدخول'; end if;
  select * into b from public.maaref_temp_courier_bookings where id=p_booking_id for update;
  if not found then raise exception 'الحجز غير موجود'; end if;
  if not (
    b.requester_user_id=auth.uid()
    or public.maaref_temp_courier_is_requester(auth.uid(),b.requester_organization_id)
  ) then
    raise exception 'الإلغاء متاح لصاحب الحجز أو مدير النشاط فقط';
  end if;
  if b.status not in ('open','booked') then
    raise exception 'لا يمكن إلغاء الحجز بعد بدء العمل؛ افتح اعتراضًا إذا لزم الأمر';
  end if;
  if b.status='booked' and b.starts_at<=now() then
    raise exception 'بدأ موعد العمل؛ استخدم الاعتراض بدل الإلغاء';
  end if;

  update public.maaref_temp_courier_bookings
  set status='cancelled',updated_at=now()
  where id=p_booking_id;

  update public.maaref_temp_courier_applications
  set status='withdrawn',updated_at=now()
  where booking_id=p_booking_id and status in ('submitted','accepted');

  insert into public.maaref_temp_courier_events(booking_id,actor_user_id,event_type,details)
  values(p_booking_id,auth.uid(),'booking_cancelled',jsonb_build_object('reason',left(coalesce(p_reason,''),500)));

  return jsonb_build_object('status','cancelled');
end
$function$;

create or replace function public.confirm_temp_courier_booking(p_booking_id uuid)
returns jsonb
language plpgsql
security definer
set search_path=''
as $function$
declare
  b public.maaref_temp_courier_bookings%rowtype;
  v_count integer;
  v_confirmed integer;
  v_total numeric;
begin
  if auth.uid() is null then raise exception 'يجب تسجيل الدخول'; end if;
  select * into b from public.maaref_temp_courier_bookings where id=p_booking_id for update;
  if not found then raise exception 'الحجز غير موجود'; end if;
  if not (
    b.requester_user_id=auth.uid()
    or b.selected_courier_user_id=auth.uid()
    or public.maaref_temp_courier_is_requester(auth.uid(),b.requester_organization_id)
  ) then
    raise exception 'غير مصرح لك بتأكيد هذا الحجز';
  end if;

  select count(*) into v_count
  from public.maaref_temp_courier_attendance
  where booking_id=b.id and checked_out_at is not null;

  select count(*) into v_confirmed
  from public.maaref_temp_courier_attendance
  where booking_id=b.id and checked_out_at is not null
    and requester_confirmed_at is not null and courier_confirmed_at is not null;

  if v_count<b.work_days or v_confirmed<>v_count then
    raise exception 'يجب أن يؤكد الطرفان كل وردية يومية من سجل الحضور أولًا';
  end if;

  v_total:=case
    when b.pay_model='fixed_hour' then b.accepted_amount_egp*b.hours_per_day*b.work_days
    when b.pay_model='fixed_day' then b.accepted_amount_egp*b.work_days
    else b.accepted_amount_egp
  end;
  if v_total is null or v_total<=0 then raise exception 'لا يوجد أجر متفق عليه'; end if;

  update public.maaref_temp_courier_bookings
  set status='completed',
      requester_confirmed_at=coalesce(requester_confirmed_at,now()),
      courier_confirmed_at=coalesce(courier_confirmed_at,now()),
      updated_at=now()
  where id=b.id;

  insert into public.maaref_temp_courier_settlements(booking_id,payer_user_id,payee_user_id,amount_egp)
  values(b.id,b.requester_user_id,b.selected_courier_user_id,v_total)
  on conflict(booking_id) do nothing;

  return jsonb_build_object('status','completed','amount_egp',v_total);
end
$function$;

create or replace function public.update_temp_courier_live_location(
  p_booking_id uuid,
  p_latitude double precision,
  p_longitude double precision,
  p_accuracy_m double precision default null
)
returns jsonb
language plpgsql
security definer
set search_path=''
as $function$
declare
  b public.maaref_temp_courier_bookings%rowtype;
begin
  if auth.uid() is null then raise exception 'يجب تسجيل الدخول'; end if;
  if p_latitude is null or p_longitude is null
     or p_latitude not between -90 and 90
     or p_longitude not between -180 and 180 then
    raise exception 'إحداثيات الموقع غير صالحة';
  end if;
  if p_accuracy_m is not null and (p_accuracy_m<0 or p_accuracy_m>10000) then
    raise exception 'دقة الموقع غير صالحة';
  end if;

  select * into b
  from public.maaref_temp_courier_bookings
  where id=p_booking_id and selected_courier_user_id=auth.uid() and status='active';

  if not found or not exists (
    select 1 from public.maaref_temp_courier_attendance a
    where a.booking_id=p_booking_id
      and a.work_date=timezone('Africa/Cairo',now())::date
      and a.checked_in_at is not null and a.checked_out_at is null
  ) then
    raise exception 'مشاركة الموقع متاحة أثناء الوردية النشطة فقط';
  end if;

  insert into public.maaref_temp_courier_live_locations(
    booking_id,courier_user_id,latitude,longitude,accuracy_m,recorded_at,updated_at
  )
  values(p_booking_id,auth.uid(),p_latitude,p_longitude,p_accuracy_m,now(),now())
  on conflict(booking_id) do update
  set courier_user_id=excluded.courier_user_id,
      latitude=excluded.latitude,
      longitude=excluded.longitude,
      accuracy_m=excluded.accuracy_m,
      recorded_at=now(),
      updated_at=now();

  return jsonb_build_object('updated',true,'recorded_at',now());
end
$function$;

create or replace function public.get_temp_courier_live_location(p_booking_id uuid)
returns table(latitude double precision,longitude double precision,accuracy_m double precision,recorded_at timestamptz)
language plpgsql
stable
security definer
set search_path=''
as $function$
begin
  if auth.uid() is null then raise exception 'يجب تسجيل الدخول'; end if;
  if not exists (
    select 1
    from public.maaref_temp_courier_bookings b
    where b.id=p_booking_id and b.status='active'
      and (
        b.selected_courier_user_id=auth.uid()
        or b.requester_user_id=auth.uid()
        or exists (
          select 1 from public.memberships m
          where m.organization_id=b.requester_organization_id
            and m.user_id=auth.uid()
            and m.member_role in ('owner','admin','manager')
        )
      )
      and exists (
        select 1 from public.maaref_temp_courier_attendance a
        where a.booking_id=b.id
          and a.work_date=timezone('Africa/Cairo',now())::date
          and a.checked_in_at is not null and a.checked_out_at is null
      )
  ) then
    raise exception 'الموقع المباشر غير متاح خارج وقت الوردية أو لهذا الحساب';
  end if;

  return query
  select l.latitude,l.longitude,l.accuracy_m,l.recorded_at
  from public.maaref_temp_courier_live_locations l
  where l.booking_id=p_booking_id and l.updated_at>now()-interval '3 minutes';
end
$function$;

revoke all on function public.cancel_temp_courier_booking(uuid,text) from public,anon;
revoke all on function public.confirm_temp_courier_booking(uuid) from public,anon;
revoke all on function public.update_temp_courier_live_location(uuid,double precision,double precision,double precision) from public,anon;
revoke all on function public.get_temp_courier_live_location(uuid) from public,anon;
grant execute on function public.cancel_temp_courier_booking(uuid,text) to authenticated;
grant execute on function public.confirm_temp_courier_booking(uuid) to authenticated;
grant execute on function public.update_temp_courier_live_location(uuid,double precision,double precision,double precision) to authenticated;
grant execute on function public.get_temp_courier_live_location(uuid) to authenticated;
