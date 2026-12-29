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
  boarding_closed_at timestamptz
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

insert into public.bus_trips(id,opened_at) values
 ('00000000-0000-0000-0000-000000000001',now()),
 ('00000000-0000-0000-0000-000000000002',now()-interval '25 hours'),
 ('00000000-0000-0000-0000-000000000003',now()+interval '1 hour');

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
    if position('انتهت صلاحية' in v_message)=0 then raise; end if;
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
    if position('انتهت صلاحية' in v_message)=0 then raise; end if;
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
    if position('انتهت صلاحية' in v_message)=0 then raise; end if;
  end;
end $assert_future$;

do $assert_counts$
begin
  if (select count(*) from public.bus_bookings) <> 1 then
    raise exception 'TEST_FAILURE: expected only the current booking';
  end if;
  if (select count(*) from public.bus_waitlist) <> 0 then
    raise exception 'TEST_FAILURE: stale waitlist row was created';
  end if;
end $assert_counts$;

select 'PASS: current trip allowed; stale booking, stale waitlist and future trip rejected' as result;
