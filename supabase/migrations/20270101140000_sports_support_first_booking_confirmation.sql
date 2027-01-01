-- Support-first confirmation gate for court bookings.
-- New requests stay in support review until staff has contacted and confirmed the player.
-- Only then are they exposed to the facility owner for availability confirmation.
alter table public.sports_bookings
  drop constraint if exists sports_bookings_status_check;
alter table public.sports_bookings
  add constraint sports_bookings_status_check
  check (status in ('requested','support_review','owner_confirmation_pending','confirmed','rejected','cancelled','completed'));

alter table public.sports_bookings
  add column if not exists support_confirmed_at timestamptz,
  add column if not exists support_confirmed_by uuid references auth.users(id) on delete restrict,
  add column if not exists support_note text not null default '';

-- New bookings enter the support queue, never the venue owner's queue directly.
create or replace function public.sports_create_booking(
  p_court_id uuid,p_starts_at timestamptz,p_ends_at timestamptz,p_customer_note text default ''
)
returns uuid language plpgsql security definer set search_path=''
as $$
declare
 v_booking_id uuid;v_owner uuid;v_weekday integer;v_start_local time;v_end_local time;
 v_duration integer;v_price numeric(10,2);v_open time;v_close time;
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if p_starts_at is null or p_ends_at is null or p_ends_at<=p_starts_at or p_starts_at<=now() then
  raise exception 'Invalid booking time';
 end if;
 if p_starts_at<>date_trunc('minute',p_starts_at) or p_ends_at<>date_trunc('minute',p_ends_at) then
  raise exception 'Booking times must use whole minutes';
 end if;
 v_duration:=extract(epoch from (p_ends_at-p_starts_at))/60;
 if v_duration not in (30,60,90,120,150,180) then raise exception 'Unsupported booking duration'; end if;
 v_weekday:=extract(dow from (p_starts_at at time zone 'Africa/Cairo'))::integer;
 v_start_local:=(p_starts_at at time zone 'Africa/Cairo')::time;
 v_end_local:=(p_ends_at at time zone 'Africa/Cairo')::time;
 if extract(minute from v_start_local)::integer not in (0,30) then raise exception 'Booking must start on a 30-minute boundary'; end if;
 select f.owner_user_id into v_owner
 from public.sports_courts c join public.sports_facilities f on f.id=c.facility_id
 where c.id=p_court_id and c.is_active and f.is_active and f.is_approved;
 if v_owner is null then raise exception 'Court is not available'; end if;
 if v_owner=auth.uid() then raise exception 'Facility owners cannot book their own courts'; end if;
 select h.opens_at,h.closes_at into v_open,v_close from public.sports_court_hours h
 where h.court_id=p_court_id and h.weekday=v_weekday and not h.is_closed;
 if not found or v_start_local<v_open or v_end_local>v_close or v_end_local<=v_start_local then
  raise exception 'Court is closed for the selected time';
 end if;
 if exists(select 1 from public.sports_court_blackouts b where b.court_id=p_court_id and tstzrange(b.starts_at,b.ends_at,'[)') && tstzrange(p_starts_at,p_ends_at,'[)')) then
  raise exception 'Court is blocked for maintenance or a private event';
 end if;
 select p.price into v_price from public.sports_court_pricing p
 where p.court_id=p_court_id and p.weekday=v_weekday and p.is_active
  and p.duration_minutes=v_duration and v_start_local>=p.starts_at and v_end_local<=p.ends_at
 order by p.price asc,p.created_at desc limit 1;
 if v_price is null then raise exception 'No active price covers this time and duration'; end if;
 insert into public.sports_bookings(court_id,customer_user_id,starts_at,ends_at,amount,customer_note,status)
 values(p_court_id,auth.uid(),p_starts_at,p_ends_at,v_price,left(trim(coalesce(p_customer_note,'')),500),'support_review')
 returning id into v_booking_id;
 return v_booking_id;
exception when exclusion_violation or deadlock_detected then
 raise exception 'This court time was just booked by someone else; choose another time' using errcode='23P01';
end $$;

create or replace function public.sports_support_list_booking_queue()
returns table(
 id uuid,facility_name text,court_name text,city text,customer_user_id uuid,
 customer_email text,customer_phone text,owner_user_id uuid,starts_at timestamptz,
 ends_at timestamptz,amount numeric,currency text,status text,customer_note text,
 support_note text,created_at timestamptz
)
language plpgsql stable security definer set search_path=''
as $$
begin
 if auth.uid() is null or not exists(select 1 from public.platform_admins a where a.user_id=auth.uid()) then
  raise exception 'Platform support access required' using errcode='42501';
 end if;
 return query
 select b.id,f.name,c.name,f.city,b.customer_user_id,u.email,
  coalesce(u.phone,u.raw_user_meta_data->>'phone'),f.owner_user_id,b.starts_at,b.ends_at,
  b.amount,b.currency,b.status,b.customer_note,b.support_note,b.created_at
 from public.sports_bookings b
 join public.sports_courts c on c.id=b.court_id
 join public.sports_facilities f on f.id=c.facility_id
 join auth.users u on u.id=b.customer_user_id
 where b.status in ('support_review','requested','owner_confirmation_pending')
 order by b.created_at asc,b.id
 limit 200;
end $$;

create or replace function public.sports_support_confirm_customer_booking(
 p_booking_id uuid,p_customer_confirmed boolean,p_note text default ''
)
returns text language plpgsql security definer set search_path=''
as $$
declare v_status text;v_result text;
begin
 if auth.uid() is null or not exists(select 1 from public.platform_admins a where a.user_id=auth.uid()) then
  raise exception 'Platform support access required' using errcode='42501';
 end if;
 if p_customer_confirmed is null then raise exception 'Customer confirmation decision is required'; end if;
 select status into v_status from public.sports_bookings where id=p_booking_id for update;
 if not found then raise exception 'Booking not found'; end if;
 if v_status not in ('support_review','requested') then
  raise exception 'Booking is no longer waiting for customer confirmation';
 end if;
 if p_customer_confirmed then
  v_result:='owner_confirmation_pending';
  update public.sports_bookings
   set status=v_result,support_confirmed_at=now(),support_confirmed_by=auth.uid(),
       support_note=left(trim(coalesce(p_note,'')),500),updated_at=now()
   where id=p_booking_id;
 else
  v_result:='cancelled';
  update public.sports_bookings
   set status=v_result,support_note=left(trim(coalesce(p_note,'')),500),updated_at=now()
   where id=p_booking_id;
 end if;
 return v_result;
end $$;

create or replace function public.sports_owner_update_booking(p_booking_id uuid,p_status text,p_note text default '')
returns void language plpgsql security definer set search_path=''
as $$
declare v_current text;v_starts_at timestamptz;v_ends_at timestamptz;
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if p_status not in ('confirmed','rejected','completed') then raise exception 'Unsupported owner status'; end if;
 select b.status,b.starts_at,b.ends_at into v_current,v_starts_at,v_ends_at from public.sports_bookings b
 join public.sports_courts c on c.id=b.court_id join public.sports_facilities f on f.id=c.facility_id
 where b.id=p_booking_id and f.owner_user_id=auth.uid() for update of b;
 if not found then raise exception 'Booking not found or not owned by you' using errcode='42501'; end if;
 if (v_current='owner_confirmation_pending' and p_status not in ('confirmed','rejected'))
   or (v_current='confirmed' and p_status<>'completed') then
  raise exception 'Invalid booking status transition';
 end if;
 if v_current not in ('owner_confirmation_pending','confirmed') then
  raise exception 'Booking must be confirmed by Maaref support before venue review';
 end if;
 if p_status='confirmed' and v_starts_at<=now() then raise exception 'A booking cannot be confirmed after its start time'; end if;
 if p_status='completed' and v_ends_at>now() then raise exception 'A future booking cannot be completed'; end if;
 update public.sports_bookings set status=p_status,owner_note=left(trim(coalesce(p_note,'')),500),updated_at=now() where id=p_booking_id;
end $$;

create or replace function public.sports_customer_cancel_booking(p_booking_id uuid,p_note text default '')
returns void language plpgsql security definer set search_path=''
as $$
declare v_status text;v_starts_at timestamptz;
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 select status,starts_at into v_status,v_starts_at from public.sports_bookings where id=p_booking_id and customer_user_id=auth.uid() for update;
 if not found then raise exception 'Booking not found' using errcode='42501'; end if;
 if v_status not in ('requested','support_review','owner_confirmation_pending','confirmed') or v_starts_at<=now() then
  raise exception 'This booking can no longer be cancelled';
 end if;
 update public.sports_bookings set status='cancelled',customer_note=left(trim(coalesce(p_note,'')),500),updated_at=now() where id=p_booking_id;
end $$;

revoke all on function public.sports_create_booking(uuid,timestamptz,timestamptz,text) from public,anon,authenticated;
revoke all on function public.sports_support_list_booking_queue() from public,anon,authenticated;
revoke all on function public.sports_support_confirm_customer_booking(uuid,boolean,text) from public,anon,authenticated;
revoke all on function public.sports_owner_update_booking(uuid,text,text) from public,anon,authenticated;
revoke all on function public.sports_customer_cancel_booking(uuid,text) from public,anon,authenticated;
grant execute on function public.sports_create_booking(uuid,timestamptz,timestamptz,text) to authenticated;
grant execute on function public.sports_support_list_booking_queue() to authenticated;
grant execute on function public.sports_support_confirm_customer_booking(uuid,boolean,text) to authenticated;
grant execute on function public.sports_owner_update_booking(uuid,text,text) to authenticated;
grant execute on function public.sports_customer_cancel_booking(uuid,text) to authenticated;


-- Route fresh requests to the platform support queue, not to the venue.
-- Once support confirms the player, the status transition notifies both player and venue.
create or replace function private.notify_sports_booking()
returns trigger language plpgsql security definer set search_path=''
as $$
declare
 v_owner_user_id uuid;v_facility_name text;v_court_name text;v_when text;
 v_body text;v_status_label text;v_actor uuid;v_admin_user_id uuid;
begin
 select f.owner_user_id,f.name,c.name into v_owner_user_id,v_facility_name,v_court_name
 from public.sports_courts c join public.sports_facilities f on f.id=c.facility_id
 where c.id=new.court_id;
 if v_owner_user_id is null then return new; end if;
 v_when:=to_char(new.starts_at at time zone 'Africa/Cairo','DD/MM/YYYY HH24:MI')
  ||' – '||to_char(new.ends_at at time zone 'Africa/Cairo','HH24:MI');
 v_body:=left(coalesce(v_facility_name,'ملعب')||' · '||coalesce(v_court_name,'ملعب فرعي')||' · '||v_when,220);
 v_actor:=auth.uid();
 if tg_op='INSERT' then
  if new.status='support_review' then
   for v_admin_user_id in select a.user_id from public.platform_admins a loop
    perform private.queue_maaref_notification(
     v_admin_user_id,'sports-booking-support:'||new.id::text||':'||v_admin_user_id::text,
     'system','طلب حجز جديد يحتاج تواصل الدعم',v_body,'sports-owner.html',
     jsonb_build_object('booking_id',new.id,'status',new.status)
    );
   end loop;
  elsif new.status='requested' then
   perform private.queue_maaref_notification(
    v_owner_user_id,'sports-booking-created:'||new.id::text,'system',
    'طلب حجز ملعب جديد',v_body,'sports-owner.html',
    jsonb_build_object('booking_id',new.id,'facility_id',(select facility_id from public.sports_courts where id=new.court_id),'court_id',new.court_id,'status',new.status)
   );
  end if;
  return new;
 end if;
 if new.status is not distinct from old.status then return new; end if;
 v_status_label:=case new.status
  when 'owner_confirmation_pending' then 'تم تأكيد بيانات الحجز - مطلوب مراجعة الملعب'
  when 'confirmed' then 'تم تأكيد حجز الملعب'
  when 'rejected' then 'تم رفض طلب حجز الملعب'
  when 'cancelled' then 'تم إلغاء حجز الملعب'
  when 'completed' then 'اكتمل حجز الملعب'
  else 'تم تحديث حالة حجز الملعب'
 end;
 v_body:=left(v_status_label||' · '||v_body,220);
 if v_actor is null or v_actor<>new.customer_user_id then
  perform private.queue_maaref_notification(
   new.customer_user_id,'sports-booking-status:'||new.id::text||':'||new.status,
   'system',v_status_label,v_body,'sports.html',
   jsonb_build_object('booking_id',new.id,'court_id',new.court_id,'status',new.status)
  );
 end if;
 if v_actor is null or v_actor<>v_owner_user_id then
  perform private.queue_maaref_notification(
   v_owner_user_id,'sports-booking-status-owner:'||new.id::text||':'||new.status,
   'system',v_status_label,v_body,'sports-owner.html',
   jsonb_build_object('booking_id',new.id,'court_id',new.court_id,'status',new.status)
  );
 end if;
 return new;
end $$;
revoke all on function private.notify_sports_booking() from public,anon,authenticated;
