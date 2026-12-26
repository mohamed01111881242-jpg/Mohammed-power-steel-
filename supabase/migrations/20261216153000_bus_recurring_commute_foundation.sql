-- Maaref recurring employee transport: additive foundation only.
-- This migration is intentionally NOT applied to the connected production database.
-- Existing bus_trips / bus_bookings / dispatch RPCs remain untouched.
-- Writes will be exposed only through reviewed SECURITY DEFINER RPCs in a later migration.

create table if not exists public.bus_commute_lines (
  id uuid primary key default gen_random_uuid(),
  owner_user_id uuid not null references auth.users(id) on delete restrict,
  driver_id uuid not null references public.bus_driver_profiles(user_id) on delete restrict,
  line_name text not null check (char_length(btrim(line_name)) between 3 and 120),
  outbound_route_id uuid not null references public.bus_routes(id) on delete restrict,
  return_route_id uuid not null references public.bus_routes(id) on delete restrict,
  weekdays smallint[] not null check (
    cardinality(weekdays) between 1 and 7
    and weekdays <@ array[0,1,2,3,4,5,6]::smallint[]
  ),
  starts_on date not null,
  ends_on date,
  status text not null default 'pending'
    check (status in ('pending','active','paused','completed','cancelled')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (ends_on is null or ends_on >= starts_on),
  check (outbound_route_id <> return_route_id)
);

create table if not exists public.bus_commute_direction_schedules (
  id uuid primary key default gen_random_uuid(),
  commute_line_id uuid not null references public.bus_commute_lines(id) on delete cascade,
  direction text not null check (direction in ('outbound','return')),
  route_id uuid not null references public.bus_routes(id) on delete restrict,
  departure_time time not null,
  boarding_cutoff_minutes integer not null default 10
    check (boarding_cutoff_minutes between 0 and 180),
  booking_cutoff_minutes integer not null default 30
    check (booking_cutoff_minutes between 0 and 1440),
  is_enabled boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (commute_line_id, direction)
);

create table if not exists public.bus_commute_occurrences (
  id uuid primary key default gen_random_uuid(),
  direction_schedule_id uuid not null references public.bus_commute_direction_schedules(id) on delete restrict,
  commute_line_id uuid not null references public.bus_commute_lines(id) on delete restrict,
  service_date date not null,
  driver_id uuid not null references public.bus_driver_profiles(user_id) on delete restrict,
  route_id uuid not null references public.bus_routes(id) on delete restrict,
  departure_at timestamptz not null,
  status text not null default 'scheduled'
    check (status in ('scheduled','offered','confirmed','boarding','in_progress','completed','cancelled','driver_absent')),
  trip_id uuid unique references public.bus_trips(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (direction_schedule_id, service_date)
);

create table if not exists public.bus_commute_requests (
  id uuid primary key default gen_random_uuid(),
  requester_user_id uuid not null references auth.users(id) on delete restrict,
  organization_name text,
  request_name text not null check (char_length(btrim(request_name)) between 3 and 160),
  route_id uuid not null references public.bus_routes(id) on delete restrict,
  direction text not null check (direction in ('outbound','return')),
  pickup_stop_id uuid references public.bus_route_stops(id) on delete restrict,
  dropoff_stop_id uuid references public.bus_route_stops(id) on delete restrict,
  starts_on date not null,
  ends_on date not null,
  weekdays smallint[] not null check (
    cardinality(weekdays) between 1 and 7
    and weekdays <@ array[0,1,2,3,4,5,6]::smallint[]
  ),
  status text not null default 'submitted'
    check (status in ('draft','submitted','partially_allocated','allocated','cancelled','completed')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (ends_on >= starts_on),
  check (pickup_stop_id is null or dropoff_stop_id is null or pickup_stop_id <> dropoff_stop_id)
);

create table if not exists public.bus_commute_passengers (
  id uuid primary key default gen_random_uuid(),
  commute_request_id uuid not null references public.bus_commute_requests(id) on delete cascade,
  passenger_user_id uuid references auth.users(id) on delete set null,
  display_name text not null check (char_length(btrim(display_name)) between 2 and 120),
  created_at timestamptz not null default now(),
  unique (commute_request_id, passenger_user_id)
);

create table if not exists public.bus_commute_allocations (
  id uuid primary key default gen_random_uuid(),
  commute_request_id uuid not null references public.bus_commute_requests(id) on delete restrict,
  occurrence_id uuid not null references public.bus_commute_occurrences(id) on delete restrict,
  driver_id uuid not null references public.bus_driver_profiles(user_id) on delete restrict,
  status text not null default 'offered'
    check (status in ('offered','accepted','rejected','expired','cancelled','completed')),
  offered_at timestamptz not null default now(),
  expires_at timestamptz not null default (now() + interval '15 minutes'),
  responded_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (id, occurrence_id)
);

create table if not exists public.bus_commute_allocation_passengers (
  allocation_id uuid not null,
  occurrence_id uuid not null references public.bus_commute_occurrences(id) on delete restrict,
  passenger_id uuid not null references public.bus_commute_passengers(id) on delete restrict,
  created_at timestamptz not null default now(),
  primary key (allocation_id, passenger_id),
  unique (passenger_id, occurrence_id),
  foreign key (allocation_id, occurrence_id)
    references public.bus_commute_allocations(id, occurrence_id) on delete cascade
);

create index if not exists bus_commute_lines_driver_status_idx
  on public.bus_commute_lines (driver_id, status);
create index if not exists bus_commute_occurrences_date_status_idx
  on public.bus_commute_occurrences (service_date, status, route_id);
create index if not exists bus_commute_requests_owner_status_idx
  on public.bus_commute_requests (requester_user_id, status);
create index if not exists bus_commute_allocations_driver_status_idx
  on public.bus_commute_allocations (driver_id, status, expires_at);
create index if not exists bus_commute_allocations_occurrence_idx
  on public.bus_commute_allocations (occurrence_id, status);

alter table public.bus_commute_lines enable row level security;
alter table public.bus_commute_direction_schedules enable row level security;
alter table public.bus_commute_occurrences enable row level security;
alter table public.bus_commute_requests enable row level security;
alter table public.bus_commute_passengers enable row level security;
alter table public.bus_commute_allocations enable row level security;
alter table public.bus_commute_allocation_passengers enable row level security;

revoke all on public.bus_commute_lines, public.bus_commute_direction_schedules,
  public.bus_commute_occurrences, public.bus_commute_requests,
  public.bus_commute_passengers, public.bus_commute_allocations,
  public.bus_commute_allocation_passengers from anon, authenticated;

grant select on public.bus_commute_lines, public.bus_commute_direction_schedules,
  public.bus_commute_occurrences, public.bus_commute_requests,
  public.bus_commute_passengers, public.bus_commute_allocations,
  public.bus_commute_allocation_passengers to authenticated;

-- Read access only at this foundation stage. All writes are deferred to
-- atomic, authorization-checked RPCs; there are deliberately no client INSERT/UPDATE policies.
create policy bus_commute_lines_read_participant
  on public.bus_commute_lines for select to authenticated
  using (
    owner_user_id = (select auth.uid())
    or driver_id = (select auth.uid())
  );

create policy bus_commute_direction_schedules_read_participant
  on public.bus_commute_direction_schedules for select to authenticated
  using (
    exists (
      select 1 from public.bus_commute_lines l
      where l.id = commute_line_id
        and (l.owner_user_id = (select auth.uid()) or l.driver_id = (select auth.uid()))
    )
  );

create policy bus_commute_occurrences_read_participant
  on public.bus_commute_occurrences for select to authenticated
  using (
    driver_id = (select auth.uid())
    or exists (
      select 1
      from public.bus_commute_allocations a
      join public.bus_commute_requests r on r.id = a.commute_request_id
      where a.occurrence_id = public.bus_commute_occurrences.id
        and r.requester_user_id = (select auth.uid())
    )
  );

create policy bus_commute_requests_read_owner
  on public.bus_commute_requests for select to authenticated
  using (requester_user_id = (select auth.uid()));

create policy bus_commute_passengers_read_request_owner
  on public.bus_commute_passengers for select to authenticated
  using (
    exists (
      select 1 from public.bus_commute_requests r
      where r.id = commute_request_id
        and r.requester_user_id = (select auth.uid())
    )
  );

create policy bus_commute_allocations_read_participant
  on public.bus_commute_allocations for select to authenticated
  using (
    driver_id = (select auth.uid())
    or exists (
      select 1 from public.bus_commute_requests r
      where r.id = commute_request_id
        and r.requester_user_id = (select auth.uid())
    )
  );

create policy bus_commute_allocation_passengers_read_participant
  on public.bus_commute_allocation_passengers for select to authenticated
  using (
    exists (
      select 1
      from public.bus_commute_allocations a
      join public.bus_commute_requests r on r.id = a.commute_request_id
      where a.id = allocation_id
        and (a.driver_id = (select auth.uid()) or r.requester_user_id = (select auth.uid()))
    )
  );

comment on table public.bus_commute_lines is
  'Recurring employee transport line definition; separate from ad-hoc bus trips.';
comment on table public.bus_commute_occurrences is
  'One dated direction instance; may link to a normal bus_trip for existing GPS/operations.';
comment on table public.bus_commute_allocations is
  'Driver offer for a passenger subset on one dated occurrence; acceptance is implemented by atomic RPC.';
