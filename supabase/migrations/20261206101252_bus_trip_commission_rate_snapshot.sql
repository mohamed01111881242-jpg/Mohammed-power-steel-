alter table public.bus_trips add column if not exists platform_commission_percent numeric(5,2) null check (platform_commission_percent is null or (platform_commission_percent>=0 and platform_commission_percent<=100));

create or replace function public.bus_start_trip(p_lat double precision,p_lng double precision,p_accuracy_m double precision,p_route_label text,p_available_seats integer,p_fare_rule_id uuid)
returns jsonb language plpgsql security definer set search_path=''
as $function$
declare
 v_uid uuid := (select auth.uid());
 v_driver public.bus_driver_profiles;
 v_trip public.bus_trips;
 v_fare public.bus_fare_rules;
 v_commission numeric(5,2);
begin
 if v_uid is null then raise exception 'سجل الدخول أولاً'; end if;
 if not public.platform_feature_is_enabled('bus_service') then raise exception 'تشغيل رحلات الباصات متوقف مؤقتًا من الإدارة'; end if;
 if p_lat is null or p_lng is null or abs(p_lat)>90 or abs(p_lng)>180 then raise exception 'موقع السيارة غير صالح'; end if;
 select * into v_driver from public.bus_driver_profiles where user_id=v_uid for update;
 if not found or v_driver.approval_status<>'approved' or not v_driver.is_active then raise exception 'حساب السائق لم يعتمد أو موقوف من الإدارة'; end if;
 if p_available_seats is null or p_available_seats<1 or p_available_seats>v_driver.vehicle_seats then raise exception 'عدد المقاعد الفاضية لازم يكون من 1 إلى سعة العربية المسجلة'; end if;
 select * into v_fare from public.bus_fare_rules where id=p_fare_rule_id and is_active for share;
 if not found or v_fare.service_area<>v_driver.service_area or v_fare.vehicle_type<>v_driver.vehicle_type then raise exception 'اختر تعريفة معتمدة لنوع عربيتك ومنطقة تشغيلك'; end if;
 if exists(select 1 from public.bus_trips where driver_id=v_uid and status in ('open','full')) then raise exception 'لديك رحلة مفتوحة بالفعل'; end if;
 select platform_commission_percent into v_commission from public.bus_platform_settings where id=true;
 insert into public.bus_trips(driver_id,driver_name,service_area,route_label,vehicle_type,plate_number,total_seats,available_seats,current_lat,current_lng,location_accuracy_m,location_updated_at,fare_rule_id,fare_per_seat,booking_fee,platform_commission_percent)
 values(v_uid,v_driver.full_name,v_driver.service_area,v_fare.route_label,v_driver.vehicle_type,v_driver.plate_number,v_driver.vehicle_seats,p_available_seats,p_lat,p_lng,p_accuracy_m,now(),v_fare.id,v_fare.fare_per_seat,v_fare.booking_fee,v_commission)
 returning * into v_trip;
 return jsonb_build_object('ok',true,'trip_id',v_trip.id,'available_seats',v_trip.available_seats,'status',v_trip.status,'fare_per_seat',v_trip.fare_per_seat,'booking_fee',v_trip.booking_fee,'platform_commission_percent',v_trip.platform_commission_percent);
end;
$function$;

create or replace function public.bus_driver_wallet_summary()
returns jsonb language plpgsql stable security definer set search_path=pg_catalog,public,private
as $$
declare
 v_uid uuid := auth.uid();
 v_rate numeric(5,2);
 v_gross numeric(12,2);
 v_due numeric(12,2);
 v_paid numeric(12,2);
 v_trips integer;
 v_bookings integer;
 v_payments jsonb;
 v_history jsonb;
begin
 if v_uid is null then raise exception 'سجل الدخول أولاً'; end if;
 if not exists(select 1 from public.bus_driver_profiles where user_id=v_uid) then raise exception 'لا يوجد ملف سائق لهذا الحساب'; end if;
 select platform_commission_percent into v_rate from public.bus_platform_settings where id=true;
 select coalesce(sum(b.total_fare),0),coalesce(sum(round(b.total_fare*t.platform_commission_percent/100,2)),0),count(distinct t.id),count(b.id)
 into v_gross,v_due,v_trips,v_bookings
 from public.bus_trips t join public.bus_bookings b on b.trip_id=t.id
 where t.driver_id=v_uid and t.status='completed' and b.status='boarded';
 select coalesce(sum(amount_egp),0) into v_paid from public.bus_driver_wallet_payments where driver_id=v_uid;
 select coalesce(jsonb_agg(jsonb_build_object('id',p.id,'amount_egp',p.amount_egp,'payment_method',p.payment_method,'reference_note',p.reference_note,'received_at',p.received_at) order by p.received_at desc),'[]'::jsonb)
 into v_payments from (select * from public.bus_driver_wallet_payments where driver_id=v_uid order by received_at desc limit 30) p;
 select coalesce(jsonb_agg(jsonb_build_object('trip_id',x.trip_id,'route_label',x.route_label,'ended_at',x.ended_at,'bookings_count',x.bookings_count,'collected_egp',x.collected_egp,'commission_percent',x.commission_percent,'platform_due_egp',x.platform_due_egp) order by x.ended_at desc),'[]'::jsonb)
 into v_history from (
  select t.id trip_id,t.route_label,t.ended_at,count(b.id)::int bookings_count,coalesce(sum(b.total_fare),0)::numeric(12,2) collected_egp,
   t.platform_commission_percent commission_percent,coalesce(sum(round(b.total_fare*t.platform_commission_percent/100,2)),0)::numeric(12,2) platform_due_egp
  from public.bus_trips t join public.bus_bookings b on b.trip_id=t.id
  where t.driver_id=v_uid and t.status='completed' and b.status='boarded'
  group by t.id,t.route_label,t.ended_at,t.platform_commission_percent order by t.ended_at desc limit 30
 ) x;
 return jsonb_build_object('commission_percent',v_rate,'gross_collected_egp',v_gross,'platform_due_egp',v_due,'paid_to_platform_egp',v_paid,'remaining_due_egp',greatest(v_due-v_paid,0),'completed_trips',v_trips,'completed_bookings',v_bookings,'payments',v_payments,'history',v_history);
end;
$$;
revoke all on function public.bus_driver_wallet_summary() from public,anon;
grant execute on function public.bus_driver_wallet_summary() to authenticated;

create or replace function public.bus_admin_wallet_overview()
returns jsonb language plpgsql stable security definer set search_path=pg_catalog,public,private
as $$
declare v_rate numeric(5,2); v_rows jsonb;
begin
 if auth.uid() is null or not coalesce(public.admin_check_platform_permission('transport.read'),false) then raise exception 'غير مصرح بعرض محافظ السائقين'; end if;
 select platform_commission_percent into v_rate from public.bus_platform_settings where id=true;
 select coalesce(jsonb_agg(jsonb_build_object('driver_id',d.user_id,'full_name',d.full_name,'phone',d.phone,'gross_collected_egp',coalesce(g.gross,0),'platform_due_egp',coalesce(g.due,0),'paid_egp',coalesce(p.paid,0),'remaining_due_egp',greatest(coalesce(g.due,0)-coalesce(p.paid,0),0)) order by d.full_name),'[]'::jsonb)
 into v_rows from public.bus_driver_profiles d
 left join lateral (
  select coalesce(sum(b.total_fare),0) gross,coalesce(sum(round(b.total_fare*t.platform_commission_percent/100,2)),0) due
  from public.bus_trips t join public.bus_bookings b on b.trip_id=t.id
  where t.driver_id=d.user_id and t.status='completed' and b.status='boarded'
 ) g on true
 left join lateral (select coalesce(sum(amount_egp),0) paid from public.bus_driver_wallet_payments where driver_id=d.user_id) p on true;
 return jsonb_build_object('commission_percent',v_rate,'drivers',v_rows);
end $$;
revoke all on function public.bus_admin_wallet_overview() from public,anon;
grant execute on function public.bus_admin_wallet_overview() to authenticated;