
create table if not exists public.bus_driver_profiles (
  user_id uuid primary key references auth.users(id) on delete cascade,
  full_name text not null,
  phone text not null,
  vehicle_type text not null default 'ميكروباص',
  plate_number text not null,
  vehicle_color text,
  vehicle_seats integer not null check (vehicle_seats between 1 and 50),
  service_area text not null default 'العبور الجديدة',
  approval_status text not null default 'pending' check (approval_status in ('pending','approved','rejected','suspended')),
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create table if not exists public.bus_trips (
  id uuid primary key default gen_random_uuid(),
  driver_id uuid not null references auth.users(id) on delete restrict,
  service_area text not null default 'العبور الجديدة',
  route_label text,
  vehicle_type text not null,
  plate_number text not null,
  total_seats integer not null check (total_seats between 1 and 50),
  available_seats integer not null check (available_seats between 0 and total_seats),
  status text not null default 'open' check (status in ('open','full','completed','cancelled')),
  current_lat double precision,
  current_lng double precision,
  location_accuracy_m double precision,
  location_updated_at timestamptz,
  opened_at timestamptz not null default now(),
  ended_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create unique index if not exists bus_one_live_trip_per_driver
  on public.bus_trips(driver_id) where status in ('open','full');
create index if not exists bus_trips_discovery_idx
  on public.bus_trips(service_area,status,opened_at desc);
create table if not exists public.bus_bookings (
  id uuid primary key default gen_random_uuid(),
  trip_id uuid not null references public.bus_trips(id) on delete cascade,
  customer_id uuid not null references auth.users(id) on delete restrict,
  seats_count integer not null check (seats_count between 1 and 8),
  pickup_lat double precision not null,
  pickup_lng double precision not null,
  pickup_label text not null default 'موقعي على الخريطة',
  status text not null default 'confirmed' check (status in ('confirmed','boarded','cancelled','no_show')),
  requested_at timestamptz not null default now(),
  boarded_at timestamptz,
  cancelled_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create unique index if not exists bus_one_active_booking_per_customer_trip
  on public.bus_bookings(trip_id,customer_id) where status in ('confirmed','boarded');
create index if not exists bus_bookings_trip_wait_idx
  on public.bus_bookings(trip_id,status,requested_at);
create index if not exists bus_bookings_customer_idx
  on public.bus_bookings(customer_id,created_at desc);

alter table public.bus_driver_profiles enable row level security;
alter table public.bus_trips enable row level security;
alter table public.bus_bookings enable row level security;

drop policy if exists bus_driver_profile_read on public.bus_driver_profiles;
create policy bus_driver_profile_read on public.bus_driver_profiles
for select to authenticated using (user_id=(select auth.uid()) or (select private.is_platform_admin()));
drop policy if exists bus_trip_read on public.bus_trips;
create policy bus_trip_read on public.bus_trips
for select to authenticated using (status in ('open','full') or driver_id=(select auth.uid()) or (select private.is_platform_admin()));
drop policy if exists bus_booking_read on public.bus_bookings;
create policy bus_booking_read on public.bus_bookings
for select to authenticated using (
  customer_id=(select auth.uid())
  or exists(select 1 from public.bus_trips t where t.id=trip_id and t.driver_id=(select auth.uid()))
  or (select private.is_platform_admin())
);

grant select on public.bus_driver_profiles,public.bus_trips,public.bus_bookings to authenticated;
revoke insert,update,delete on public.bus_driver_profiles,public.bus_trips,public.bus_bookings from anon,authenticated;

create or replace function public.bus_register_driver(
  p_full_name text,p_phone text,p_vehicle_type text,p_plate_number text,
  p_vehicle_color text,p_vehicle_seats integer,p_service_area text default 'العبور الجديدة'
) returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_uid uuid := (select auth.uid()); v_row public.bus_driver_profiles;
begin
  if v_uid is null then raise exception 'سجل الدخول أولاً'; end if;
  if length(trim(coalesce(p_full_name,'')))<3 or length(trim(coalesce(p_phone,'')))<8
     or length(trim(coalesce(p_plate_number,'')))<3 or coalesce(p_vehicle_seats,0)<1 or p_vehicle_seats>50 then
    raise exception 'راجع الاسم ورقم الهاتف وبيانات السيارة وعدد المقاعد';
  end if;
  insert into public.bus_driver_profiles(user_id,full_name,phone,vehicle_type,plate_number,vehicle_color,vehicle_seats,service_area)
  values(v_uid,trim(p_full_name),trim(p_phone),coalesce(nullif(trim(p_vehicle_type),''),'ميكروباص'),trim(p_plate_number),nullif(trim(p_vehicle_color),''),p_vehicle_seats,coalesce(nullif(trim(p_service_area),''),'العبور الجديدة'))
  on conflict(user_id) do update set full_name=excluded.full_name,phone=excluded.phone,vehicle_type=excluded.vehicle_type,
    plate_number=excluded.plate_number,vehicle_color=excluded.vehicle_color,vehicle_seats=excluded.vehicle_seats,
    service_area=excluded.service_area,updated_at=now();
  select * into v_row from public.bus_driver_profiles where user_id=v_uid;
  return jsonb_build_object('ok',true,'approval_status',v_row.approval_status,'message',case when v_row.approval_status='approved' then 'بياناتك محدثة ويمكنك استقبال الركاب' else 'تم استلام تسجيلك، وسيظهر لك فتح الرحلات بعد مراجعة الإدارة' end);
end; $$;

create or replace function public.bus_start_trip(p_lat double precision,p_lng double precision,p_accuracy_m double precision default null,p_route_label text default null)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_uid uuid := (select auth.uid()); v_driver public.bus_driver_profiles; v_trip public.bus_trips;
begin
 if v_uid is null then raise exception 'سجل الدخول أولاً'; end if;
 if p_lat is null or p_lng is null or abs(p_lat)>90 or abs(p_lng)>180 then raise exception 'موقع السيارة غير صالح'; end if;
 select * into v_driver from public.bus_driver_profiles where user_id=v_uid for update;
 if not found or v_driver.approval_status<>'approved' or not v_driver.is_active then raise exception 'حساب السائق لم يعتمد أو موقوف من الإدارة'; end if;
 if exists(select 1 from public.bus_trips where driver_id=v_uid and status in ('open','full')) then raise exception 'لديك رحلة مفتوحة بالفعل'; end if;
 insert into public.bus_trips(driver_id,service_area,route_label,vehicle_type,plate_number,total_seats,available_seats,current_lat,current_lng,location_accuracy_m,location_updated_at)
 values(v_uid,v_driver.service_area,nullif(trim(p_route_label),''),v_driver.vehicle_type,v_driver.plate_number,v_driver.vehicle_seats,v_driver.vehicle_seats,p_lat,p_lng,p_accuracy_m,now())
 returning * into v_trip;
 return jsonb_build_object('ok',true,'trip_id',v_trip.id,'available_seats',v_trip.available_seats,'status',v_trip.status);
end; $$;

create or replace function public.bus_update_driver_location(p_trip_id uuid,p_lat double precision,p_lng double precision,p_accuracy_m double precision default null)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_uid uuid := (select auth.uid());
begin
 if v_uid is null then raise exception 'سجل الدخول أولاً'; end if;
 if p_lat is null or p_lng is null or abs(p_lat)>90 or abs(p_lng)>180 then raise exception 'إحداثيات الموقع غير صالحة'; end if;
 update public.bus_trips set current_lat=p_lat,current_lng=p_lng,location_accuracy_m=p_accuracy_m,location_updated_at=now(),updated_at=now()
 where id=p_trip_id and driver_id=v_uid and status in ('open','full');
 if not found then raise exception 'الرحلة غير نشطة أو لا تخص حسابك'; end if;
 return jsonb_build_object('ok',true,'updated_at',now());
end; $$;

create or replace function public.bus_book_seats(
 p_trip_id uuid,p_seats_count integer,p_pickup_lat double precision,p_pickup_lng double precision,p_pickup_label text default 'موقعي على الخريطة'
) returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_uid uuid := (select auth.uid()); v_trip public.bus_trips; v_booking public.bus_bookings;
begin
 if v_uid is null then raise exception 'سجل الدخول أولاً'; end if;
 if p_seats_count<1 or p_seats_count>8 or p_pickup_lat is null or p_pickup_lng is null or abs(p_pickup_lat)>90 or abs(p_pickup_lng)>180 then raise exception 'راجع عدد المقاعد وموقع الاستلام'; end if;
 select * into v_trip from public.bus_trips where id=p_trip_id for update;
 if not found or v_trip.status<>'open' or v_trip.available_seats<p_seats_count then raise exception 'المقاعد المطلوبة لم تعد متاحة'; end if;
 if v_trip.driver_id=v_uid then raise exception 'لا يمكنك حجز مقعد في رحلتك'; end if;
 if exists(select 1 from public.bus_bookings where trip_id=p_trip_id and customer_id=v_uid and status in ('confirmed','boarded')) then raise exception 'لديك حجز نشط بالفعل في هذه الرحلة'; end if;
 insert into public.bus_bookings(trip_id,customer_id,seats_count,pickup_lat,pickup_lng,pickup_label)
 values(p_trip_id,v_uid,p_seats_count,p_pickup_lat,p_pickup_lng,coalesce(nullif(trim(p_pickup_label),''),'موقعي على الخريطة'))
 returning * into v_booking;
 update public.bus_trips set available_seats=available_seats-p_seats_count,
 status=case when available_seats-p_seats_count=0 then 'full' else 'open' end,updated_at=now()
 where id=p_trip_id;
 return jsonb_build_object('ok',true,'booking_id',v_booking.id,'seats_reserved',p_seats_count,'message','تم تأكيد حجز المقاعد');
end; $$;

create or replace function public.bus_cancel_booking(p_booking_id uuid)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_uid uuid := (select auth.uid()); v_booking public.bus_bookings; v_trip public.bus_trips;
begin
 if v_uid is null then raise exception 'سجل الدخول أولاً'; end if;
 select * into v_booking from public.bus_bookings where id=p_booking_id for update;
 if not found then raise exception 'الحجز غير موجود'; end if;
 select * into v_trip from public.bus_trips where id=v_booking.trip_id for update;
 if v_booking.customer_id<>v_uid and v_trip.driver_id<>v_uid and not (select private.is_platform_admin()) then raise exception 'غير مصرح بإلغاء هذا الحجز'; end if;
 if v_booking.status<>'confirmed' then raise exception 'لا يمكن إلغاء هذا الحجز في حالته الحالية'; end if;
 update public.bus_bookings set status='cancelled',cancelled_at=now(),updated_at=now() where id=p_booking_id;
 if v_trip.status in ('open','full') then
   update public.bus_trips set available_seats=least(total_seats,available_seats+v_booking.seats_count),status='open',updated_at=now() where id=v_trip.id;
 end if;
 return jsonb_build_object('ok',true,'message','تم إلغاء الحجز وتحديث المقاعد المتاحة');
end; $$;

create or replace function public.bus_set_booking_status(p_booking_id uuid,p_status text)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_uid uuid := (select auth.uid()); v_booking public.bus_bookings; v_trip public.bus_trips;
begin
 if v_uid is null then raise exception 'سجل الدخول أولاً'; end if;
 if p_status not in ('boarded','no_show') then raise exception 'الحالة المطلوبة غير مدعومة'; end if;
 select * into v_booking from public.bus_bookings where id=p_booking_id for update;
 if not found then raise exception 'الحجز غير موجود'; end if;
 select * into v_trip from public.bus_trips where id=v_booking.trip_id for update;
 if v_trip.driver_id<>v_uid and not (select private.is_platform_admin()) then raise exception 'هذا الحجز لا يتبع رحلتك'; end if;
 if v_booking.status<>'confirmed' then raise exception 'الحجز ليس في انتظار الصعود'; end if;
 update public.bus_bookings set status=p_status,boarded_at=case when p_status='boarded' then now() else null end,updated_at=now() where id=p_booking_id;
 if p_status='no_show' and v_trip.status in ('open','full') then
  update public.bus_trips set available_seats=least(total_seats,available_seats+v_booking.seats_count),status='open',updated_at=now() where id=v_trip.id;
 end if;
 return jsonb_build_object('ok',true,'message',case when p_status='boarded' then 'تم تأكيد صعود الراكب' else 'تم تسجيل عدم حضور الراكب' end);
end; $$;

create or replace function public.bus_end_trip(p_trip_id uuid)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_uid uuid := (select auth.uid()); v_trip public.bus_trips;
begin
 if v_uid is null then raise exception 'سجل الدخول أولاً'; end if;
 select * into v_trip from public.bus_trips where id=p_trip_id for update;
 if not found or (v_trip.driver_id<>v_uid and not (select private.is_platform_admin())) then raise exception 'الرحلة لا تخص حسابك'; end if;
 if exists(select 1 from public.bus_bookings where trip_id=p_trip_id and status='confirmed') then raise exception 'لا يمكن إنهاء الرحلة وهناك ركاب لم يتم تسجيل صعودهم أو إلغاء حجوزاتهم'; end if;
 update public.bus_trips set status='completed',ended_at=now(),updated_at=now() where id=p_trip_id;
 return jsonb_build_object('ok',true,'message','تم إنهاء الرحلة');
end; $$;

create or replace function public.bus_admin_set_driver_status(p_user_id uuid,p_status text)
returns jsonb language plpgsql security definer set search_path=''
as $$
begin
 if not (select private.is_platform_admin()) then raise exception 'غير مصرح للإدارة'; end if;
 if p_status not in ('approved','rejected','suspended') then raise exception 'حالة اعتماد غير صحيحة'; end if;
 update public.bus_driver_profiles set approval_status=p_status,is_active=(p_status='approved'),updated_at=now() where user_id=p_user_id;
 if not found then raise exception 'السائق غير موجود'; end if;
 return jsonb_build_object('ok',true,'status',p_status);
end; $$;

create or replace function public.bus_admin_list_drivers()
returns table(user_id uuid,full_name text,phone text,vehicle_type text,plate_number text,vehicle_color text,vehicle_seats integer,service_area text,approval_status text,is_active boolean,created_at timestamptz)
language sql stable security definer set search_path=''
as $$
 select d.user_id,d.full_name,d.phone,d.vehicle_type,d.plate_number,d.vehicle_color,d.vehicle_seats,d.service_area,d.approval_status,d.is_active,d.created_at
 from public.bus_driver_profiles d where (select private.is_platform_admin()) order by case d.approval_status when 'pending' then 0 when 'approved' then 1 else 2 end,d.created_at desc;
$$;

revoke all on function public.bus_register_driver(text,text,text,text,text,integer,text) from public,anon;
revoke all on function public.bus_start_trip(double precision,double precision,double precision,text) from public,anon;
revoke all on function public.bus_update_driver_location(uuid,double precision,double precision,double precision) from public,anon;
revoke all on function public.bus_book_seats(uuid,integer,double precision,double precision,text) from public,anon;
revoke all on function public.bus_cancel_booking(uuid) from public,anon;
revoke all on function public.bus_set_booking_status(uuid,text) from public,anon;
revoke all on function public.bus_end_trip(uuid) from public,anon;
revoke all on function public.bus_admin_set_driver_status(uuid,text) from public,anon;
revoke all on function public.bus_admin_list_drivers() from public,anon;
grant execute on function public.bus_register_driver(text,text,text,text,text,integer,text) to authenticated;
grant execute on function public.bus_start_trip(double precision,double precision,double precision,text) to authenticated;
grant execute on function public.bus_update_driver_location(uuid,double precision,double precision,double precision) to authenticated;
grant execute on function public.bus_book_seats(uuid,integer,double precision,double precision,text) to authenticated;
grant execute on function public.bus_cancel_booking(uuid) to authenticated;
grant execute on function public.bus_set_booking_status(uuid,text) to authenticated;
grant execute on function public.bus_end_trip(uuid) to authenticated;
grant execute on function public.bus_admin_set_driver_status(uuid,text) to authenticated;
grant execute on function public.bus_admin_list_drivers() to authenticated;

do $$ begin
 if not exists(select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename='bus_trips') then alter publication supabase_realtime add table public.bus_trips; end if;
 if not exists(select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename='bus_bookings') then alter publication supabase_realtime add table public.bus_bookings; end if;
end $$;
notify pgrst,'reload schema';
