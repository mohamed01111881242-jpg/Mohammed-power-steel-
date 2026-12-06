create table if not exists public.bus_waitlist (
 id uuid primary key default gen_random_uuid(),
 trip_id uuid not null references public.bus_trips(id) on delete cascade,
 customer_id uuid not null references auth.users(id) on delete cascade,
 customer_name text not null default 'عميل معارف',
 customer_phone text,
 seats_count integer not null check(seats_count between 1 and 8),
 pickup_lat double precision not null check(abs(pickup_lat)<=90),
 pickup_lng double precision not null check(abs(pickup_lng)<=180),
 pickup_label text not null default 'موقع محدد على الخريطة',
 status text not null default 'waiting' check(status in ('waiting','promoted','cancelled','expired')),
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now()
);
create index if not exists bus_waitlist_trip_queue_idx on public.bus_waitlist(trip_id,status,created_at);
create unique index if not exists bus_waitlist_one_active_per_customer on public.bus_waitlist(trip_id,customer_id) where status='waiting';
alter table public.bus_waitlist enable row level security;
revoke all on public.bus_waitlist from anon,authenticated;
grant select on public.bus_waitlist to authenticated;
drop policy if exists bus_waitlist_customer_read on public.bus_waitlist;
create policy bus_waitlist_customer_read on public.bus_waitlist for select to authenticated using(customer_id=(select auth.uid()));
drop policy if exists bus_waitlist_driver_read on public.bus_waitlist;
create policy bus_waitlist_driver_read on public.bus_waitlist for select to authenticated using(exists(select 1 from public.bus_trips t where t.id=trip_id and t.driver_id=(select auth.uid())));
drop policy if exists bus_waitlist_admin_read on public.bus_waitlist;
create policy bus_waitlist_admin_read on public.bus_waitlist for select to authenticated using((select private.is_platform_admin()));
create or replace function public.bus_join_waitlist(p_trip_id uuid,p_seats_count integer,p_pickup_lat double precision,p_pickup_lng double precision,p_pickup_label text default 'موقع محدد على الخريطة') returns jsonb
language plpgsql security definer set search_path='' as $$
declare v_uid uuid:=(select auth.uid()); v_trip public.bus_trips; v_name text; v_phone text; v_id uuid;
begin
 if v_uid is null then raise exception 'سجل الدخول أولاً'; end if;
 if p_seats_count not between 1 and 8 or p_pickup_lat is null or p_pickup_lng is null or abs(p_pickup_lat)>90 or abs(p_pickup_lng)>180 then raise exception 'راجع عدد المقاعد وموقع الاستلام'; end if;
 select * into v_trip from public.bus_trips where id=p_trip_id for update;
 if not found or v_trip.status not in ('open','full') then raise exception 'الرحلة لم تعد متاحة'; end if;
 if v_trip.driver_id=v_uid then raise exception 'لا يمكنك الانضمام لقائمة انتظار رحلتك'; end if;
 if v_trip.available_seats>=p_seats_count and v_trip.status='open' then raise exception 'توجد مقاعد متاحة الآن، احجز مباشرة'; end if;
 if exists(select 1 from public.bus_bookings where trip_id=p_trip_id and customer_id=v_uid and status in ('confirmed','boarded')) then raise exception 'لديك حجز نشط بالفعل'; end if;
 if exists(select 1 from public.bus_waitlist where trip_id=p_trip_id and customer_id=v_uid and status='waiting') then raise exception 'أنت بالفعل في قائمة الانتظار لهذه الرحلة'; end if;
 select coalesce(full_name,'عميل معارف'),phone into v_name,v_phone from public.profiles where id=v_uid;
 insert into public.bus_waitlist(trip_id,customer_id,customer_name,customer_phone,seats_count,pickup_lat,pickup_lng,pickup_label)
 values(p_trip_id,v_uid,coalesce(v_name,'عميل معارف'),v_phone,p_seats_count,p_pickup_lat,p_pickup_lng,coalesce(nullif(trim(p_pickup_label),''),'موقع محدد على الخريطة')) returning id into v_id;
 insert into public.maaref_notifications(user_id,event_key,category,title,body,target_path,payload)
 values(v_uid,'bus_waitlist_joined_'||v_id::text,'delivery','تمت إضافتك لقائمة انتظار الباص','هنبلغك فور توفر مقاعد مناسبة في الرحلة.','./bus.html',jsonb_build_object('trip_id',p_trip_id,'waitlist_id',v_id));
 return jsonb_build_object('ok',true,'waitlist_id',v_id,'message','تمت إضافتك لقائمة الانتظار. سنؤكد الحجز تلقائيًا عند توفر مقاعد مناسبة.');
end; $$;
create or replace function public.bus_cancel_booking(p_booking_id uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare v_uid uuid:=(select auth.uid()); v_booking public.bus_bookings; v_trip public.bus_trips; v_wait public.bus_waitlist; v_promoted integer:=0;
begin
 if v_uid is null then raise exception 'سجل الدخول أولاً'; end if;
 select * into v_booking from public.bus_bookings where id=p_booking_id for update;
 if not found then raise exception 'الحجز غير موجود'; end if;
 select * into v_trip from public.bus_trips where id=v_booking.trip_id for update;
 if v_booking.customer_id<>v_uid and v_trip.driver_id<>v_uid and not (select private.is_platform_admin()) then raise exception 'غير مصرح بإلغاء هذا الحجز'; end if;
 if v_booking.status<>'confirmed' then raise exception 'لا يمكن إلغاء هذا الحجز في حالته الحالية'; end if;
 update public.bus_bookings set status='cancelled',cancelled_at=now(),updated_at=now() where id=p_booking_id;
 if v_trip.status in ('open','full') then
  update public.bus_trips set available_seats=least(total_seats,available_seats+v_booking.seats_count),status='open',updated_at=now() where id=v_trip.id returning * into v_trip;
  loop
   select * into v_wait from public.bus_waitlist where trip_id=v_trip.id and status='waiting' and seats_count<=v_trip.available_seats order by created_at,id limit 1 for update skip locked;
   exit when not found;
   insert into public.bus_bookings(trip_id,customer_id,customer_name,customer_phone,seats_count,pickup_lat,pickup_lng,pickup_label)
   values(v_trip.id,v_wait.customer_id,v_wait.customer_name,v_wait.customer_phone,v_wait.seats_count,v_wait.pickup_lat,v_wait.pickup_lng,v_wait.pickup_label);
   update public.bus_waitlist set status='promoted',updated_at=now() where id=v_wait.id;
   update public.bus_trips set available_seats=available_seats-v_wait.seats_count,status=case when available_seats-v_wait.seats_count=0 then 'full' else 'open' end,updated_at=now() where id=v_trip.id returning * into v_trip;
   insert into public.maaref_notifications(user_id,event_key,category,title,body,target_path,payload)
   values(v_wait.customer_id,'bus_waitlist_promoted_'||v_wait.id::text,'delivery','اتأكد حجزك في الباص','توفر عدد المقاعد المطلوب وتم تحويل انتظارك إلى حجز مؤكد.','./bus.html',jsonb_build_object('trip_id',v_trip.id,'waitlist_id',v_wait.id));
   v_promoted:=v_promoted+1;
  end loop;
 end if;
 return jsonb_build_object('ok',true,'promoted_count',v_promoted,'message',case when v_promoted>0 then 'تم إلغاء الحجز وتأكيد حجز تلقائي من قائمة الانتظار' else 'تم إلغاء الحجز وتحديث المقاعد المتاحة' end);
end; $$;
create or replace function public.bus_cancel_waitlist(p_waitlist_id uuid) returns boolean
language plpgsql security definer set search_path='' as $$
declare v_uid uuid:=(select auth.uid());
begin
 if v_uid is null then raise exception 'سجل الدخول أولاً'; end if;
 update public.bus_waitlist set status='cancelled',updated_at=now() where id=p_waitlist_id and customer_id=v_uid and status='waiting';
 if not found then raise exception 'طلب الانتظار غير موجود أو تم تحويله لحجز'; end if;
 return true;
end; $$;
revoke all on function public.bus_join_waitlist(uuid,integer,double precision,double precision,text) from public,anon;
grant execute on function public.bus_join_waitlist(uuid,integer,double precision,double precision,text) to authenticated;
revoke all on function public.bus_cancel_booking(uuid) from public,anon;
grant execute on function public.bus_cancel_booking(uuid) to authenticated;
revoke all on function public.bus_cancel_waitlist(uuid) from public,anon;
grant execute on function public.bus_cancel_waitlist(uuid) to authenticated;
