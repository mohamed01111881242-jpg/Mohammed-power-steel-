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
  opened_at timestamptz not null,
  status text not null default 'open',
  boarding_closed_at timestamptz,
  ended_at timestamptz,
  updated_at timestamptz not null default now()
);
create table public.bus_bookings (
  id uuid primary key,
  trip_id uuid not null references public.bus_trips(id)
);
create table public.bus_waitlist (
  id uuid primary key,
  trip_id uuid not null references public.bus_trips(id)
);

\ir ../migrations/20261229180000_reject_stale_bus_trip_requests.sql

insert into public.bus_trips(id,opened_at,status) values
 ('00000000-0000-0000-0000-000000000001',now()-interval '89 minutes','open'),
 ('00000000-0000-0000-0000-000000000002',now()-interval '91 minutes','open'),
 ('00000000-0000-0000-0000-000000000003',now()+interval '1 hour','open'),
 ('00000000-0000-0000-0000-000000000004',now()-interval '95 minutes','full');

-- A current trip remains bookable.
insert into public.bus_bookings(id,trip_id)
values ('10000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000001');

-- A stale trip must be rejected for a new booking.
do $assert_booking$
declare v_message text;
begin
  begin
    insert into public.bus_bookings(id,trip_id)
    values ('10000000-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000002');
    raise exception 'TEST_FAILURE: stale booking insert was accepted';
  exception when others then
    get stacked diagnostics v_message = message_text;
    if position('انتهت مدة الرحلة' in v_message)=0 then raise; end if;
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
    if position('انتهت مدة الرحلة' in v_message)=0 then raise; end if;
  end;
end $assert_waitlist$;

-- Future-dated open rows are not bookable either.
do $assert_future$
declare v_message text;
begin
  begin
    insert into public.bus_bookings(id,trip_id)
    values ('10000000-0000-0000-0000-000000000003','00000000-0000-0000-0000-000000000003');
    raise exception 'TEST_FAILURE: future trip insert was accepted';
  exception when others then
    get stacked diagnostics v_message = message_text;
    if position('انتهت مدة الرحلة' in v_message)=0 then raise; end if;
  end;
end $assert_future$;

-- Scheduled worker closes both open and full trips at the 90-minute boundary.
select private.bus_close_expired_trips();

do $assert_counts$
begin
  if (select count(*) from public.bus_bookings) <> 1 then
    raise exception 'TEST_FAILURE: expected only the current booking';
  end if;
  if (select count(*) from public.bus_waitlist) <> 0 then
    raise exception 'TEST_FAILURE: stale waitlist row was created';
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
end $assert_counts$;

select 'PASS: 89-minute trip remains open; 90+ minute open/full trips auto-close; stale booking/waitlist and future trip rejected' as result;
