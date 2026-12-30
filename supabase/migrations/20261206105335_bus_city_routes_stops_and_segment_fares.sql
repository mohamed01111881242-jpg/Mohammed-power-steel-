
create table if not exists public.bus_routes (
 id uuid primary key default gen_random_uuid(),
 fare_rule_id uuid not null unique references public.bus_fare_rules(id) on delete restrict,
 service_area text not null, route_name text not null, description text,
 is_active boolean not null default true, created_by uuid,
 created_at timestamptz not null default now(), updated_at timestamptz not null default now()
);
create table if not exists public.bus_route_stops (
 id uuid primary key default gen_random_uuid(), route_id uuid not null references public.bus_routes(id) on delete cascade,
 stop_order integer not null check(stop_order>0), stop_name text not null, district_name text not null,
 stop_type text not null default 'both' check(stop_type in ('boarding','alighting','both')),
 lat double precision not null check(lat between -90 and 90), lng double precision not null check(lng between -180 and 180),
 expected_minutes_from_start integer not null default 0 check(expected_minutes_from_start>=0),
 is_active boolean not null default true, created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
 unique(route_id,stop_order)
);
create table if not exists public.bus_route_segment_fares (
 id uuid primary key default gen_random_uuid(), route_id uuid not null references public.bus_routes(id) on delete cascade,
 from_stop_id uuid not null references public.bus_route_stops(id) on delete restrict,
 to_stop_id uuid not null references public.bus_route_stops(id) on delete restrict,
 fare_per_seat numeric(10,2) not null check(fare_per_seat>0), created_by uuid,
 created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
 unique(route_id,from_stop_id,to_stop_id), check(from_stop_id<>to_stop_id)
);
alter table public.bus_trips add column if not exists route_id uuid references public.bus_routes(id) on delete restrict;
alter table public.bus_bookings add column if not exists route_id uuid references public.bus_routes(id) on delete restrict;
alter table public.bus_bookings add column if not exists pickup_stop_id uuid references public.bus_route_stops(id) on delete restrict;
alter table public.bus_bookings add column if not exists dropoff_stop_id uuid references public.bus_route_stops(id) on delete restrict;
alter table public.bus_bookings add column if not exists pickup_stop_order integer;
alter table public.bus_bookings add column if not exists dropoff_stop_order integer;
alter table public.bus_waitlist add column if not exists route_id uuid references public.bus_routes(id) on delete restrict;
alter table public.bus_waitlist add column if not exists pickup_stop_id uuid references public.bus_route_stops(id) on delete restrict;
alter table public.bus_waitlist add column if not exists dropoff_stop_id uuid references public.bus_route_stops(id) on delete restrict;
alter table public.bus_waitlist add column if not exists pickup_stop_order integer;
alter table public.bus_waitlist add column if not exists dropoff_stop_order integer;
create index if not exists bus_route_stops_route_order_idx on public.bus_route_stops(route_id,stop_order) where is_active;
create index if not exists bus_route_segment_fares_route_idx on public.bus_route_segment_fares(route_id,from_stop_id,to_stop_id);
create index if not exists bus_trips_route_status_idx on public.bus_trips(route_id,status);
create index if not exists bus_bookings_trip_route_stops_idx on public.bus_bookings(trip_id,pickup_stop_order,dropoff_stop_order) where status in ('confirmed','boarded');
create index if not exists bus_waitlist_trip_route_stops_idx on public.bus_waitlist(trip_id,pickup_stop_order,dropoff_stop_order) where status='waiting';
alter table public.bus_routes enable row level security;
alter table public.bus_route_stops enable row level security;
alter table public.bus_route_segment_fares enable row level security;
drop policy if exists bus_routes_read_active_or_admin on public.bus_routes;
create policy bus_routes_read_active_or_admin on public.bus_routes for select to authenticated using(is_active or public.admin_check_platform_permission('transport.read'));
drop policy if exists bus_route_stops_read_active_or_admin on public.bus_route_stops;
create policy bus_route_stops_read_active_or_admin on public.bus_route_stops for select to authenticated using((is_active and exists(select 1 from public.bus_routes r where r.id=route_id and r.is_active)) or public.admin_check_platform_permission('transport.read'));
drop policy if exists bus_route_segment_fares_read_active_or_admin on public.bus_route_segment_fares;
create policy bus_route_segment_fares_read_active_or_admin on public.bus_route_segment_fares for select to authenticated using(exists(select 1 from public.bus_routes r where r.id=route_id and r.is_active) or public.admin_check_platform_permission('transport.read'));
grant select on public.bus_routes,public.bus_route_stops,public.bus_route_segment_fares to authenticated;

create or replace function public.bus_admin_save_route(p_fare_rule_id uuid,p_route_name text,p_description text default null,p_is_active boolean default true)
returns uuid language plpgsql security definer set search_path=''
as $$
declare v_id uuid; v_fare public.bus_fare_rules;
begin
 if not public.admin_check_platform_permission('transport.manage') then raise exception 'لا تملك صلاحية إدارة خطوط السير'; end if;
 if nullif(trim(coalesce(p_route_name,'')),'') is null then raise exception 'اكتب اسم خط السير'; end if;
 select * into v_fare from public.bus_fare_rules where id=p_fare_rule_id for update;
 if not found then raise exception 'التعريفة المرتبطة غير موجودة'; end if;
 insert into public.bus_routes(fare_rule_id,service_area,route_name,description,is_active,created_by)
 values(p_fare_rule_id,v_fare.service_area,trim(p_route_name),nullif(trim(coalesce(p_description,'')),''),coalesce(p_is_active,true),auth.uid())
 on conflict(fare_rule_id) do update set service_area=excluded.service_area,route_name=excluded.route_name,description=excluded.description,is_active=excluded.is_active,updated_at=now()
 returning id into v_id;
 update public.bus_fare_rules set route_label=trim(p_route_name),updated_at=now(),updated_by=auth.uid() where id=p_fare_rule_id;
 insert into public.platform_admin_audit_log(actor_user_id,action,entity_type,entity_id,details)
 values(auth.uid(),'bus.route_saved','bus_route',v_id,jsonb_build_object('fare_rule_id',p_fare_rule_id,'route_name',p_route_name,'is_active',p_is_active));
 return v_id;
end; $$;

create or replace function public.bus_admin_save_route_stop(p_route_id uuid,p_stop_order integer,p_stop_name text,p_district_name text,p_stop_type text,p_lat double precision,p_lng double precision,p_expected_minutes integer default 0)
returns uuid language plpgsql security definer set search_path=''
as $$
declare v_id uuid;
begin
 if not public.admin_check_platform_permission('transport.manage') then raise exception 'لا تملك صلاحية إدارة محطات الباصات'; end if;
 if exists(select 1 from public.bus_trips where route_id=p_route_id and status in ('open','full')) then raise exception 'لا يمكن تعديل المحطات أثناء وجود رحلة نشطة على هذا الخط'; end if;
 if p_stop_order is null or p_stop_order<1 or nullif(trim(coalesce(p_stop_name,'')),'') is null or nullif(trim(coalesce(p_district_name,'')),'') is null
 or p_stop_type not in ('boarding','alighting','both') or p_lat is null or p_lng is null or abs(p_lat)>90 or abs(p_lng)>180 or coalesce(p_expected_minutes,0)<0
 then raise exception 'راجع اسم المحطة والحي والترتيب والموقع'; end if;
 if not exists(select 1 from public.bus_routes where id=p_route_id) then raise exception 'خط السير غير موجود'; end if;
 insert into public.bus_route_stops(route_id,stop_order,stop_name,district_name,stop_type,lat,lng,expected_minutes_from_start)
 values(p_route_id,p_stop_order,trim(p_stop_name),trim(p_district_name),p_stop_type,p_lat,p_lng,coalesce(p_expected_minutes,0))
 on conflict(route_id,stop_order) do update set stop_name=excluded.stop_name,district_name=excluded.district_name,stop_type=excluded.stop_type,lat=excluded.lat,lng=excluded.lng,expected_minutes_from_start=excluded.expected_minutes_from_start,is_active=true,updated_at=now()
 returning id into v_id;
 return v_id;
end; $$;

create or replace function public.bus_admin_delete_route_stop(p_stop_id uuid) returns boolean
language plpgsql security definer set search_path=''
as $$
begin
 if not public.admin_check_platform_permission('transport.manage') then raise exception 'لا تملك صلاحية حذف المحطات'; end if;
 if exists(select 1 from public.bus_bookings where pickup_stop_id=p_stop_id or dropoff_stop_id=p_stop_id) or exists(select 1 from public.bus_waitlist where pickup_stop_id=p_stop_id or dropoff_stop_id=p_stop_id)
 then raise exception 'لا يمكن حذف محطة مرتبطة بحجز سابق؛ يمكنك إيقافها بدلًا من حذفها'; end if;
 update public.bus_route_stops set is_active=false,updated_at=now() where id=p_stop_id;
 delete from public.bus_route_segment_fares where from_stop_id=p_stop_id or to_stop_id=p_stop_id;
 return found;
end; $$;

create or replace function public.bus_admin_save_segment_fare(p_route_id uuid,p_from_stop_id uuid,p_to_stop_id uuid,p_fare_per_seat numeric)
returns uuid language plpgsql security definer set search_path=''
as $$
declare v_id uuid; v_from integer; v_to integer;
begin
 if not public.admin_check_platform_permission('transport.manage') then raise exception 'لا تملك صلاحية تعديل أسعار المقاطع'; end if;
 if p_fare_per_seat is null or p_fare_per_seat<=0 then raise exception 'أدخل سعرًا صحيحًا أكبر من صفر'; end if;
 select stop_order into v_from from public.bus_route_stops where id=p_from_stop_id and route_id=p_route_id and is_active;
 select stop_order into v_to from public.bus_route_stops where id=p_to_stop_id and route_id=p_route_id and is_active;
 if v_from is null or v_to is null or v_from>=v_to then raise exception 'اختر محطة بداية ونهاية بالترتيب الصحيح'; end if;
 insert into public.bus_route_segment_fares(route_id,from_stop_id,to_stop_id,fare_per_seat,created_by)
 values(p_route_id,p_from_stop_id,p_to_stop_id,p_fare_per_seat,auth.uid())
 on conflict(route_id,from_stop_id,to_stop_id) do update set fare_per_seat=excluded.fare_per_seat,updated_at=now(),created_by=auth.uid()
 returning id into v_id;
 return v_id;
end; $$;

create or replace function public.bus_admin_set_route_active(p_route_id uuid,p_is_active boolean) returns boolean
language plpgsql security definer set search_path=''
as $$
begin
 if not public.admin_check_platform_permission('transport.manage') then raise exception 'لا تملك صلاحية إدارة خطوط السير'; end if;
 if not p_is_active and exists(select 1 from public.bus_trips where route_id=p_route_id and status in ('open','full')) then raise exception 'أنه الرحلات النشطة قبل إيقاف الخط'; end if;
 update public.bus_routes set is_active=p_is_active,updated_at=now() where id=p_route_id;
 return found;
end; $$;

create or replace function private.bus_nearest_route_stop(p_route_id uuid,p_lat double precision,p_lng double precision,p_allowed_types text[])
returns public.bus_route_stops language plpgsql security definer set search_path=''
as $$
declare v_stop public.bus_route_stops;
begin
 select s.* into v_stop from public.bus_route_stops s
 where s.route_id=p_route_id and s.is_active and s.stop_type=any(p_allowed_types)
 order by 6371000*2*asin(sqrt(power(sin(radians(s.lat-p_lat)/2),2)+cos(radians(p_lat))*cos(radians(s.lat))*power(sin(radians(s.lng-p_lng)/2),2)))
 limit 1;
 return v_stop;
end; $$;

create or replace function public.bus_start_trip(p_lat double precision,p_lng double precision,p_accuracy_m double precision,p_route_label text,p_available_seats integer,p_fare_rule_id uuid)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_uid uuid:=(select auth.uid()); v_driver public.bus_driver_profiles; v_trip public.bus_trips; v_fare public.bus_fare_rules; v_route public.bus_routes; v_commission numeric(5,2); v_stops integer;
begin
 if v_uid is null then raise exception 'سجل الدخول أولاً'; end if;
 if not public.platform_feature_is_enabled('bus_service') then raise exception 'تشغيل رحلات الباصات متوقف مؤقتًا من الإدارة'; end if;
 if p_lat is null or p_lng is null or abs(p_lat)>90 or abs(p_lng)>180 then raise exception 'موقع السيارة غير صالح'; end if;
 select * into v_driver from public.bus_driver_profiles where user_id=v_uid for update;
 if not found or v_driver.approval_status<>'approved' or not v_driver.is_active then raise exception 'حساب السائق لم يعتمد أو موقوف من الإدارة'; end if;
 if p_available_seats is null or p_available_seats<1 or p_available_seats>v_driver.vehicle_seats then raise exception 'عدد المقاعد الفاضية لازم يكون من 1 إلى سعة العربية المسجلة'; end if;
 select * into v_fare from public.bus_fare_rules where id=p_fare_rule_id and is_active for share;
 if not found or v_fare.service_area<>v_driver.service_area or v_fare.vehicle_type<>v_driver.vehicle_type then raise exception 'اختر تعريفة معتمدة لنوع عربيتك ومنطقة تشغيلك'; end if;
 select * into v_route from public.bus_routes where fare_rule_id=v_fare.id and is_active for share;
 if not found then raise exception 'خط السير لم يتم إعداده واعتماده من الإدارة بعد'; end if;
 select count(*) into v_stops from public.bus_route_stops where route_id=v_route.id and is_active;
 if v_stops<2 then raise exception 'خط السير يحتاج محطتي بداية ونهاية على الأقل'; end if;
 if exists(select 1 from public.bus_trips where driver_id=v_uid and status in ('open','full')) then raise exception 'لديك رحلة مفتوحة بالفعل'; end if;
 select platform_commission_percent into v_commission from public.bus_platform_settings where id=true;
 insert into public.bus_trips(driver_id,driver_name,service_area,route_label,vehicle_type,plate_number,total_seats,available_seats,current_lat,current_lng,location_accuracy_m,location_updated_at,fare_rule_id,fare_per_seat,booking_fee,platform_commission_percent,route_id)
 values(v_uid,v_driver.full_name,v_driver.service_area,v_route.route_name,v_driver.vehicle_type,v_driver.plate_number,v_driver.vehicle_seats,p_available_seats,p_lat,p_lng,p_accuracy_m,now(),v_fare.id,v_fare.fare_per_seat,v_fare.booking_fee,v_commission,v_route.id)
 returning * into v_trip;
 return jsonb_build_object('ok',true,'trip_id',v_trip.id,'available_seats',v_trip.available_seats,'status',v_trip.status,'fare_per_seat',v_trip.fare_per_seat,'booking_fee',v_trip.booking_fee,'platform_commission_percent',v_trip.platform_commission_percent,'route_id',v_route.id);
end; $$;

create or replace function public.bus_book_seats(p_trip_id uuid,p_seats_count integer,p_pickup_lat double precision,p_pickup_lng double precision,p_pickup_label text,p_dropoff_lat double precision,p_dropoff_lng double precision,p_dropoff_label text)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_uid uuid:=(select auth.uid()); v_trip public.bus_trips; v_booking public.bus_bookings; v_name text; v_phone text; v_total numeric(10,2);
 v_pick public.bus_route_stops; v_drop public.bus_route_stops; v_segment public.bus_route_segment_fares;
begin
 if v_uid is null then raise exception 'سجل الدخول أولاً'; end if;
 if not public.platform_feature_is_enabled('bus_service') then raise exception 'حجز الباصات متوقف مؤقتًا من الإدارة'; end if;
 if p_seats_count not between 1 and 8 or p_pickup_lat is null or p_pickup_lng is null or p_dropoff_lat is null or p_dropoff_lng is null
 or abs(p_pickup_lat)>90 or abs(p_pickup_lng)>180 or abs(p_dropoff_lat)>90 or abs(p_dropoff_lng)>180 then raise exception 'حدد محطة الركوب ومحطة النزول وعدد المقاعد'; end if;
 select * into v_trip from public.bus_trips where id=p_trip_id for update;
 if not found or v_trip.status<>'open' or v_trip.boarding_closed_at is not null or v_trip.available_seats<p_seats_count then raise exception 'الحجز مغلق أو المقاعد المطلوبة لم تعد متاحة'; end if;
 if v_trip.driver_id=v_uid then raise exception 'لا يمكنك حجز مقعد في رحلتك'; end if;
 if v_trip.route_id is null then raise exception 'هذا الخط لم يتم تحديثه بالمحطات بعد؛ اختر رحلة أخرى'; end if;
 if exists(select 1 from public.bus_bookings where trip_id=p_trip_id and customer_id=v_uid and status in ('confirmed','boarded')) then raise exception 'لديك حجز نشط بالفعل في هذه الرحلة'; end if;
 v_pick:=private.bus_nearest_route_stop(v_trip.route_id,p_pickup_lat,p_pickup_lng,array['boarding','both']);
 v_drop:=private.bus_nearest_route_stop(v_trip.route_id,p_dropoff_lat,p_dropoff_lng,array['alighting','both']);
 if v_pick.id is null or 6371000*2*asin(sqrt(power(sin(radians(v_pick.lat-p_pickup_lat)/2),2)+cos(radians(p_pickup_lat))*cos(radians(v_pick.lat))*power(sin(radians(v_pick.lng-p_pickup_lng)/2),2)))>250 then raise exception 'اختر نقطة ركوب من محطات خط السير المعتمدة (حتى 250 متر من المحطة)'; end if;
 if v_drop.id is null or 6371000*2*asin(sqrt(power(sin(radians(v_drop.lat-p_dropoff_lat)/2),2)+cos(radians(p_dropoff_lat))*cos(radians(v_drop.lat))*power(sin(radians(v_drop.lng-p_dropoff_lng)/2),2)))>250 then raise exception 'اختر نقطة نزول من محطات خط السير المعتمدة (حتى 250 متر من المحطة)'; end if;
 if v_drop.stop_order<=v_pick.stop_order then raise exception 'محطة النزول يجب أن تكون بعد محطة الركوب على نفس خط السير'; end if;
 select * into v_segment from public.bus_route_segment_fares where route_id=v_trip.route_id and from_stop_id=v_pick.id and to_stop_id=v_drop.id;
 if not found then raise exception 'سعر هذا الجزء من خط السير لم تعتمده الإدارة بعد؛ اختر محطات أخرى'; end if;
 select coalesce(full_name,'عميل معارف'),phone into v_name,v_phone from public.profiles where id=v_uid;
 v_total:=round(v_segment.fare_per_seat*p_seats_count+v_trip.booking_fee,2);
 insert into public.bus_bookings(trip_id,customer_id,customer_name,customer_phone,seats_count,pickup_lat,pickup_lng,pickup_label,dropoff_lat,dropoff_lng,dropoff_label,fare_per_seat,booking_fee,total_fare,route_id,pickup_stop_id,dropoff_stop_id,pickup_stop_order,dropoff_stop_order)
 values(p_trip_id,v_uid,coalesce(v_name,'عميل معارف'),v_phone,p_seats_count,v_pick.lat,v_pick.lng,v_pick.stop_name,v_drop.lat,v_drop.lng,v_drop.stop_name,v_segment.fare_per_seat,v_trip.booking_fee,v_total,v_trip.route_id,v_pick.id,v_drop.id,v_pick.stop_order,v_drop.stop_order)
 returning * into v_booking;
 update public.bus_trips set available_seats=available_seats-p_seats_count,status=case when available_seats-p_seats_count=0 then 'full' else 'open' end,updated_at=now() where id=p_trip_id;
 insert into public.maaref_notifications(user_id,event_key,category,title,body,target_path,payload)
 values(v_trip.driver_id,'bus_new_booking_'||v_booking.id::text,'delivery','حجز جديد في رحلتك',v_name||' حجز '||p_seats_count||' مقعد. الركوب: '||v_pick.stop_name||' — النزول: '||v_drop.stop_name||' — الإجمالي '||v_total||' جنيه.','./bus.html#driver',jsonb_build_object('trip_id',p_trip_id,'booking_id',v_booking.id,'dropoff_label',v_drop.stop_name,'total_fare',v_total));
 return jsonb_build_object('ok',true,'booking_id',v_booking.id,'seats_reserved',p_seats_count,'fare_per_seat',v_segment.fare_per_seat,'booking_fee',v_trip.booking_fee,'total_fare',v_total,'pickup_stop',v_pick.stop_name,'dropoff_stop',v_drop.stop_name,'message','تم تأكيد الحجز من '||v_pick.stop_name||' إلى '||v_drop.stop_name||'. الإجمالي '||v_total||' جنيه');
end; $$;

create or replace function public.bus_join_waitlist(p_trip_id uuid,p_seats_count integer,p_pickup_lat double precision,p_pickup_lng double precision,p_pickup_label text,p_dropoff_lat double precision,p_dropoff_lng double precision,p_dropoff_label text)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_uid uuid:=(select auth.uid()); v_trip public.bus_trips; v_name text; v_phone text; v_id uuid; v_total numeric(10,2);
 v_pick public.bus_route_stops; v_drop public.bus_route_stops; v_segment public.bus_route_segment_fares;
begin
 if v_uid is null then raise exception 'سجل الدخول أولاً'; end if;
 if not public.platform_feature_is_enabled('bus_service') then raise exception 'حجز الباصات متوقف مؤقتًا من الإدارة'; end if;
 if p_seats_count not between 1 and 8 or p_pickup_lat is null or p_pickup_lng is null or p_dropoff_lat is null or p_dropoff_lng is null
 or abs(p_pickup_lat)>90 or abs(p_pickup_lng)>180 or abs(p_dropoff_lat)>90 or abs(p_dropoff_lng)>180 then raise exception 'حدد محطة الركوب ومحطة النزول وعدد المقاعد'; end if;
 select * into v_trip from public.bus_trips where id=p_trip_id for update;
 if not found or v_trip.status not in ('open','full') or v_trip.boarding_closed_at is not null then raise exception 'الصعود مغلق أو الرحلة لم تعد متاحة'; end if;
 if v_trip.driver_id=v_uid then raise exception 'لا يمكنك الانضمام لقائمة انتظار رحلتك'; end if;
 if v_trip.route_id is null then raise exception 'هذا الخط لم يتم تحديثه بالمحطات بعد'; end if;
 if v_trip.available_seats>=p_seats_count and v_trip.status='open' then raise exception 'توجد مقاعد متاحة الآن، احجز مباشرة'; end if;
 if exists(select 1 from public.bus_bookings where trip_id=p_trip_id and customer_id=v_uid and status in ('confirmed','boarded')) then raise exception 'لديك حجز نشط بالفعل'; end if;
 if exists(select 1 from public.bus_waitlist where trip_id=p_trip_id and customer_id=v_uid and status='waiting') then raise exception 'أنت بالفعل في قائمة انتظار هذه الرحلة'; end if;
 v_pick:=private.bus_nearest_route_stop(v_trip.route_id,p_pickup_lat,p_pickup_lng,array['boarding','both']);
 v_drop:=private.bus_nearest_route_stop(v_trip.route_id,p_dropoff_lat,p_dropoff_lng,array['alighting','both']);
 if v_pick.id is null or 6371000*2*asin(sqrt(power(sin(radians(v_pick.lat-p_pickup_lat)/2),2)+cos(radians(p_pickup_lat))*cos(radians(v_pick.lat))*power(sin(radians(v_pick.lng-p_pickup_lng)/2),2)))>250
 or v_drop.id is null or 6371000*2*asin(sqrt(power(sin(radians(v_drop.lat-p_dropoff_lat)/2),2)+cos(radians(p_dropoff_lat))*cos(radians(v_drop.lat))*power(sin(radians(v_drop.lng-p_dropoff_lng)/2),2)))>250 then raise exception 'اختر محطتي ركوب ونزول معتمدتين على خط السير'; end if;
 if v_drop.stop_order<=v_pick.stop_order then raise exception 'محطة النزول يجب أن تكون بعد محطة الركوب'; end if;
 select * into v_segment from public.bus_route_segment_fares where route_id=v_trip.route_id and from_stop_id=v_pick.id and to_stop_id=v_drop.id;
 if not found then raise exception 'سعر هذا الجزء لم تعتمده الإدارة بعد'; end if;
 select coalesce(full_name,'عميل معارف'),phone into v_name,v_phone from public.profiles where id=v_uid;
 v_total:=round(v_segment.fare_per_seat*p_seats_count+v_trip.booking_fee,2);
 insert into public.bus_waitlist(trip_id,customer_id,customer_name,customer_phone,seats_count,pickup_lat,pickup_lng,pickup_label,dropoff_lat,dropoff_lng,dropoff_label,fare_per_seat,booking_fee,total_fare,route_id,pickup_stop_id,dropoff_stop_id,pickup_stop_order,dropoff_stop_order)
 values(p_trip_id,v_uid,coalesce(v_name,'عميل معارف'),v_phone,p_seats_count,v_pick.lat,v_pick.lng,v_pick.stop_name,v_drop.lat,v_drop.lng,v_drop.stop_name,v_segment.fare_per_seat,v_trip.booking_fee,v_total,v_trip.route_id,v_pick.id,v_drop.id,v_pick.stop_order,v_drop.stop_order)
 returning id into v_id;
 insert into public.maaref_notifications(user_id,event_key,category,title,body,target_path,payload)
 values(v_uid,'bus_waitlist_joined_'||v_id::text,'delivery','تمت إضافتك لقائمة انتظار الباص','الركوب: '||v_pick.stop_name||' — النزول: '||v_drop.stop_name||'. الأجرة المقدرة '||v_total||' جنيه. لن يتم تحصيلها إلا بعد تأكيد الحجز.','./bus.html',jsonb_build_object('trip_id',p_trip_id,'waitlist_id',v_id,'total_fare',v_total));
 return jsonb_build_object('ok',true,'waitlist_id',v_id,'total_fare',v_total,'message','تمت إضافتك لقائمة الانتظار من '||v_pick.stop_name||' إلى '||v_drop.stop_name||'. الأجرة المتوقعة '||v_total||' جنيه.');
end; $$;

create or replace function private.promote_bus_waitlist(p_trip_id uuid)
returns integer language plpgsql security definer set search_path=''
as $$
declare v_trip public.bus_trips; v_wait public.bus_waitlist; v_count integer:=0;
begin
 select * into v_trip from public.bus_trips where id=p_trip_id for update;
 if not found or v_trip.boarding_closed_at is not null or v_trip.status not in ('open','full') then return 0; end if;
 loop
  select * into v_wait from public.bus_waitlist where trip_id=v_trip.id and status='waiting' and seats_count<=v_trip.available_seats order by created_at,id limit 1 for update skip locked;
  exit when not found;
  insert into public.bus_bookings(trip_id,customer_id,customer_name,customer_phone,seats_count,pickup_lat,pickup_lng,pickup_label,dropoff_lat,dropoff_lng,dropoff_label,fare_per_seat,booking_fee,total_fare,route_id,pickup_stop_id,dropoff_stop_id,pickup_stop_order,dropoff_stop_order)
  values(v_trip.id,v_wait.customer_id,v_wait.customer_name,v_wait.customer_phone,v_wait.seats_count,v_wait.pickup_lat,v_wait.pickup_lng,v_wait.pickup_label,v_wait.dropoff_lat,v_wait.dropoff_lng,v_wait.dropoff_label,v_wait.fare_per_seat,v_wait.booking_fee,v_wait.total_fare,v_wait.route_id,v_wait.pickup_stop_id,v_wait.dropoff_stop_id,v_wait.pickup_stop_order,v_wait.dropoff_stop_order);
  update public.bus_waitlist set status='promoted',updated_at=now() where id=v_wait.id;
  update public.bus_trips set available_seats=available_seats-v_wait.seats_count,status=case when available_seats-v_wait.seats_count=0 then 'full' else 'open' end,updated_at=now() where id=v_trip.id returning * into v_trip;
  insert into public.maaref_notifications(user_id,event_key,category,title,body,target_path,payload)
  values(v_wait.customer_id,'bus_waitlist_promoted_'||v_wait.id::text,'delivery','اتأكد حجزك في الباص','تم تأكيد حجزك تلقائيًا. نقطة النزول: '||coalesce(v_wait.dropoff_label,'غير محددة')||'. إجمالي الأجرة '||coalesce(v_wait.total_fare,0)||' جنيه.','./bus.html',jsonb_build_object('trip_id',v_trip.id,'waitlist_id',v_wait.id,'dropoff_label',v_wait.dropoff_label,'total_fare',v_wait.total_fare));
  v_count:=v_count+1;
 end loop;
 return v_count;
end; $$;

revoke all on function public.bus_admin_save_route(uuid,text,text,boolean) from public,anon;
revoke all on function public.bus_admin_save_route_stop(uuid,integer,text,text,text,double precision,double precision,integer) from public,anon;
revoke all on function public.bus_admin_delete_route_stop(uuid) from public,anon;
revoke all on function public.bus_admin_save_segment_fare(uuid,uuid,uuid,numeric) from public,anon;
revoke all on function public.bus_admin_set_route_active(uuid,boolean) from public,anon;
grant execute on function public.bus_admin_save_route(uuid,text,text,boolean) to authenticated;
grant execute on function public.bus_admin_save_route_stop(uuid,integer,text,text,text,double precision,double precision,integer) to authenticated;
grant execute on function public.bus_admin_delete_route_stop(uuid) to authenticated;
grant execute on function public.bus_admin_save_segment_fare(uuid,uuid,uuid,numeric) to authenticated;
grant execute on function public.bus_admin_set_route_active(uuid,boolean) to authenticated;
revoke all on function public.bus_book_seats(uuid,integer,double precision,double precision,text,double precision,double precision,text) from public,anon;
revoke all on function public.bus_join_waitlist(uuid,integer,double precision,double precision,text,double precision,double precision,text) from public,anon;
grant execute on function public.bus_book_seats(uuid,integer,double precision,double precision,text,double precision,double precision,text) to authenticated;
grant execute on function public.bus_join_waitlist(uuid,integer,double precision,double precision,text,double precision,double precision,text) to authenticated;
revoke all on function private.bus_nearest_route_stop(uuid,double precision,double precision,text[]) from public,anon,authenticated;
