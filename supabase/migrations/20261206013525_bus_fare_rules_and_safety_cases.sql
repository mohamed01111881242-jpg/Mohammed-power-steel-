create table if not exists public.bus_fare_rules(
 id uuid primary key default gen_random_uuid(), service_area text not null, route_label text not null, vehicle_type text not null,
 fare_per_seat numeric(10,2) not null check(fare_per_seat>=1), booking_fee numeric(10,2) not null default 0 check(booking_fee>=0),
 currency text not null default 'EGP' check(currency='EGP'), is_active boolean not null default true,
 updated_by uuid references auth.users(id), created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
 unique(service_area,route_label,vehicle_type)
);
alter table public.bus_trips add column if not exists fare_rule_id uuid references public.bus_fare_rules(id);
alter table public.bus_trips add column if not exists fare_per_seat numeric(10,2);
alter table public.bus_trips add column if not exists booking_fee numeric(10,2) not null default 0;
alter table public.bus_bookings add column if not exists fare_per_seat numeric(10,2);
alter table public.bus_bookings add column if not exists booking_fee numeric(10,2) not null default 0;
alter table public.bus_bookings add column if not exists total_fare numeric(10,2);
alter table public.bus_waitlist add column if not exists fare_per_seat numeric(10,2);
alter table public.bus_waitlist add column if not exists booking_fee numeric(10,2) not null default 0;
alter table public.bus_waitlist add column if not exists total_fare numeric(10,2);
alter table public.bus_fare_rules enable row level security;
revoke all on public.bus_fare_rules from anon,authenticated;
grant select on public.bus_fare_rules to authenticated;
drop policy if exists bus_fare_rules_active_read on public.bus_fare_rules;
create policy bus_fare_rules_active_read on public.bus_fare_rules for select to authenticated using(is_active or (select private.is_platform_admin()));

create or replace function public.bus_admin_list_fare_rules()
returns setof public.bus_fare_rules language plpgsql security definer set search_path='' as $$
begin
 if not (select private.is_platform_admin()) then raise exception 'غير مصرح للإدارة'; end if;
 return query select * from public.bus_fare_rules order by service_area,route_label,vehicle_type;
end; $$;
create or replace function public.bus_admin_upsert_fare_rule(p_id uuid,p_service_area text,p_route_label text,p_vehicle_type text,p_fare_per_seat numeric,p_booking_fee numeric default 0,p_is_active boolean default true)
returns uuid language plpgsql security definer set search_path='' as $$
declare v_id uuid;
begin
 if not (select private.is_platform_admin()) then raise exception 'غير مصرح للإدارة'; end if;
 if length(trim(coalesce(p_service_area,'')))<2 or length(trim(coalesce(p_route_label,'')))<2 or length(trim(coalesce(p_vehicle_type,'')))<2 then raise exception 'أكمل المنطقة وخط السير ونوع العربية'; end if;
 if p_fare_per_seat is null or p_fare_per_seat<1 or p_booking_fee is null or p_booking_fee<0 then raise exception 'السعر أو الرسوم غير صحيحة'; end if;
 if p_id is null then
  insert into public.bus_fare_rules(service_area,route_label,vehicle_type,fare_per_seat,booking_fee,is_active,updated_by)
  values(trim(p_service_area),trim(p_route_label),trim(p_vehicle_type),p_fare_per_seat,p_booking_fee,coalesce(p_is_active,true),auth.uid())
  on conflict(service_area,route_label,vehicle_type) do update set fare_per_seat=excluded.fare_per_seat,booking_fee=excluded.booking_fee,is_active=excluded.is_active,updated_by=auth.uid(),updated_at=now()
  returning id into v_id;
 else
  update public.bus_fare_rules set service_area=trim(p_service_area),route_label=trim(p_route_label),vehicle_type=trim(p_vehicle_type),fare_per_seat=p_fare_per_seat,booking_fee=p_booking_fee,is_active=coalesce(p_is_active,true),updated_by=auth.uid(),updated_at=now() where id=p_id returning id into v_id;
  if v_id is null then raise exception 'تعريفة السعر غير موجودة'; end if;
 end if;
 return v_id;
end; $$;

create or replace function public.bus_start_trip(p_lat double precision,p_lng double precision,p_accuracy_m double precision,p_route_label text,p_available_seats integer,p_fare_rule_id uuid)
returns jsonb language plpgsql security definer set search_path='' as $$
declare v_uid uuid:=(select auth.uid()); v_driver public.bus_driver_profiles; v_trip public.bus_trips; v_fare public.bus_fare_rules;
begin
 if v_uid is null then raise exception 'سجل الدخول أولاً'; end if;
 if p_lat is null or p_lng is null or abs(p_lat)>90 or abs(p_lng)>180 then raise exception 'موقع السيارة غير صالح'; end if;
 select * into v_driver from public.bus_driver_profiles where user_id=v_uid for update;
 if not found or v_driver.approval_status<>'approved' or not v_driver.is_active then raise exception 'حساب السائق لم يعتمد أو موقوف من الإدارة'; end if;
 if p_available_seats is null or p_available_seats<1 or p_available_seats>v_driver.vehicle_seats then raise exception 'عدد المقاعد الفاضية لازم يكون من 1 إلى سعة العربية المسجلة'; end if;
 select * into v_fare from public.bus_fare_rules where id=p_fare_rule_id and is_active for share;
 if not found or v_fare.service_area<>v_driver.service_area or v_fare.vehicle_type<>v_driver.vehicle_type then raise exception 'اختر تعريفة معتمدة لنوع عربيتك ومنطقة تشغيلك'; end if;
 if exists(select 1 from public.bus_trips where driver_id=v_uid and status in ('open','full')) then raise exception 'لديك رحلة مفتوحة بالفعل'; end if;
 insert into public.bus_trips(driver_id,driver_name,service_area,route_label,vehicle_type,plate_number,total_seats,available_seats,current_lat,current_lng,location_accuracy_m,location_updated_at,fare_rule_id,fare_per_seat,booking_fee)
 values(v_uid,v_driver.full_name,v_driver.service_area,v_fare.route_label,v_driver.vehicle_type,v_driver.plate_number,v_driver.vehicle_seats,p_available_seats,p_lat,p_lng,p_accuracy_m,now(),v_fare.id,v_fare.fare_per_seat,v_fare.booking_fee)
 returning * into v_trip;
 return jsonb_build_object('ok',true,'trip_id',v_trip.id,'available_seats',v_trip.available_seats,'status',v_trip.status,'fare_per_seat',v_trip.fare_per_seat,'booking_fee',v_trip.booking_fee);
end; $$;

create or replace function public.bus_book_seats(p_trip_id uuid,p_seats_count integer,p_pickup_lat double precision,p_pickup_lng double precision,p_pickup_label text default 'موقعي على الخريطة')
returns jsonb language plpgsql security definer set search_path='' as $$
declare v_uid uuid:=(select auth.uid()); v_trip public.bus_trips; v_booking public.bus_bookings; v_name text; v_phone text; v_total numeric(10,2);
begin
 if v_uid is null then raise exception 'سجل الدخول أولاً'; end if;
 if p_seats_count<1 or p_seats_count>8 or p_pickup_lat is null or p_pickup_lng is null or abs(p_pickup_lat)>90 or abs(p_pickup_lng)>180 then raise exception 'راجع عدد المقاعد وموقع الاستلام'; end if;
 select * into v_trip from public.bus_trips where id=p_trip_id for update;
 if not found or v_trip.status<>'open' or v_trip.available_seats<p_seats_count then raise exception 'المقاعد المطلوبة لم تعد متاحة'; end if;
 if v_trip.driver_id=v_uid then raise exception 'لا يمكنك حجز مقعد في رحلتك'; end if;
 if v_trip.fare_per_seat is null then raise exception 'السعر غير محدد لهذه الرحلة؛ تواصل مع الإدارة'; end if;
 if exists(select 1 from public.bus_bookings where trip_id=p_trip_id and customer_id=v_uid and status in ('confirmed','boarded')) then raise exception 'لديك حجز نشط بالفعل في هذه الرحلة'; end if;
 select coalesce(full_name,'عميل معارف'),phone into v_name,v_phone from public.profiles where id=v_uid;
 v_total:=round(v_trip.fare_per_seat*p_seats_count+v_trip.booking_fee,2);
 insert into public.bus_bookings(trip_id,customer_id,customer_name,customer_phone,seats_count,pickup_lat,pickup_lng,pickup_label,fare_per_seat,booking_fee,total_fare)
 values(p_trip_id,v_uid,coalesce(v_name,'عميل معارف'),v_phone,p_seats_count,p_pickup_lat,p_pickup_lng,coalesce(nullif(trim(p_pickup_label),''),'موقع محدد على الخريطة'),v_trip.fare_per_seat,v_trip.booking_fee,v_total)
 returning * into v_booking;
 update public.bus_trips set available_seats=available_seats-p_seats_count,status=case when available_seats-p_seats_count=0 then 'full' else 'open' end,updated_at=now() where id=p_trip_id;
 insert into public.maaref_notifications(user_id,event_key,category,title,body,target_path,payload)
 values(v_trip.driver_id,'bus_new_booking_'||v_booking.id::text,'delivery','حجز جديد في رحلتك',v_name||' حجز '||p_seats_count||' مقعد بإجمالي '||v_total||' جنيه.','./bus.html#driver',jsonb_build_object('trip_id',p_trip_id,'booking_id',v_booking.id,'total_fare',v_total));
 return jsonb_build_object('ok',true,'booking_id',v_booking.id,'seats_reserved',p_seats_count,'fare_per_seat',v_trip.fare_per_seat,'booking_fee',v_trip.booking_fee,'total_fare',v_total,'message','تم تأكيد حجز المقاعد بإجمالي '||v_total||' جنيه');
end; $$;

create or replace function public.bus_join_waitlist(p_trip_id uuid,p_seats_count integer,p_pickup_lat double precision,p_pickup_lng double precision,p_pickup_label text default 'موقع محدد على الخريطة')
returns jsonb language plpgsql security definer set search_path='' as $$
declare v_uid uuid:=(select auth.uid()); v_trip public.bus_trips; v_name text; v_phone text; v_id uuid; v_total numeric(10,2);
begin
 if v_uid is null then raise exception 'سجل الدخول أولاً'; end if;
 if p_seats_count not between 1 and 8 or p_pickup_lat is null or p_pickup_lng is null or abs(p_pickup_lat)>90 or abs(p_pickup_lng)>180 then raise exception 'راجع عدد المقاعد وموقع الاستلام'; end if;
 select * into v_trip from public.bus_trips where id=p_trip_id for update;
 if not found or v_trip.status not in ('open','full') then raise exception 'الرحلة لم تعد متاحة'; end if;
 if v_trip.driver_id=v_uid then raise exception 'لا يمكنك الانضمام لقائمة انتظار رحلتك'; end if;
 if v_trip.available_seats>=p_seats_count and v_trip.status='open' then raise exception 'توجد مقاعد متاحة الآن، احجز مباشرة'; end if;
 if v_trip.fare_per_seat is null then raise exception 'السعر غير محدد لهذه الرحلة'; end if;
 if exists(select 1 from public.bus_bookings where trip_id=p_trip_id and customer_id=v_uid and status in ('confirmed','boarded')) then raise exception 'لديك حجز نشط بالفعل'; end if;
 if exists(select 1 from public.bus_waitlist where trip_id=p_trip_id and customer_id=v_uid and status='waiting') then raise exception 'أنت بالفعل في قائمة الانتظار لهذه الرحلة'; end if;
 select coalesce(full_name,'عميل معارف'),phone into v_name,v_phone from public.profiles where id=v_uid;
 v_total:=round(v_trip.fare_per_seat*p_seats_count+v_trip.booking_fee,2);
 insert into public.bus_waitlist(trip_id,customer_id,customer_name,customer_phone,seats_count,pickup_lat,pickup_lng,pickup_label,fare_per_seat,booking_fee,total_fare)
 values(p_trip_id,v_uid,coalesce(v_name,'عميل معارف'),v_phone,p_seats_count,p_pickup_lat,p_pickup_lng,coalesce(nullif(trim(p_pickup_label),''),'موقع محدد على الخريطة'),v_trip.fare_per_seat,v_trip.booking_fee,v_total) returning id into v_id;
 insert into public.maaref_notifications(user_id,event_key,category,title,body,target_path,payload)
 values(v_uid,'bus_waitlist_joined_'||v_id::text,'delivery','تمت إضافتك لقائمة انتظار الباص','الأجرة المقدرة '||v_total||' جنيه. لن يتم تحصيلها إلا بعد تأكيد الحجز.','./bus.html',jsonb_build_object('trip_id',p_trip_id,'waitlist_id',v_id,'total_fare',v_total));
 return jsonb_build_object('ok',true,'waitlist_id',v_id,'total_fare',v_total,'message','تمت إضافتك لقائمة الانتظار. الأجرة المتوقعة '||v_total||' جنيه ولا يتم تأكيدها إلا بعد توفر المقاعد.');
end; $$;

create table if not exists public.bus_trip_cases(
 id uuid primary key default gen_random_uuid(), trip_id uuid not null references public.bus_trips(id) on delete cascade,
 booking_id uuid references public.bus_bookings(id) on delete set null, reporter_id uuid not null references auth.users(id) on delete cascade,
 driver_id uuid not null references auth.users(id) on delete cascade, case_type text not null check(case_type in ('complaint','sos')),
 category text not null default 'other', details text not null, current_lat double precision, current_lng double precision,
 status text not null default 'new' check(status in ('new','acknowledged','in_progress','resolved','closed')),
 admin_note text, created_at timestamptz not null default now(), updated_at timestamptz not null default now()
);
create index if not exists bus_trip_cases_admin_idx on public.bus_trip_cases(status,case_type,created_at desc);
alter table public.bus_trip_cases enable row level security;
revoke all on public.bus_trip_cases from anon,authenticated;
grant select on public.bus_trip_cases to authenticated;
drop policy if exists bus_trip_cases_participant_read on public.bus_trip_cases;
create policy bus_trip_cases_participant_read on public.bus_trip_cases for select to authenticated using(reporter_id=(select auth.uid()) or driver_id=(select auth.uid()) or (select private.is_platform_admin()));

create or replace function public.bus_create_trip_case(p_trip_id uuid,p_booking_id uuid,p_case_type text,p_category text,p_details text,p_lat double precision default null,p_lng double precision default null)
returns uuid language plpgsql security definer set search_path='' as $$
declare v_uid uuid:=(select auth.uid()); v_trip public.bus_trips; v_case uuid; v_admin record; v_other uuid;
begin
 if v_uid is null then raise exception 'سجل الدخول أولاً'; end if;
 if p_case_type not in ('complaint','sos') then raise exception 'نوع البلاغ غير صحيح'; end if;
 if length(trim(coalesce(p_details,'')))<4 then raise exception 'اكتب تفاصيل مختصرة تساعدنا على التدخل'; end if;
 if (p_lat is not null and abs(p_lat)>90) or (p_lng is not null and abs(p_lng)>180) then raise exception 'إحداثيات الموقع غير صحيحة'; end if;
 select * into v_trip from public.bus_trips where id=p_trip_id;
 if not found then raise exception 'الرحلة غير موجودة'; end if;
 if v_trip.driver_id<>v_uid and not exists(select 1 from public.bus_bookings where id=p_booking_id and trip_id=p_trip_id and customer_id=v_uid and status in ('confirmed','boarded','no_show','cancelled')) then raise exception 'لا تملك صلاحية الإبلاغ عن هذه الرحلة'; end if;
 if v_trip.driver_id=v_uid and p_booking_id is not null and not exists(select 1 from public.bus_bookings where id=p_booking_id and trip_id=p_trip_id) then raise exception 'الحجز غير مرتبط بالرحلة'; end if;
 insert into public.bus_trip_cases(trip_id,booking_id,reporter_id,driver_id,case_type,category,details,current_lat,current_lng)
 values(p_trip_id,p_booking_id,v_uid,v_trip.driver_id,p_case_type,coalesce(nullif(trim(p_category),''),'other'),trim(p_details),p_lat,p_lng) returning id into v_case;
 for v_admin in select user_id from public.platform_admins loop
  insert into public.maaref_notifications(user_id,event_key,category,title,body,target_path,payload)
  values(v_admin.user_id,'bus_case_'||v_case::text,'system',case when p_case_type='sos' then '🚨 استغاثة عاجلة من رحلة باص' else 'شكوى جديدة في رحلة باص' end,left(trim(p_details),220),'./bus-admin.html#cases',jsonb_build_object('case_id',v_case,'trip_id',p_trip_id,'type',p_case_type,'lat',p_lat,'lng',p_lng));
 end loop;
 if v_uid<>v_trip.driver_id then v_other:=v_trip.driver_id; else select customer_id into v_other from public.bus_bookings where id=p_booking_id; end if;
 if v_other is not null and v_other<>v_uid then
  insert into public.maaref_notifications(user_id,event_key,category,title,body,target_path,payload)
  values(v_other,'bus_case_participant_'||v_case::text,'system',case when p_case_type='sos' then 'استغاثة عاجلة في الرحلة' else 'بلاغ بخصوص الرحلة' end,left(trim(p_details),180),'./bus.html',jsonb_build_object('case_id',v_case,'trip_id',p_trip_id,'type',p_case_type));
 end if;
 return v_case;
end; $$;

create or replace function public.bus_admin_list_cases()
returns setof public.bus_trip_cases language plpgsql security definer set search_path='' as $$
begin
 if not (select private.is_platform_admin()) then raise exception 'غير مصرح للإدارة'; end if;
 return query select * from public.bus_trip_cases order by case when case_type='sos' and status not in ('resolved','closed') then 0 else 1 end,created_at desc;
end; $$;
create or replace function public.bus_admin_update_case(p_case_id uuid,p_status text,p_note text default null)
returns boolean language plpgsql security definer set search_path='' as $$
declare v_case public.bus_trip_cases;
begin
 if not (select private.is_platform_admin()) then raise exception 'غير مصرح للإدارة'; end if;
 if p_status not in ('acknowledged','in_progress','resolved','closed') then raise exception 'حالة البلاغ غير صحيحة'; end if;
 update public.bus_trip_cases set status=p_status,admin_note=nullif(trim(coalesce(p_note,'')),''),updated_at=now() where id=p_case_id returning * into v_case;
 if not found then return false; end if;
 insert into public.maaref_notifications(user_id,event_key,category,title,body,target_path,payload)
 values(v_case.reporter_id,'bus_case_update_'||v_case.id::text||'_'||p_status||'_'||extract(epoch from clock_timestamp())::bigint,'system','تحديث بلاغك في رحلة الباص',case p_status when 'acknowledged' then 'تم استلام البلاغ' when 'in_progress' then 'فريق معارف يتابع البلاغ' when 'resolved' then 'تم التعامل مع البلاغ' else 'تم إغلاق البلاغ' end,'./bus.html',jsonb_build_object('case_id',v_case.id,'status',p_status,'note',p_note));
 return true;
end; $$;

revoke all on function public.bus_admin_list_fare_rules() from public,anon;
grant execute on function public.bus_admin_list_fare_rules() to authenticated;
revoke all on function public.bus_admin_upsert_fare_rule(uuid,text,text,text,numeric,numeric,boolean) from public,anon;
grant execute on function public.bus_admin_upsert_fare_rule(uuid,text,text,text,numeric,numeric,boolean) to authenticated;
revoke all on function public.bus_start_trip(double precision,double precision,double precision,text,integer,uuid) from public,anon;
grant execute on function public.bus_start_trip(double precision,double precision,double precision,text,integer,uuid) to authenticated;
revoke all on function public.bus_book_seats(uuid,integer,double precision,double precision,text) from public,anon;
grant execute on function public.bus_book_seats(uuid,integer,double precision,double precision,text) to authenticated;
revoke all on function public.bus_join_waitlist(uuid,integer,double precision,double precision,text) from public,anon;
grant execute on function public.bus_join_waitlist(uuid,integer,double precision,double precision,text) to authenticated;
revoke all on function public.bus_create_trip_case(uuid,uuid,text,text,text,double precision,double precision) from public,anon;
grant execute on function public.bus_create_trip_case(uuid,uuid,text,text,text,double precision,double precision) to authenticated;
revoke all on function public.bus_admin_list_cases() from public,anon;
grant execute on function public.bus_admin_list_cases() to authenticated;
revoke all on function public.bus_admin_update_case(uuid,text,text) from public,anon;
grant execute on function public.bus_admin_update_case(uuid,text,text) to authenticated;

do $$
begin
 if exists(select 1 from pg_publication where pubname='supabase_realtime') then
  if not exists(select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename='bus_fare_rules') then execute 'alter publication supabase_realtime add table public.bus_fare_rules'; end if;
  if not exists(select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename='bus_trip_cases') then execute 'alter publication supabase_realtime add table public.bus_trip_cases'; end if;
 end if;
end $$;
