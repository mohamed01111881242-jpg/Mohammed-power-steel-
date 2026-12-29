\set ON_ERROR_STOP on

do $role_anon$
begin
  create role anon nologin;
exception when duplicate_object then null;
end $role_anon$;
do $role_auth$
begin
  create role authenticated nologin;
exception when duplicate_object then null;
end $role_auth$;

create schema if not exists private;
create table public.bus_trips (
  id uuid primary key,
  driver_id uuid,
  opened_at timestamptz not null,
  status text not null default 'open',
  boarding_closed_at timestamptz,
  ended_at timestamptz,
  updated_at timestamptz not null default now()
);
create table public.bus_bookings (
  id uuid primary key,
  trip_id uuid not null references public.bus_trips(id),
  customer_id uuid,
  status text not null default 'confirmed'
);
create table public.bus_waitlist (
  id uuid primary key,
  trip_id uuid not null references public.bus_trips(id),
  customer_id uuid,
  status text not null default 'waiting'
);

create table public.maaref_notifications (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null,
  event_key text not null,
  category text not null,
  title text not null,
  body text not null default '',
  target_path text not null default 'customer.html',
  payload jsonb not null default '{}'::jsonb,
  read_at timestamptz,
  created_at timestamptz not null default now(),
  unique(user_id,event_key)
);
create table public.maaref_notification_jobs (
  id uuid primary key default gen_random_uuid(),
  notification_id uuid not null,
  user_id uuid not null,
  channel text not null,
  status text not null default 'pending',
  attempts integer not null default 0,
  next_attempt_at timestamptz not null default now(),
  last_error text,
  sent_at timestamptz,
  created_at timestamptz not null default now(),
  unique(notification_id,channel)
);

create or replace function private.queue_maaref_notification(
  p_user_id uuid,
  p_event_key text,
  p_category text,
  p_title text,
  p_body text,
  p_target_path text,
  p_payload jsonb default '{}'::jsonb
) returns uuid
language plpgsql
security definer
set search_path to ''
as $function$
declare v_id uuid;
begin
  if p_user_id is null then return null; end if;
  insert into public.maaref_notifications(user_id,event_key,category,title,body,target_path,payload)
  values(p_user_id,p_event_key,p_category,p_title,p_body,p_target_path,coalesce(p_payload,'{}'::jsonb))
  on conflict (user_id,event_key) do nothing
  returning id into v_id;
  if v_id is not null then
    insert into public.maaref_notification_jobs(notification_id,user_id,channel)
    values(v_id,p_user_id,'push'),(v_id,p_user_id,'whatsapp')
    on conflict (notification_id,channel) do nothing;
  end if;
  return v_id;
end;
$function$;

\ir ../migrations/20261229155509_auto_close_bus_trips_after_90_minutes.sql
\ir ../migrations/20261229170000_notify_bus_trip_auto_closed.sql

insert into public.bus_trips(id,driver_id,opened_at,status) values
 ('00000000-0000-0000-0000-000000000001',null,now()-interval '89 minutes','open'),
 ('00000000-0000-0000-0000-000000000002','90000000-0000-0000-0000-000000000001',now()-interval '89 minutes','open'),
 ('00000000-0000-0000-0000-000000000004',null,now()-interval '95 minutes','full');

-- Participants are inserted while the trip is still inside the booking window.
insert into public.bus_bookings(id,trip_id,customer_id,status) values
 ('10000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000001','90000000-0000-0000-0000-000000000002','confirmed'),
 ('10000000-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000002','90000000-0000-0000-0000-000000000003','confirmed'),
 ('10000000-0000-0000-0000-000000000003','00000000-0000-0000-0000-000000000002','90000000-0000-0000-0000-000000000004','boarded'),
 ('10000000-0000-0000-0000-000000000004','00000000-0000-0000-0000-000000000002','90000000-0000-0000-0000-000000000005','cancelled');
insert into public.bus_waitlist(id,trip_id,customer_id,status)
values ('20000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000002','90000000-0000-0000-0000-000000000006','waiting');

-- Age the participant trip past the 90-minute threshold after its valid test fixtures exist.
update public.bus_trips set opened_at=now()-interval '91 minutes'
where id='00000000-0000-0000-0000-000000000002';

-- A current trip remains bookable.
insert into public.bus_bookings(id,trip_id,customer_id,status)
values ('10000000-0000-0000-0000-000000000005','00000000-0000-0000-0000-000000000001','90000000-0000-0000-0000-000000000007','confirmed');

-- A stale trip must be rejected for a new booking.
do $assert_booking$
declare v_message text;
begin
  begin
    insert into public.bus_bookings(id,trip_id)
    values ('10000000-0000-0000-0000-000000000006','00000000-0000-0000-0000-000000000002');
    raise exception 'TEST_FAILURE: stale booking insert was accepted';
  exception when others then
    get stacked diagnostics v_message = message_text;
    if v_message not like '%90 دقيقة%' then raise; end if;
  end;
end $assert_booking$;

-- The same guard protects the waitlist path.
do $assert_waitlist$
declare v_message text;
begin
  begin
    insert into public.bus_waitlist(id,trip_id)
    values ('20000000-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000002');
    raise exception 'TEST_FAILURE: stale waitlist insert was accepted';
  exception when others then
    get stacked diagnostics v_message = message_text;
    if v_message not like '%90 دقيقة%' then raise; end if;
  end;
end $assert_waitlist$;

-- Future-dated open rows are not bookable either.
insert into public.bus_trips(id,opened_at,status)
values ('00000000-0000-0000-0000-000000000003',now()+interval '1 hour','open');
do $assert_future$
declare v_message text;
begin
  begin
    insert into public.bus_bookings(id,trip_id)
    values ('10000000-0000-0000-0000-000000000007','00000000-0000-0000-0000-000000000003');
    raise exception 'TEST_FAILURE: future trip insert was accepted';
  exception when others then
    get stacked diagnostics v_message = message_text;
    if v_message not like '%90 دقيقة%' then raise; end if;
  end;
end $assert_future$;

-- Scheduled worker closes both open and full trips at the 90-minute boundary.
select private.bus_close_expired_trips();

do $assert_counts$
begin
  if (select count(*) from public.bus_bookings) <> 5 then
    raise exception 'TEST_FAILURE: booking history changed unexpectedly';
  end if;
  if (select count(*) from public.bus_waitlist) <> 1 then
    raise exception 'TEST_FAILURE: waitlist history changed unexpectedly';
  end if;
  if (select count(*) from public.bus_bookings where status='confirmed') <> 3
     or (select count(*) from public.bus_bookings where status='boarded') <> 1
     or (select count(*) from public.bus_bookings where status='cancelled') <> 1
     or (select count(*) from public.bus_waitlist where status='waiting') <> 1 then
    raise exception 'TEST_FAILURE: booking or waitlist lifecycle status changed during trip closure';
  end if;
  if (select count(*) from public.bus_trips where status='completed' and ended_at is not null and boarding_closed_at is not null) <> 2 then
    raise exception 'TEST_FAILURE: expected both 90-minute trips to auto-close';
  end if;
  if (select status from public.bus_trips where id='00000000-0000-0000-0000-000000000001') <> 'open' then
    raise exception 'TEST_FAILURE: trip below 90 minutes must remain open';
  end if;
  if (select status from public.bus_trips where id='00000000-0000-0000-0000-000000000003') <> 'open' then
    raise exception 'TEST_FAILURE: future trip must not be auto-closed';
  end if;
  if (select count(*) from public.maaref_notifications) <> 4 then
    raise exception 'TEST_FAILURE: expected driver, confirmed passenger, boarded passenger, and waiting-list notifications only';
  end if;
  if exists(select 1 from public.maaref_notifications where user_id='90000000-0000-0000-0000-000000000005') then
    raise exception 'TEST_FAILURE: cancelled passenger must not be notified';
  end if;
  if (select count(*) from public.maaref_notification_jobs) <> 8 then
    raise exception 'TEST_FAILURE: each notification must enqueue push and whatsapp jobs';
  end if;
  if exists(select 1 from public.maaref_notifications n
    where n.payload->>'trip_id'='00000000-0000-0000-0000-000000000002'
      and n.category <> 'delivery') then
    raise exception 'TEST_FAILURE: unexpected notification category';
  end if;
end $assert_counts$;

-- Re-running the closure function must not duplicate notifications.
select private.bus_close_expired_trips();
do $assert_idempotency$
begin
  if (select count(*) from public.maaref_notifications) <> 4
     or (select count(*) from public.maaref_notification_jobs) <> 8 then
    raise exception 'TEST_FAILURE: notification delivery records were duplicated';
  end if;
end $assert_idempotency$;

select 'PASS: 89-minute trip remains open; 90+ minute open/full trips close; stale booking/waitlist rejected; driver, active passengers and waitlist notified exactly once; cancelled passenger excluded; push/WhatsApp jobs queued; booking/payment history untouched' as result;
