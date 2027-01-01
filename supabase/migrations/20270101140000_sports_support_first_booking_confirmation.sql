-- Support-first confirmation gate for court bookings.
-- New requests stay in support review until staff has contacted and confirmed the player.
-- Only then are they exposed to the facility owner for availability confirmation.
alter table public.sports_bookings
  drop constraint if exists sports_bookings_status_check;
alter table public.sports_bookings
  add constraint sports_bookings_status_check
  check (status in ('requested','support_review','owner_confirmation_pending','confirmed','rejected','cancelled','completed'));

-- Keep the court time reserved through every review state. Without this,
-- two customers could submit overlapping requests while support is reviewing.
alter table public.sports_bookings
  drop constraint if exists sports_bookings_no_active_overlap;
alter table public.sports_bookings
  add constraint sports_bookings_no_active_overlap
  exclude using gist (
    court_id with =,
    tstzrange(starts_at,ends_at,'[)') with &&
  )
  where (status in ('requested','support_review','owner_confirmation_pending','confirmed'));

alter table public.sports_bookings
  add column if not exists support_confirmed_at timestamptz,
  add column if not exists support_confirmed_by uuid references auth.users(id) on delete restrict,
  add column if not exists support_note text not null default '',
  add column if not exists customer_name text not null default '',
  add column if not exists customer_phone text not null default '';
alter table public.sports_bookings
  drop constraint if exists sports_bookings_customer_name_check,
  drop constraint if exists sports_bookings_customer_phone_check;
alter table public.sports_bookings
  add constraint sports_bookings_customer_name_check check (customer_name='' or char_length(trim(customer_name)) between 2 and 120),
  add constraint sports_bookings_customer_phone_check check (customer_phone='' or (customer_phone ~ '^\\+?[0-9][0-9 ()-]{6,18}

-- New bookings enter the support queue, never the venue owner's queue directly.
drop function if exists public.sports_create_booking(uuid,timestamptz,timestamptz,text,text,text);
create or replace function public.sports_create_booking(
  p_court_id uuid,p_starts_at timestamptz,p_ends_at timestamptz,p_customer_name text,p_customer_phone text,p_customer_note text
)
returns uuid language plpgsql security definer set search_path=''
as $$
declare
 v_booking_id uuid;v_owner uuid;v_weekday integer;v_start_local time;v_end_local time;
 v_duration integer;v_price numeric(10,2);v_open time;v_close time;v_phone_digits text;
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if p_customer_name is null or char_length(trim(p_customer_name)) not between 2 and 120 then raise exception 'Enter your full name (2 to 120 characters)'; end if;
 if p_customer_phone is null or p_customer_phone !~ '^\\+?[0-9][0-9 ()-]{6,18} or p_ends_at is null or p_ends_at<=p_starts_at or p_starts_at<=now() then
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
 insert into public.sports_bookings(court_id,customer_user_id,starts_at,ends_at,amount,customer_name,customer_phone,customer_note,status)
 values(p_court_id,auth.uid(),p_starts_at,p_ends_at,v_price,trim(p_customer_name),trim(p_customer_phone),left(trim(coalesce(p_customer_note,'')),500),'support_review')
 returning id into v_booking_id;
 return v_booking_id;
exception when exclusion_violation or deadlock_detected then
 raise exception 'This court time was just booked by someone else; choose another time' using errcode='23P01';
end $$;

 then raise exception 'Enter a valid phone number'; end if;
 v_phone_digits:=regexp_replace(p_customer_phone,'[^0-9]','','g');
 if char_length(v_phone_digits) not between 8 and 15 then raise exception 'Enter a valid phone number'; end if;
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
 customer_name text,customer_email text,customer_phone text,owner_user_id uuid,starts_at timestamptz,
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
 select b.id,f.name,c.name,f.city,b.customer_user_id,b.customer_name,u.email,
  b.customer_phone,f.owner_user_id,b.starts_at,b.ends_at,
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

revoke all on function public.sports_create_booking(uuid,timestamptz,timestamptz,text,text,text) from public,anon,authenticated;
revoke all on function public.sports_support_list_booking_queue() from public,anon,authenticated;
revoke all on function public.sports_support_confirm_customer_booking(uuid,boolean,text) from public,anon,authenticated;
revoke all on function public.sports_owner_update_booking(uuid,text,text) from public,anon,authenticated;
revoke all on function public.sports_customer_cancel_booking(uuid,text) from public,anon,authenticated;
grant execute on function public.sports_create_booking(uuid,timestamptz,timestamptz,text,text,text) to authenticated;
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


-- Platform-owner cancellation window: 24 hours free by default.
-- Late cancellation is recorded for operations only; no fee or penalty is charged.
create table if not exists public.sports_booking_cancellation_policy (
 policy_id boolean primary key default true check (policy_id=true),
 free_cancel_hours integer not null default 24 check (free_cancel_hours between 0 and 720),
 updated_by uuid references auth.users(id) on delete restrict,
 updated_at timestamptz not null default now()
);
insert into public.sports_booking_cancellation_policy(policy_id,free_cancel_hours)
values(true,24) on conflict(policy_id) do nothing;
alter table public.sports_booking_cancellation_policy enable row level security;
revoke all on public.sports_booking_cancellation_policy from public,anon,authenticated;
alter table public.sports_bookings
 add column if not exists cancellation_free_hours_snapshot integer,
 add column if not exists cancellation_is_late boolean not null default false,
 add column if not exists cancelled_at timestamptz;
update public.sports_bookings
 set cancellation_free_hours_snapshot=24
 where status='confirmed' and cancellation_free_hours_snapshot is null;

create or replace function public.sports_admin_get_booking_cancellation_policy()
returns table(free_cancel_hours integer,updated_at timestamptz)
language plpgsql stable security definer set search_path=''
as $$
begin
 if auth.uid() is null or not exists(select 1 from public.platform_admins a where a.user_id=auth.uid()) then
  raise exception 'Platform administrator access required' using errcode='42501';
 end if;
 return query select p.free_cancel_hours,p.updated_at
 from public.sports_booking_cancellation_policy p where p.policy_id=true;
end $$;

create or replace function public.sports_admin_set_booking_cancellation_hours(p_hours integer)
returns void language plpgsql security definer set search_path=''
as $$
begin
 if auth.uid() is null or not exists(select 1 from public.platform_admins a where a.user_id=auth.uid()) then
  raise exception 'Platform administrator access required' using errcode='42501';
 end if;
 if p_hours is null or p_hours<0 or p_hours>720 then
  raise exception 'Free cancellation window must be between 0 and 720 hours';
 end if;
 insert into public.sports_booking_cancellation_policy(policy_id,free_cancel_hours,updated_by,updated_at)
 values(true,p_hours,auth.uid(),now())
 on conflict(policy_id) do update
 set free_cancel_hours=excluded.free_cancel_hours,updated_by=excluded.updated_by,updated_at=now();
end $$;

-- Snapshot the current policy when the venue confirms the booking. Later policy
-- edits apply to new confirmations, not bookings already confirmed.
create or replace function public.sports_owner_update_booking(p_booking_id uuid,p_status text,p_note text default '')
returns void language plpgsql security definer set search_path=''
as $$
declare v_current text;v_starts_at timestamptz;v_ends_at timestamptz;v_free_hours integer;
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if p_status not in ('confirmed','rejected','completed') then raise exception 'Unsupported owner status'; end if;
 select b.status,b.starts_at,b.ends_at into v_current,v_starts_at,v_ends_at
 from public.sports_bookings b
 join public.sports_courts c on c.id=b.court_id
 join public.sports_facilities f on f.id=c.facility_id
 where b.id=p_booking_id and f.owner_user_id=auth.uid()
 for update of b;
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
 if p_status='confirmed' then
  select p.free_cancel_hours into v_free_hours from public.sports_booking_cancellation_policy p where p.policy_id=true;
  update public.sports_bookings set status=p_status,
   cancellation_free_hours_snapshot=coalesce(cancellation_free_hours_snapshot,v_free_hours,24),
   owner_note=left(trim(coalesce(p_note,'')),500),updated_at=now() where id=p_booking_id;
 else
  update public.sports_bookings set status=p_status,
   owner_note=left(trim(coalesce(p_note,'')),500),updated_at=now() where id=p_booking_id;
 end if;
end $$;

create or replace function public.sports_customer_cancel_booking(p_booking_id uuid,p_note text default '')
returns void language plpgsql security definer set search_path=''
as $$
declare v_status text;v_starts_at timestamptz;v_free_hours integer;
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 select status,starts_at,cancellation_free_hours_snapshot
 into v_status,v_starts_at,v_free_hours
 from public.sports_bookings
 where id=p_booking_id and customer_user_id=auth.uid()
 for update;
 if not found then raise exception 'Booking not found' using errcode='42501'; end if;
 if v_status not in ('requested','support_review','owner_confirmation_pending','confirmed') or v_starts_at<=now() then
  raise exception 'This booking can no longer be cancelled';
 end if;
 if v_free_hours is null then
  select p.free_cancel_hours into v_free_hours from public.sports_booking_cancellation_policy p where p.policy_id=true;
 end if;
 update public.sports_bookings
 set status='cancelled',
     cancellation_is_late=case when coalesce(v_free_hours,24)=0 then true else (v_starts_at-now())<make_interval(hours=>coalesce(v_free_hours,24)) end,
     cancelled_at=now(),
     customer_note=left(trim(coalesce(p_note,'')),500),
     updated_at=now()
 where id=p_booking_id;
end $$;

drop function if exists public.sports_list_my_bookings();
create function public.sports_list_my_bookings()
returns table(
 id uuid,court_id uuid,facility_name text,court_name text,starts_at timestamptz,ends_at timestamptz,
 amount numeric,currency text,status text,customer_note text,owner_note text,is_customer boolean,
 cash_collected boolean,collected_at timestamptz,cancellation_is_late boolean,cancelled_at timestamptz
)
language sql stable security definer set search_path=''
as $$
 select b.id,b.court_id,f.name,c.name,b.starts_at,b.ends_at,b.amount,b.currency,b.status,
  b.customer_note,b.owner_note,(b.customer_user_id=auth.uid()),
  (bc.booking_id is not null),bc.collected_at,b.cancellation_is_late,b.cancelled_at
 from public.sports_bookings b
 join public.sports_courts c on c.id=b.court_id
 join public.sports_facilities f on f.id=c.facility_id
 left join public.sports_booking_collections bc on bc.booking_id=b.id
 where auth.uid() is not null and (b.customer_user_id=auth.uid() or f.owner_user_id=auth.uid())
 order by b.starts_at desc
$$;

revoke all on function public.sports_admin_get_booking_cancellation_policy() from public,anon,authenticated;
revoke all on function public.sports_admin_set_booking_cancellation_hours(integer) from public,anon,authenticated;
revoke all on function public.sports_owner_update_booking(uuid,text,text) from public,anon,authenticated;
revoke all on function public.sports_customer_cancel_booking(uuid,text) from public,anon,authenticated;
revoke all on function public.sports_list_my_bookings() from public,anon,authenticated;
grant execute on function public.sports_admin_get_booking_cancellation_policy() to authenticated;
grant execute on function public.sports_admin_set_booking_cancellation_hours(integer) to authenticated;
grant execute on function public.sports_owner_update_booking(uuid,text,text) to authenticated;
grant execute on function public.sports_customer_cancel_booking(uuid,text) to authenticated;
grant execute on function public.sports_list_my_bookings() to authenticated;
 and char_length(regexp_replace(customer_phone,'[^0-9]','','g')) between 8 and 15));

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

revoke all on function public.sports_create_booking(uuid,timestamptz,timestamptz,text,text,text) from public,anon,authenticated;
revoke all on function public.sports_support_list_booking_queue() from public,anon,authenticated;
revoke all on function public.sports_support_confirm_customer_booking(uuid,boolean,text) from public,anon,authenticated;
revoke all on function public.sports_owner_update_booking(uuid,text,text) from public,anon,authenticated;
revoke all on function public.sports_customer_cancel_booking(uuid,text) from public,anon,authenticated;
grant execute on function public.sports_create_booking(uuid,timestamptz,timestamptz,text,text,text) to authenticated;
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


-- Platform-owner cancellation window: 24 hours free by default.
-- Late cancellation is recorded for operations only; no fee or penalty is charged.
create table if not exists public.sports_booking_cancellation_policy (
 policy_id boolean primary key default true check (policy_id=true),
 free_cancel_hours integer not null default 24 check (free_cancel_hours between 0 and 720),
 updated_by uuid references auth.users(id) on delete restrict,
 updated_at timestamptz not null default now()
);
insert into public.sports_booking_cancellation_policy(policy_id,free_cancel_hours)
values(true,24) on conflict(policy_id) do nothing;
alter table public.sports_booking_cancellation_policy enable row level security;
revoke all on public.sports_booking_cancellation_policy from public,anon,authenticated;
alter table public.sports_bookings
 add column if not exists cancellation_free_hours_snapshot integer,
 add column if not exists cancellation_is_late boolean not null default false,
 add column if not exists cancelled_at timestamptz;
update public.sports_bookings
 set cancellation_free_hours_snapshot=24
 where status='confirmed' and cancellation_free_hours_snapshot is null;

create or replace function public.sports_admin_get_booking_cancellation_policy()
returns table(free_cancel_hours integer,updated_at timestamptz)
language plpgsql stable security definer set search_path=''
as $$
begin
 if auth.uid() is null or not exists(select 1 from public.platform_admins a where a.user_id=auth.uid()) then
  raise exception 'Platform administrator access required' using errcode='42501';
 end if;
 return query select p.free_cancel_hours,p.updated_at
 from public.sports_booking_cancellation_policy p where p.policy_id=true;
end $$;

create or replace function public.sports_admin_set_booking_cancellation_hours(p_hours integer)
returns void language plpgsql security definer set search_path=''
as $$
begin
 if auth.uid() is null or not exists(select 1 from public.platform_admins a where a.user_id=auth.uid()) then
  raise exception 'Platform administrator access required' using errcode='42501';
 end if;
 if p_hours is null or p_hours<0 or p_hours>720 then
  raise exception 'Free cancellation window must be between 0 and 720 hours';
 end if;
 insert into public.sports_booking_cancellation_policy(policy_id,free_cancel_hours,updated_by,updated_at)
 values(true,p_hours,auth.uid(),now())
 on conflict(policy_id) do update
 set free_cancel_hours=excluded.free_cancel_hours,updated_by=excluded.updated_by,updated_at=now();
end $$;

-- Snapshot the current policy when the venue confirms the booking. Later policy
-- edits apply to new confirmations, not bookings already confirmed.
create or replace function public.sports_owner_update_booking(p_booking_id uuid,p_status text,p_note text default '')
returns void language plpgsql security definer set search_path=''
as $$
declare v_current text;v_starts_at timestamptz;v_ends_at timestamptz;v_free_hours integer;
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if p_status not in ('confirmed','rejected','completed') then raise exception 'Unsupported owner status'; end if;
 select b.status,b.starts_at,b.ends_at into v_current,v_starts_at,v_ends_at
 from public.sports_bookings b
 join public.sports_courts c on c.id=b.court_id
 join public.sports_facilities f on f.id=c.facility_id
 where b.id=p_booking_id and f.owner_user_id=auth.uid()
 for update of b;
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
 if p_status='confirmed' then
  select p.free_cancel_hours into v_free_hours from public.sports_booking_cancellation_policy p where p.policy_id=true;
  update public.sports_bookings set status=p_status,
   cancellation_free_hours_snapshot=coalesce(cancellation_free_hours_snapshot,v_free_hours,24),
   owner_note=left(trim(coalesce(p_note,'')),500),updated_at=now() where id=p_booking_id;
 else
  update public.sports_bookings set status=p_status,
   owner_note=left(trim(coalesce(p_note,'')),500),updated_at=now() where id=p_booking_id;
 end if;
end $$;

create or replace function public.sports_customer_cancel_booking(p_booking_id uuid,p_note text default '')
returns void language plpgsql security definer set search_path=''
as $$
declare v_status text;v_starts_at timestamptz;v_free_hours integer;
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501'; end if;
 select status,starts_at,cancellation_free_hours_snapshot
 into v_status,v_starts_at,v_free_hours
 from public.sports_bookings
 where id=p_booking_id and customer_user_id=auth.uid()
 for update;
 if not found then raise exception 'Booking not found' using errcode='42501'; end if;
 if v_status not in ('requested','support_review','owner_confirmation_pending','confirmed') or v_starts_at<=now() then
  raise exception 'This booking can no longer be cancelled';
 end if;
 if v_free_hours is null then
  select p.free_cancel_hours into v_free_hours from public.sports_booking_cancellation_policy p where p.policy_id=true;
 end if;
 update public.sports_bookings
 set status='cancelled',
     cancellation_is_late=case when coalesce(v_free_hours,24)=0 then true else (v_starts_at-now())<make_interval(hours=>coalesce(v_free_hours,24)) end,
     cancelled_at=now(),
     customer_note=left(trim(coalesce(p_note,'')),500),
     updated_at=now()
 where id=p_booking_id;
end $$;

drop function if exists public.sports_list_my_bookings();
create function public.sports_list_my_bookings()
returns table(
 id uuid,court_id uuid,facility_name text,court_name text,starts_at timestamptz,ends_at timestamptz,
 amount numeric,currency text,status text,customer_note text,owner_note text,is_customer boolean,
 cash_collected boolean,collected_at timestamptz,cancellation_is_late boolean,cancelled_at timestamptz
)
language sql stable security definer set search_path=''
as $$
 select b.id,b.court_id,f.name,c.name,b.starts_at,b.ends_at,b.amount,b.currency,b.status,
  b.customer_note,b.owner_note,(b.customer_user_id=auth.uid()),
  (bc.booking_id is not null),bc.collected_at,b.cancellation_is_late,b.cancelled_at
 from public.sports_bookings b
 join public.sports_courts c on c.id=b.court_id
 join public.sports_facilities f on f.id=c.facility_id
 left join public.sports_booking_collections bc on bc.booking_id=b.id
 where auth.uid() is not null and (b.customer_user_id=auth.uid() or f.owner_user_id=auth.uid())
 order by b.starts_at desc
$$;

revoke all on function public.sports_admin_get_booking_cancellation_policy() from public,anon,authenticated;
revoke all on function public.sports_admin_set_booking_cancellation_hours(integer) from public,anon,authenticated;
revoke all on function public.sports_owner_update_booking(uuid,text,text) from public,anon,authenticated;
revoke all on function public.sports_customer_cancel_booking(uuid,text) from public,anon,authenticated;
revoke all on function public.sports_list_my_bookings() from public,anon,authenticated;
grant execute on function public.sports_admin_get_booking_cancellation_policy() to authenticated;
grant execute on function public.sports_admin_set_booking_cancellation_hours(integer) to authenticated;
grant execute on function public.sports_owner_update_booking(uuid,text,text) to authenticated;
grant execute on function public.sports_customer_cancel_booking(uuid,text) to authenticated;
grant execute on function public.sports_list_my_bookings() to authenticated;
