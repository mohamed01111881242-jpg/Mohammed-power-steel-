
create table if not exists public.platform_feature_controls (
  feature_key text primary key check (feature_key ~ '^[a-z][a-z0-9_]{2,63}$'),
  enabled boolean not null default true,
  message text not null default '',
  updated_by uuid references auth.users(id) on delete set null,
  updated_at timestamptz not null default now()
);

alter table public.platform_feature_controls enable row level security;
grant select on public.platform_feature_controls to anon, authenticated;
grant insert, update, delete on public.platform_feature_controls to authenticated;

drop policy if exists platform_feature_controls_public_read on public.platform_feature_controls;
create policy platform_feature_controls_public_read
on public.platform_feature_controls for select
to anon, authenticated
using (true);

drop policy if exists platform_feature_controls_owner_manage on public.platform_feature_controls;
create policy platform_feature_controls_owner_manage
on public.platform_feature_controls for all
to authenticated
using ((select private.is_platform_admin()))
with check ((select private.is_platform_admin()));

create or replace function public.platform_feature_is_enabled(p_feature_key text)
returns boolean
language sql
stable
security invoker
set search_path = ''
as $$
  select case
    when p_feature_key = 'maintenance_mode'
      then coalesce((select enabled from public.platform_feature_controls where feature_key = 'maintenance_mode'), false)
    when coalesce((select enabled from public.platform_feature_controls where feature_key = 'maintenance_mode'), false)
      then false
    else coalesce((select enabled from public.platform_feature_controls where feature_key = p_feature_key), true)
  end;
$$;

grant execute on function public.platform_feature_is_enabled(text) to anon, authenticated;

create or replace function private.audit_platform_feature_control()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_key text;
  v_action text;
  v_details jsonb;
begin
  if auth.uid() is null then
    if tg_op = 'DELETE' then return old; else return new; end if;
  end if;

  if tg_op = 'INSERT' then
    v_key := new.feature_key;
    v_action := 'feature_control.created';
    v_details := jsonb_build_object('feature_key', new.feature_key, 'enabled', new.enabled, 'message', new.message);
  elsif tg_op = 'UPDATE' then
    v_key := new.feature_key;
    if old.enabled is not distinct from new.enabled and old.message is not distinct from new.message then
      return new;
    end if;
    v_action := 'feature_control.updated';
    v_details := jsonb_build_object(
      'feature_key', new.feature_key,
      'before', jsonb_build_object('enabled', old.enabled, 'message', old.message),
      'after', jsonb_build_object('enabled', new.enabled, 'message', new.message)
    );
  else
    v_key := old.feature_key;
    v_action := 'feature_control.deleted';
    v_details := jsonb_build_object('feature_key', old.feature_key, 'enabled', old.enabled, 'message', old.message);
  end if;

  insert into public.platform_admin_audit_log(actor_user_id, action, entity_type, entity_id, details)
  values (auth.uid(), v_action, 'platform_feature_control', null, v_details);

  if tg_op = 'DELETE' then return old; else return new; end if;
end;
$$;

revoke all on function private.audit_platform_feature_control() from public, anon, authenticated;

drop trigger if exists trg_audit_platform_feature_control on public.platform_feature_controls;
create trigger trg_audit_platform_feature_control
after insert or update or delete on public.platform_feature_controls
for each row execute function private.audit_platform_feature_control();

insert into public.platform_feature_controls(feature_key, enabled, message)
values
 ('marketplace_requests', true, 'طلبات السوق متاحة حاليًا'),
 ('delivery_orders', true, 'طلبات التوصيل متاحة حاليًا'),
 ('bus_service', true, 'حجز الباصات والرحلات متاح حاليًا'),
 ('city_requests', true, 'طلبات المدينة متاحة حاليًا'),
 ('maintenance_mode', false, 'الخدمات الجديدة متوقفة مؤقتًا للصيانة')
on conflict (feature_key) do nothing;

drop policy if exists service_requests_feature_gate on public.service_requests;
create policy service_requests_feature_gate
on public.service_requests as restrictive
for insert to authenticated
with check (
  public.platform_feature_is_enabled(
    case when request_type in ('food_order', 'delivery') then 'delivery_orders'
    else 'marketplace_requests' end
  )
);

create or replace function public.bus_book_seats(
  p_trip_id uuid,
  p_seats_count integer,
  p_pickup_lat double precision,
  p_pickup_lng double precision,
  p_pickup_label text default 'موقعي على الخريطة'::text
)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_uid uuid := (select auth.uid());
  v_trip public.bus_trips;
  v_booking public.bus_bookings;
  v_name text;
  v_phone text;
  v_total numeric(10,2);
begin
  if v_uid is null then raise exception 'سجل الدخول أولاً'; end if;
  if not public.platform_feature_is_enabled('bus_service') then raise exception 'حجز الباصات متوقف مؤقتًا من الإدارة'; end if;
  if p_seats_count < 1 or p_seats_count > 8 or p_pickup_lat is null or p_pickup_lng is null or abs(p_pickup_lat) > 90 or abs(p_pickup_lng) > 180 then
    raise exception 'راجع عدد المقاعد وموقع الاستلام';
  end if;
  select * into v_trip from public.bus_trips where id = p_trip_id for update;
  if not found or v_trip.status <> 'open' or v_trip.available_seats < p_seats_count then raise exception 'المقاعد المطلوبة لم تعد متاحة'; end if;
  if v_trip.driver_id = v_uid then raise exception 'لا يمكنك حجز مقعد في رحلتك'; end if;
  if v_trip.fare_per_seat is null then raise exception 'السعر غير محدد لهذه الرحلة؛ تواصل مع الإدارة'; end if;
  if exists(select 1 from public.bus_bookings where trip_id = p_trip_id and customer_id = v_uid and status in ('confirmed','boarded')) then raise exception 'لديك حجز نشط بالفعل في هذه الرحلة'; end if;
  select coalesce(full_name,'عميل معارف'), phone into v_name, v_phone from public.profiles where id = v_uid;
  v_total := round(v_trip.fare_per_seat * p_seats_count + v_trip.booking_fee, 2);
  insert into public.bus_bookings(trip_id,customer_id,customer_name,customer_phone,seats_count,pickup_lat,pickup_lng,pickup_label,fare_per_seat,booking_fee,total_fare)
  values(p_trip_id,v_uid,coalesce(v_name,'عميل معارف'),v_phone,p_seats_count,p_pickup_lat,p_pickup_lng,coalesce(nullif(trim(p_pickup_label),''),'موقع محدد على الخريطة'),v_trip.fare_per_seat,v_trip.booking_fee,v_total)
  returning * into v_booking;
  update public.bus_trips set available_seats = available_seats - p_seats_count, status = case when available_seats - p_seats_count = 0 then 'full' else 'open' end, updated_at = now() where id = p_trip_id;
  insert into public.maaref_notifications(user_id,event_key,category,title,body,target_path,payload)
  values(v_trip.driver_id,'bus_new_booking_'||v_booking.id::text,'delivery','حجز جديد في رحلتك',v_name||' حجز '||p_seats_count||' مقعد بإجمالي '||v_total||' جنيه.','./bus.html#driver',jsonb_build_object('trip_id',p_trip_id,'booking_id',v_booking.id,'total_fare',v_total));
  return jsonb_build_object('ok',true,'booking_id',v_booking.id,'seats_reserved',p_seats_count,'fare_per_seat',v_trip.fare_per_seat,'booking_fee',v_trip.booking_fee,'total_fare',v_total,'message','تم تأكيد حجز المقاعد بإجمالي '||v_total||' جنيه');
end;
$function$;

create or replace function public.bus_join_waitlist(
  p_trip_id uuid,
  p_seats_count integer,
  p_pickup_lat double precision,
  p_pickup_lng double precision,
  p_pickup_label text default 'موقع محدد على الخريطة'::text
)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_uid uuid := (select auth.uid());
  v_trip public.bus_trips;
  v_name text;
  v_phone text;
  v_id uuid;
  v_total numeric(10,2);
begin
  if v_uid is null then raise exception 'سجل الدخول أولاً'; end if;
  if not public.platform_feature_is_enabled('bus_service') then raise exception 'حجز الباصات متوقف مؤقتًا من الإدارة'; end if;
  if p_seats_count not between 1 and 8 or p_pickup_lat is null or p_pickup_lng is null or abs(p_pickup_lat) > 90 or abs(p_pickup_lng) > 180 then raise exception 'راجع عدد المقاعد وموقع الاستلام'; end if;
  select * into v_trip from public.bus_trips where id = p_trip_id for update;
  if not found or v_trip.status not in ('open','full') then raise exception 'الرحلة لم تعد متاحة'; end if;
  if v_trip.driver_id = v_uid then raise exception 'لا يمكنك الانضمام لقائمة انتظار رحلتك'; end if;
  if v_trip.available_seats >= p_seats_count and v_trip.status = 'open' then raise exception 'توجد مقاعد متاحة الآن، احجز مباشرة'; end if;
  if v_trip.fare_per_seat is null then raise exception 'السعر غير محدد لهذه الرحلة'; end if;
  if exists(select 1 from public.bus_bookings where trip_id = p_trip_id and customer_id = v_uid and status in ('confirmed','boarded')) then raise exception 'لديك حجز نشط بالفعل'; end if;
  if exists(select 1 from public.bus_waitlist where trip_id = p_trip_id and customer_id = v_uid and status = 'waiting') then raise exception 'أنت بالفعل في قائمة الانتظار لهذه الرحلة'; end if;
  select coalesce(full_name,'عميل معارف'), phone into v_name, v_phone from public.profiles where id = v_uid;
  v_total := round(v_trip.fare_per_seat * p_seats_count + v_trip.booking_fee, 2);
  insert into public.bus_waitlist(trip_id,customer_id,customer_name,customer_phone,seats_count,pickup_lat,pickup_lng,pickup_label,fare_per_seat,booking_fee,total_fare)
  values(p_trip_id,v_uid,coalesce(v_name,'عميل معارف'),v_phone,p_seats_count,p_pickup_lat,p_pickup_lng,coalesce(nullif(trim(p_pickup_label),''),'موقع محدد على الخريطة'),v_trip.fare_per_seat,v_trip.booking_fee,v_total)
  returning id into v_id;
  insert into public.maaref_notifications(user_id,event_key,category,title,body,target_path,payload)
  values(v_uid,'bus_waitlist_joined_'||v_id::text,'delivery','تمت إضافتك لقائمة انتظار الباص','الأجرة المقدرة '||v_total||' جنيه. لن يتم تحصيلها إلا بعد تأكيد الحجز.','./bus.html',jsonb_build_object('trip_id',p_trip_id,'waitlist_id',v_id,'total_fare',v_total));
  return jsonb_build_object('ok',true,'waitlist_id',v_id,'total_fare',v_total,'message','تمت إضافتك لقائمة الانتظار. الأجرة المتوقعة '||v_total||' جنيه ولا يتم تأكيدها إلا بعد توفر المقاعد.');
end;
$function$;

create or replace function public.bus_start_trip(
  p_lat double precision,
  p_lng double precision,
  p_accuracy_m double precision,
  p_route_label text,
  p_available_seats integer,
  p_fare_rule_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_uid uuid := (select auth.uid());
  v_driver public.bus_driver_profiles;
  v_trip public.bus_trips;
  v_fare public.bus_fare_rules;
begin
  if v_uid is null then raise exception 'سجل الدخول أولاً'; end if;
  if not public.platform_feature_is_enabled('bus_service') then raise exception 'تشغيل رحلات الباصات متوقف مؤقتًا من الإدارة'; end if;
  if p_lat is null or p_lng is null or abs(p_lat) > 90 or abs(p_lng) > 180 then raise exception 'موقع السيارة غير صالح'; end if;
  select * into v_driver from public.bus_driver_profiles where user_id = v_uid for update;
  if not found or v_driver.approval_status <> 'approved' or not v_driver.is_active then raise exception 'حساب السائق لم يعتمد أو موقوف من الإدارة'; end if;
  if p_available_seats is null or p_available_seats < 1 or p_available_seats > v_driver.vehicle_seats then raise exception 'عدد المقاعد الفاضية لازم يكون من 1 إلى سعة العربية المسجلة'; end if;
  select * into v_fare from public.bus_fare_rules where id = p_fare_rule_id and is_active for share;
  if not found or v_fare.service_area <> v_driver.service_area or v_fare.vehicle_type <> v_driver.vehicle_type then raise exception 'اختر تعريفة معتمدة لنوع عربيتك ومنطقة تشغيلك'; end if;
  if exists(select 1 from public.bus_trips where driver_id = v_uid and status in ('open','full')) then raise exception 'لديك رحلة مفتوحة بالفعل'; end if;
  insert into public.bus_trips(driver_id,driver_name,service_area,route_label,vehicle_type,plate_number,total_seats,available_seats,current_lat,current_lng,location_accuracy_m,location_updated_at,fare_rule_id,fare_per_seat,booking_fee)
  values(v_uid,v_driver.full_name,v_driver.service_area,v_fare.route_label,v_driver.vehicle_type,v_driver.plate_number,v_driver.vehicle_seats,p_available_seats,p_lat,p_lng,p_accuracy_m,now(),v_fare.id,v_fare.fare_per_seat,v_fare.booking_fee)
  returning * into v_trip;
  return jsonb_build_object('ok',true,'trip_id',v_trip.id,'available_seats',v_trip.available_seats,'status',v_trip.status,'fare_per_seat',v_trip.fare_per_seat,'booking_fee',v_trip.booking_fee);
end;
$function$;

create or replace function public.city_submit_service_request(
  p_category text,
  p_title text,
  p_details text,
  p_district text default null::text,
  p_contact_phone text default null::text,
  p_needed_by date default null::date
)
returns uuid
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_id uuid;
  v_admin uuid := '75f6839d-7ee7-42ca-848f-b7bf4e6ac76e';
begin
  if auth.uid() is null then raise exception 'يجب تسجيل الدخول أولاً'; end if;
  if not public.platform_feature_is_enabled('city_requests') then raise exception 'طلبات خدمات المدينة متوقفة مؤقتًا من الإدارة'; end if;
  if p_category not in ('صحة','طعام','صيانة','تعليم','تسوق','نقل','توصيل','ورش','عقارات','أخرى') then raise exception 'نوع الخدمة غير صحيح'; end if;
  if char_length(trim(coalesce(p_title,''))) not between 4 and 120 then raise exception 'اكتب عنواناً واضحاً للخدمة'; end if;
  if char_length(trim(coalesce(p_details,''))) not between 8 and 2000 then raise exception 'اكتب تفاصيل أكثر عن طلبك'; end if;
  insert into public.city_service_requests(customer_id,category,title,details,district,contact_phone,needed_by)
  values(auth.uid(),p_category,trim(p_title),trim(p_details),nullif(trim(coalesce(p_district,'')),''),nullif(trim(coalesce(p_contact_phone,'')),''),p_needed_by)
  returning id into v_id;
  insert into public.maaref_notifications(user_id,event_key,category,title,body,target_path,payload)
  select v_admin,'city_service_request_new_'||v_id::text,'new_request','طلب خدمة جديد من العبور الجديدة',trim(p_title)||' · القسم: '||p_category,'./city-admin.html',jsonb_build_object('request_id',v_id,'category',p_category)
  where exists(select 1 from public.platform_admins where user_id = v_admin);
  return v_id;
end;
$function$;
