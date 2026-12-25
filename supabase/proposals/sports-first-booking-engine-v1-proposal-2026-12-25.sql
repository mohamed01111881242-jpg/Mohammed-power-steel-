-- PROPOSAL ONLY — DO NOT APPLY TO PRODUCTION.
-- Sports-first reusable booking engine. Requires isolated PostgreSQL validation.
-- Live reconnaissance: organizations.account_type CHECK does not include sports;
-- therefore booking provider classification is stored separately and does not alter
-- the existing organizations CHECK constraint.
--
-- Prerequisite: verify/install extensions.btree_gist in the isolated test database.
-- It is available on the current production server but is NOT installed there.
-- No production extension or schema changes are authorized by this proposal.

create extension if not exists btree_gist with schema extensions;

create table if not exists public.booking_providers (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null unique references public.organizations(id) on delete restrict,
  activity_code text not null check (activity_code in (
    'sports_venue','clinic','salon','hotel','event_hall','rental'
  )),
  timezone text not null default 'Africa/Cairo',
  status text not null default 'draft' check (status in ('draft','active','suspended')),
  cancellation_policy jsonb not null default '{"customer_cancel_cutoff_minutes":0}'::jsonb,
  constraint booking_providers_cancellation_policy_valid check (
    jsonb_typeof(cancellation_policy)='object'
    and cancellation_policy ? 'customer_cancel_cutoff_minutes'
    and jsonb_typeof(cancellation_policy->'customer_cancel_cutoff_minutes')='number'
    and case
      when (cancellation_policy->>'customer_cancel_cutoff_minutes') ~ '^(0|[1-9][0-9]{0,4})$'
      then (cancellation_policy->>'customer_cancel_cutoff_minutes')::integer between 0 and 10080
      else false
    end
  ),
  created_by uuid not null references auth.users(id) on delete restrict,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.booking_resources (
  id uuid primary key default gen_random_uuid(),
  provider_id uuid not null references public.booking_providers(id) on delete restrict,
  resource_name text not null check (char_length(btrim(resource_name)) between 2 and 120),
  resource_kind text not null check (resource_kind in (
    'sports_field','football_pitch','padel_court','tennis_court',
    'clinic_room','practitioner','salon_chair','hotel_room','event_space','rental_asset'
  )),
  capacity integer not null default 1 check (capacity between 1 and 500),
  slot_increment_minutes integer not null default 30 check (slot_increment_minutes = 30),
  buffer_minutes integer not null default 0 check (buffer_minutes between 0 and 120),
  metadata jsonb not null default '{}'::jsonb,
  is_active boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.booking_resource_hours (
  id uuid primary key default gen_random_uuid(),
  resource_id uuid not null references public.booking_resources(id) on delete cascade,
  weekday smallint not null check (weekday between 0 and 6),
  opens_at time not null,
  closes_at time not null,
  is_closed boolean not null default false,
  unique (resource_id,weekday),
  check (is_closed or opens_at < closes_at)
);

create table if not exists public.booking_resource_exceptions (
  id uuid primary key default gen_random_uuid(),
  resource_id uuid not null references public.booking_resources(id) on delete cascade,
  exception_date date not null,
  opens_at time,
  closes_at time,
  is_closed boolean not null default false,
  note text,
  unique (resource_id,exception_date),
  check (is_closed or (opens_at is not null and closes_at is not null and opens_at < closes_at))
);

create table if not exists public.booking_price_rules (
  id uuid primary key default gen_random_uuid(),
  resource_id uuid not null references public.booking_resources(id) on delete cascade,
  weekday smallint check (weekday between 0 and 6),
  starts_at time not null,
  ends_at time not null,
  hourly_rate numeric(12,2) not null check (hourly_rate >= 0),
  min_duration_minutes integer not null default 30 check (min_duration_minutes between 30 and 180 and mod(min_duration_minutes,30)=0),
  max_duration_minutes integer not null default 180 check (max_duration_minutes between min_duration_minutes and 180 and mod(max_duration_minutes,30)=0),
  priority integer not null default 0,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  check (starts_at < ends_at),
  constraint booking_price_rules_no_same_priority_overlap
    exclude using gist (
      resource_id with =,
      (coalesce(weekday,-1)) with =,
      int4range(extract(epoch from starts_at)::integer,extract(epoch from ends_at)::integer,'[)') with &&,
      priority with =
    ) where (is_active)
);

create table if not exists public.booking_reservations (
  id uuid primary key default gen_random_uuid(),
  resource_id uuid not null references public.booking_resources(id) on delete restrict,
  customer_id uuid not null references auth.users(id) on delete restrict,
  starts_at timestamptz not null,
  ends_at timestamptz not null,
  during tstzrange generated always as (tstzrange(starts_at,ends_at,'[)')) stored,
  blocked_starts_at timestamptz not null,
  blocked_ends_at timestamptz not null,
  blocked_during tstzrange generated always as (tstzrange(blocked_starts_at,blocked_ends_at,'[)')) stored,
  status text not null default 'pending' check (status in (
    'pending','confirmed','rejected','cancelled','expired'
  )),
  price_amount numeric(12,2) not null check (price_amount >= 0),
  currency text not null default 'EGP' check (currency='EGP'),
  policy_snapshot jsonb not null default '{}'::jsonb,
  idempotency_key uuid not null,
  idempotency_payload jsonb not null,
  hold_expires_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (ends_at > starts_at),
  check (blocked_starts_at <= starts_at and blocked_ends_at >= ends_at),
  check (ends_at - starts_at <= interval '24 hours'),
  unique (customer_id,idempotency_key),
  constraint booking_reservations_no_overlap
    exclude using gist (resource_id with =, blocked_during with &&)
    where (status in ('pending','confirmed'))
);

create table if not exists public.booking_reservation_events (
  id bigint generated always as identity primary key,
  reservation_id uuid not null references public.booking_reservations(id) on delete restrict,
  actor_user_id uuid references auth.users(id) on delete set null,
  event_type text not null check (event_type in (
    'created','confirmed','rejected','cancelled','expired'
  )),
  reason text,
  created_at timestamptz not null default now()
);

create index if not exists booking_resources_provider_active_idx
  on public.booking_resources(provider_id,is_active);
create index if not exists booking_price_rules_resource_active_idx
  on public.booking_price_rules(resource_id,is_active,weekday,priority desc);
create index if not exists booking_reservations_customer_created_idx
  on public.booking_reservations(customer_id,created_at desc);
create index if not exists booking_reservations_resource_start_idx
  on public.booking_reservations(resource_id,starts_at)
  where status in ('pending','confirmed');
create index if not exists booking_reservations_expired_holds_idx
  on public.booking_reservations(hold_expires_at,id)
  where status='pending' and hold_expires_at is not null;
create index if not exists booking_reservation_events_reservation_idx
  on public.booking_reservation_events(reservation_id,created_at);

alter table public.booking_providers enable row level security;
alter table public.booking_resources enable row level security;
alter table public.booking_resource_hours enable row level security;
alter table public.booking_resource_exceptions enable row level security;
alter table public.booking_price_rules enable row level security;
alter table public.booking_reservations enable row level security;
alter table public.booking_reservation_events enable row level security;

drop policy if exists booking_providers_public_read on public.booking_providers;
create policy booking_providers_public_read on public.booking_providers
for select to anon,authenticated
using (status='active' and exists (
  select 1 from public.organizations o
  where o.id=organization_id and o.is_listed and o.is_verified
));

drop policy if exists booking_resources_public_read on public.booking_resources;
create policy booking_resources_public_read on public.booking_resources
for select to anon,authenticated
using (is_active and exists (
  select 1 from public.booking_providers p
  join public.organizations o on o.id=p.organization_id
  where p.id=provider_id and p.status='active' and o.is_listed and o.is_verified
));

drop policy if exists booking_hours_public_read on public.booking_resource_hours;
create policy booking_hours_public_read on public.booking_resource_hours
for select to anon,authenticated
using (exists (
  select 1 from public.booking_resources r
  join public.booking_providers p on p.id=r.provider_id
  join public.organizations o on o.id=p.organization_id
  where r.id=resource_id and r.is_active and p.status='active' and o.is_listed and o.is_verified
));

drop policy if exists booking_exceptions_public_read on public.booking_resource_exceptions;
create policy booking_exceptions_public_read on public.booking_resource_exceptions
for select to anon,authenticated
using (exists (
  select 1 from public.booking_resources r
  join public.booking_providers p on p.id=r.provider_id
  join public.organizations o on o.id=p.organization_id
  where r.id=resource_id and r.is_active and p.status='active' and o.is_listed and o.is_verified
));

drop policy if exists booking_prices_public_read on public.booking_price_rules;
create policy booking_prices_public_read on public.booking_price_rules
for select to anon,authenticated
using (is_active and exists (
  select 1 from public.booking_resources r
  join public.booking_providers p on p.id=r.provider_id
  join public.organizations o on o.id=p.organization_id
  where r.id=resource_id and r.is_active and p.status='active' and o.is_listed and o.is_verified
));

drop policy if exists booking_reservations_scoped_read on public.booking_reservations;
create policy booking_reservations_scoped_read on public.booking_reservations
for select to authenticated
using (
  customer_id=(select auth.uid())
  or exists (
    select 1 from public.booking_resources r
    join public.booking_providers p on p.id=r.provider_id
    where r.id=resource_id
      and private.has_org_role(p.organization_id,array['owner','admin','manager','staff'])
  )
);

drop policy if exists booking_events_scoped_read on public.booking_reservation_events;
create policy booking_events_scoped_read on public.booking_reservation_events
for select to authenticated
using (exists (
  select 1 from public.booking_reservations b
  where b.id=reservation_id
    and (
      b.customer_id=(select auth.uid())
      or exists (
        select 1 from public.booking_resources r
        join public.booking_providers p on p.id=r.provider_id
        where r.id=b.resource_id
          and private.has_org_role(p.organization_id,array['owner','admin','manager','staff'])
      )
    )
));

revoke insert,update,delete on public.booking_providers,public.booking_resources,
  public.booking_resource_hours,public.booking_resource_exceptions,
  public.booking_price_rules,public.booking_reservations,public.booking_reservation_events
from anon,authenticated;
grant select on public.booking_providers,public.booking_resources,
  public.booking_resource_hours,public.booking_resource_exceptions,
  public.booking_price_rules to anon,authenticated;
grant select on public.booking_reservations,public.booking_reservation_events to authenticated;

create or replace function public.booking_create_reservation(
  p_resource_id uuid,
  p_starts_at timestamptz,
  p_ends_at timestamptz,
  p_idempotency_key uuid
) returns jsonb
language plpgsql
security definer
set search_path=''
as $function$
declare
  v_uid uuid := (select auth.uid());
  v_resource public.booking_resources;
  v_provider public.booking_providers;
  v_existing public.booking_reservations;
  v_payload jsonb;
  v_local_start timestamp;
  v_local_end timestamp;
  v_weekday smallint;
  v_open time;
  v_close time;
  v_closed boolean := false;
  v_exception public.booking_resource_exceptions;
  v_rate numeric(12,2);
  v_min_duration integer;
  v_max_duration integer;
  v_minutes integer;
  v_buffer_minutes integer;
  v_amount numeric(12,2);
  v_reservation public.booking_reservations;
begin
  if v_uid is null then
    raise exception 'Sign in is required' using errcode='42501';
  end if;
  if p_resource_id is null or p_starts_at is null or p_ends_at is null or p_idempotency_key is null then
    raise exception 'Resource, interval, and idempotency key are required';
  end if;
  if p_ends_at <= p_starts_at or p_starts_at <= now() then
    raise exception 'Choose a future, valid reservation interval';
  end if;

  v_minutes := (extract(epoch from (p_ends_at-p_starts_at))/60)::integer;
  if p_ends_at-p_starts_at <> make_interval(mins=>v_minutes)
     or v_minutes not between 30 and 180 or mod(v_minutes,30)<>0 then
    raise exception 'Reservation duration must be 30 to 180 minutes in 30-minute increments';
  end if;

  perform pg_advisory_xact_lock(hashtextextended(v_uid::text||':'||p_idempotency_key::text,0));
  v_payload := jsonb_build_object(
    'resource_id',p_resource_id,'starts_at',p_starts_at,'ends_at',p_ends_at
  );

  select * into v_existing
  from public.booking_reservations
  where customer_id=v_uid and idempotency_key=p_idempotency_key;

  if found then
    if v_existing.idempotency_payload is distinct from v_payload then
      raise exception 'Idempotency key was already used with a different payload';
    end if;
    return jsonb_build_object(
      'reservation_id',v_existing.id,'status',v_existing.status,'replayed',true
    );
  end if;

  select r.* into v_resource
  from public.booking_resources r
  join public.booking_providers p on p.id=r.provider_id
  join public.organizations o on o.id=p.organization_id
  where r.id=p_resource_id and r.is_active and p.status='active'
    and o.is_listed and o.is_verified
  for update of r;

  if v_resource.id is null then
    raise exception 'This booking resource is not available';
  end if;

  select p.* into v_provider
  from public.booking_providers p
  where p.id=v_resource.provider_id and p.status='active';
  if v_provider.id is null then raise exception 'Booking provider is not active'; end if;
  v_buffer_minutes := v_resource.buffer_minutes;

  if not exists(select 1 from pg_catalog.pg_timezone_names where name=v_provider.timezone) then
    raise exception 'Venue timezone is invalid';
  end if;
  v_local_start := p_starts_at at time zone v_provider.timezone;
  v_local_end := p_ends_at at time zone v_provider.timezone;
  if v_local_start::date<>v_local_end::date then
    raise exception 'Overnight reservations are not enabled in this pilot';
  end if;
  -- Exclude local dates with an offset transition to avoid ambiguous/nonexistent wall times.
  if ((v_local_start::date::timestamp at time zone v_provider.timezone)
        - (v_local_start::date::timestamp at time zone 'UTC'))
     <> (((v_local_start::date+1)::timestamp at time zone v_provider.timezone)
        - ((v_local_start::date+1)::timestamp at time zone 'UTC')) then
    raise exception 'Bookings are unavailable on timezone transition dates';
  end if;
  v_weekday := extract(dow from v_local_start)::smallint;

  select h.opens_at,h.closes_at,h.is_closed
  into v_open,v_close,v_closed
  from public.booking_resource_hours h
  where h.resource_id=p_resource_id and h.weekday=v_weekday;

  if not found then
    raise exception 'The resource has no published schedule for this day';
  end if;

  select * into v_exception
  from public.booking_resource_exceptions e
  where e.resource_id=p_resource_id and e.exception_date=v_local_start::date;

  if found then
    v_closed := v_exception.is_closed;
    v_open := v_exception.opens_at;
    v_close := v_exception.closes_at;
  end if;

  if v_closed or v_open is null or v_close is null
     or v_local_start::time<v_open or v_local_end::time>v_close then
    raise exception 'The requested time is outside the resource operating hours';
  end if;

  select pr.hourly_rate,pr.min_duration_minutes,pr.max_duration_minutes
  into v_rate,v_min_duration,v_max_duration
  from public.booking_price_rules pr
  where pr.resource_id=p_resource_id and pr.is_active
    and (pr.weekday is null or pr.weekday=v_weekday)
    and pr.starts_at<=v_local_start::time and pr.ends_at>=v_local_end::time
    and v_minutes between pr.min_duration_minutes and pr.max_duration_minutes
  order by (pr.weekday is not null) desc,pr.priority desc,pr.created_at,pr.id
  limit 1;

  if v_rate is null then
    raise exception 'No active price rule covers the selected time and duration';
  end if;

  with expired as (
    update public.booking_reservations
    set status='expired',hold_expires_at=null,updated_at=now()
    where resource_id=p_resource_id and status='pending'
      and hold_expires_at<=now()
    returning id
  )
  insert into public.booking_reservation_events(reservation_id,actor_user_id,event_type,reason)
  select id,null,'expired','pending_hold_timeout' from expired;

  v_amount := round(v_rate*(v_minutes::numeric/60),2);

  insert into public.booking_reservations(
    resource_id,customer_id,starts_at,ends_at,blocked_starts_at,blocked_ends_at,status,price_amount,
    policy_snapshot,idempotency_key,idempotency_payload,hold_expires_at
  ) values (
    p_resource_id,v_uid,p_starts_at,p_ends_at,
    p_starts_at-make_interval(mins=>v_buffer_minutes),
    p_ends_at+make_interval(mins=>v_buffer_minutes),
    'pending',v_amount,v_provider.cancellation_policy,p_idempotency_key,v_payload,now()+interval '10 minutes'
  ) returning * into v_reservation;

  insert into public.booking_reservation_events(reservation_id,actor_user_id,event_type)
  values(v_reservation.id,v_uid,'created');

  return jsonb_build_object(
    'reservation_id',v_reservation.id,'status',v_reservation.status,
    'price_amount',v_reservation.price_amount,'currency',v_reservation.currency,
    'hold_expires_at',v_reservation.hold_expires_at,'replayed',false
  );
exception
  when exclusion_violation then
    raise exception 'The selected time was just reserved by someone else; refresh availability';
end;
$function$;

create or replace function public.booking_owner_decide(
  p_reservation_id uuid,
  p_decision text,
  p_reason text default null
) returns jsonb
language plpgsql
security definer
set search_path=''
as $function$
declare
  v_uid uuid := (select auth.uid());
  v_booking public.booking_reservations;
  v_org_id uuid;
  v_next_status text;
begin
  if v_uid is null then raise exception 'Sign in is required' using errcode='42501'; end if;
  if p_decision is null or p_decision not in ('confirm','reject') then raise exception 'Invalid booking decision'; end if;

  select b.* into v_booking
  from public.booking_reservations b
  join public.booking_resources r on r.id=b.resource_id
  join public.booking_providers p on p.id=r.provider_id
  where b.id=p_reservation_id
  for update of b;

  if not found then raise exception 'Reservation not found'; end if;

  select p.organization_id into v_org_id
  from public.booking_resources r
  join public.booking_providers p on p.id=r.provider_id
  where r.id=v_booking.resource_id;

  if not private.has_org_role(v_org_id,array['owner','admin','manager','staff']) then
    raise exception 'Venue staff access required' using errcode='42501';
  end if;
  if v_booking.status<>'pending' or v_booking.hold_expires_at is null or v_booking.hold_expires_at<=now() then
    raise exception 'Reservation is no longer awaiting confirmation';
  end if;

  v_next_status := case when p_decision='confirm' then 'confirmed' else 'rejected' end;
  update public.booking_reservations
  set status=v_next_status,hold_expires_at=null,updated_at=now()
  where id=p_reservation_id;

  insert into public.booking_reservation_events(reservation_id,actor_user_id,event_type,reason)
  values(p_reservation_id,v_uid,v_next_status,p_reason);

  return jsonb_build_object('reservation_id',p_reservation_id,'status',v_next_status);
end;
$function$;

create or replace function public.booking_customer_cancel(p_reservation_id uuid)
returns jsonb
language plpgsql
security definer
set search_path=''
as $function$
declare
  v_uid uuid := (select auth.uid());
  v_booking public.booking_reservations;
  v_cancel_cutoff_minutes integer;
begin
  if v_uid is null then
    raise exception 'Sign in is required' using errcode='42501';
  end if;

  select * into v_booking
  from public.booking_reservations
  where id=p_reservation_id and customer_id=v_uid
  for update;

  if not found then
    raise exception 'Reservation not found' using errcode='42501';
  end if;
  if v_booking.status not in ('pending','confirmed') then
    raise exception 'This reservation can no longer be cancelled';
  end if;

  -- The immutable policy snapshot shown at booking time controls cancellation.
  -- Missing or malformed policy data fails closed instead of silently allowing cancellation.
  if jsonb_typeof(v_booking.policy_snapshot)<>'object'
     or not (v_booking.policy_snapshot ? 'customer_cancel_cutoff_minutes')
     or jsonb_typeof(v_booking.policy_snapshot->'customer_cancel_cutoff_minutes')<>'number'
     or (v_booking.policy_snapshot->>'customer_cancel_cutoff_minutes') !~ '^(0|[1-9][0-9]{0,4})$' then
    raise exception 'The saved cancellation policy is invalid; contact the venue';
  end if;

  v_cancel_cutoff_minutes :=
    (v_booking.policy_snapshot->>'customer_cancel_cutoff_minutes')::integer;

  if v_cancel_cutoff_minutes not between 0 and 10080 then
    raise exception 'The saved cancellation policy is invalid; contact the venue';
  end if;

  if v_booking.starts_at-make_interval(mins=>v_cancel_cutoff_minutes)<=now() then
    raise exception 'The cancellation deadline has passed under the venue policy';
  end if;

  update public.booking_reservations
  set status='cancelled',hold_expires_at=null,updated_at=now()
  where id=p_reservation_id;

  insert into public.booking_reservation_events(reservation_id,actor_user_id,event_type)
  values(p_reservation_id,v_uid,'cancelled');

  return jsonb_build_object(
    'reservation_id',p_reservation_id,
    'status','cancelled',
    'cancellation_cutoff_minutes',v_cancel_cutoff_minutes
  );
end;
$function$;

revoke all on function public.booking_create_reservation(uuid,timestamptz,timestamptz,uuid) from public,anon;
revoke all on function public.booking_owner_decide(uuid,text,text) from public,anon;
revoke all on function public.booking_customer_cancel(uuid) from public,anon;
grant execute on function public.booking_create_reservation(uuid,timestamptz,timestamptz,uuid) to authenticated;
grant execute on function public.booking_owner_decide(uuid,text,text) to authenticated;
grant execute on function public.booking_customer_cancel(uuid) to authenticated;

comment on table public.booking_providers is
  'Shared booking engine provider registration; sports pilot first, other verticals later.';
comment on table public.booking_reservations is
  'Server-priced reservations; overlapping pending/confirmed intervals are rejected by a database exclusion constraint.';

    and (cancellation_policy->>'customer_cancel_cutoff_minutes')::integer between 0 and 10080
  ),
  created_by uuid not null references auth.users(id) on delete restrict,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.booking_resources (
  id uuid primary key default gen_random_uuid(),
  provider_id uuid not null references public.booking_providers(id) on delete restrict,
  resource_name text not null check (char_length(btrim(resource_name)) between 2 and 120),
  resource_kind text not null check (resource_kind in (
    'sports_field','football_pitch','padel_court','tennis_court',
    'clinic_room','practitioner','salon_chair','hotel_room','event_space','rental_asset'
  )),
  capacity integer not null default 1 check (capacity between 1 and 500),
  slot_increment_minutes integer not null default 30 check (slot_increment_minutes = 30),
  buffer_minutes integer not null default 0 check (buffer_minutes between 0 and 120),
  metadata jsonb not null default '{}'::jsonb,
  is_active boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.booking_resource_hours (
  id uuid primary key default gen_random_uuid(),
  resource_id uuid not null references public.booking_resources(id) on delete cascade,
  weekday smallint not null check (weekday between 0 and 6),
  opens_at time not null,
  closes_at time not null,
  is_closed boolean not null default false,
  unique (resource_id,weekday),
  check (is_closed or opens_at < closes_at)
);

create table if not exists public.booking_resource_exceptions (
  id uuid primary key default gen_random_uuid(),
  resource_id uuid not null references public.booking_resources(id) on delete cascade,
  exception_date date not null,
  opens_at time,
  closes_at time,
  is_closed boolean not null default false,
  note text,
  unique (resource_id,exception_date),
  check (is_closed or (opens_at is not null and closes_at is not null and opens_at < closes_at))
);

create table if not exists public.booking_price_rules (
  id uuid primary key default gen_random_uuid(),
  resource_id uuid not null references public.booking_resources(id) on delete cascade,
  weekday smallint check (weekday between 0 and 6),
  starts_at time not null,
  ends_at time not null,
  hourly_rate numeric(12,2) not null check (hourly_rate >= 0),
  min_duration_minutes integer not null default 30 check (min_duration_minutes between 15 and 1440),
  max_duration_minutes integer not null default 180 check (max_duration_minutes between min_duration_minutes and 1440),
  priority integer not null default 0,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  check (starts_at < ends_at)
);

create table if not exists public.booking_reservations (
  id uuid primary key default gen_random_uuid(),
  resource_id uuid not null references public.booking_resources(id) on delete restrict,
  customer_id uuid not null references auth.users(id) on delete restrict,
  starts_at timestamptz not null,
  ends_at timestamptz not null,
  during tstzrange generated always as (tstzrange(starts_at,ends_at,'[)')) stored,
  blocked_starts_at timestamptz not null,
  blocked_ends_at timestamptz not null,
  blocked_during tstzrange generated always as (tstzrange(blocked_starts_at,blocked_ends_at,'[)')) stored,
  status text not null default 'pending' check (status in (
    'pending','confirmed','rejected','cancelled','expired'
  )),
  price_amount numeric(12,2) not null check (price_amount >= 0),
  currency text not null default 'EGP' check (currency='EGP'),
  policy_snapshot jsonb not null default '{}'::jsonb,
  idempotency_key uuid not null,
  idempotency_payload jsonb not null,
  hold_expires_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (ends_at > starts_at),
  check (blocked_starts_at <= starts_at and blocked_ends_at >= ends_at),
  check (ends_at - starts_at <= interval '24 hours'),
  unique (customer_id,idempotency_key),
  constraint booking_reservations_no_overlap
    exclude using gist (resource_id with =, blocked_during with &&)
    where (status in ('pending','confirmed'))
);

create table if not exists public.booking_reservation_events (
  id bigint generated always as identity primary key,
  reservation_id uuid not null references public.booking_reservations(id) on delete restrict,
  actor_user_id uuid references auth.users(id) on delete set null,
  event_type text not null check (event_type in (
    'created','confirmed','rejected','cancelled','expired'
  )),
  reason text,
  created_at timestamptz not null default now()
);

create index if not exists booking_resources_provider_active_idx
  on public.booking_resources(provider_id,is_active);
create index if not exists booking_price_rules_resource_active_idx
  on public.booking_price_rules(resource_id,is_active,weekday,priority desc);
create index if not exists booking_reservations_customer_created_idx
  on public.booking_reservations(customer_id,created_at desc);
create index if not exists booking_reservations_resource_start_idx
  on public.booking_reservations(resource_id,starts_at)
  where status in ('pending','confirmed');
create index if not exists booking_reservation_events_reservation_idx
  on public.booking_reservation_events(reservation_id,created_at);

alter table public.booking_providers enable row level security;
alter table public.booking_resources enable row level security;
alter table public.booking_resource_hours enable row level security;
alter table public.booking_resource_exceptions enable row level security;
alter table public.booking_price_rules enable row level security;
alter table public.booking_reservations enable row level security;
alter table public.booking_reservation_events enable row level security;

drop policy if exists booking_providers_public_read on public.booking_providers;
create policy booking_providers_public_read on public.booking_providers
for select to anon,authenticated
using (status='active' and exists (
  select 1 from public.organizations o
  where o.id=organization_id and o.is_listed and o.is_verified
));

drop policy if exists booking_resources_public_read on public.booking_resources;
create policy booking_resources_public_read on public.booking_resources
for select to anon,authenticated
using (is_active and exists (
  select 1 from public.booking_providers p
  join public.organizations o on o.id=p.organization_id
  where p.id=provider_id and p.status='active' and o.is_listed and o.is_verified
));

drop policy if exists booking_hours_public_read on public.booking_resource_hours;
create policy booking_hours_public_read on public.booking_resource_hours
for select to anon,authenticated
using (exists (
  select 1 from public.booking_resources r
  join public.booking_providers p on p.id=r.provider_id
  join public.organizations o on o.id=p.organization_id
  where r.id=resource_id and r.is_active and p.status='active' and o.is_listed and o.is_verified
));

drop policy if exists booking_exceptions_public_read on public.booking_resource_exceptions;
create policy booking_exceptions_public_read on public.booking_resource_exceptions
for select to anon,authenticated
using (exists (
  select 1 from public.booking_resources r
  join public.booking_providers p on p.id=r.provider_id
  join public.organizations o on o.id=p.organization_id
  where r.id=resource_id and r.is_active and p.status='active' and o.is_listed and o.is_verified
));

drop policy if exists booking_prices_public_read on public.booking_price_rules;
create policy booking_prices_public_read on public.booking_price_rules
for select to anon,authenticated
using (is_active and exists (
  select 1 from public.booking_resources r
  join public.booking_providers p on p.id=r.provider_id
  join public.organizations o on o.id=p.organization_id
  where r.id=resource_id and r.is_active and p.status='active' and o.is_listed and o.is_verified
));

drop policy if exists booking_reservations_scoped_read on public.booking_reservations;
create policy booking_reservations_scoped_read on public.booking_reservations
for select to authenticated
using (
  customer_id=(select auth.uid())
  or exists (
    select 1 from public.booking_resources r
    join public.booking_providers p on p.id=r.provider_id
    where r.id=resource_id
      and private.has_org_role(p.organization_id,array['owner','admin','manager','staff'])
  )
);

drop policy if exists booking_events_scoped_read on public.booking_reservation_events;
create policy booking_events_scoped_read on public.booking_reservation_events
for select to authenticated
using (exists (
  select 1 from public.booking_reservations b
  where b.id=reservation_id
    and (
      b.customer_id=(select auth.uid())
      or exists (
        select 1 from public.booking_resources r
        join public.booking_providers p on p.id=r.provider_id
        where r.id=b.resource_id
          and private.has_org_role(p.organization_id,array['owner','admin','manager','staff'])
      )
    )
));

revoke insert,update,delete on public.booking_providers,public.booking_resources,
  public.booking_resource_hours,public.booking_resource_exceptions,
  public.booking_price_rules,public.booking_reservations,public.booking_reservation_events
from anon,authenticated;
grant select on public.booking_providers,public.booking_resources,
  public.booking_resource_hours,public.booking_resource_exceptions,
  public.booking_price_rules to anon,authenticated;
grant select on public.booking_reservations,public.booking_reservation_events to authenticated;

create or replace function public.booking_create_reservation(
  p_resource_id uuid,
  p_starts_at timestamptz,
  p_ends_at timestamptz,
  p_idempotency_key uuid
) returns jsonb
language plpgsql
security definer
set search_path=''
as $function$
declare
  v_uid uuid := (select auth.uid());
  v_resource public.booking_resources;
  v_provider public.booking_providers;
  v_existing public.booking_reservations;
  v_payload jsonb;
  v_local_start timestamp;
  v_local_end timestamp;
  v_weekday smallint;
  v_open time;
  v_close time;
  v_closed boolean := false;
  v_exception public.booking_resource_exceptions;
  v_rate numeric(12,2);
  v_min_duration integer;
  v_max_duration integer;
  v_minutes integer;
  v_buffer_minutes integer;
  v_amount numeric(12,2);
  v_reservation public.booking_reservations;
begin
  if v_uid is null then
    raise exception 'Sign in is required' using errcode='42501';
  end if;
  if p_resource_id is null or p_starts_at is null or p_ends_at is null or p_idempotency_key is null then
    raise exception 'Resource, interval, and idempotency key are required';
  end if;
  if p_ends_at <= p_starts_at or p_starts_at <= now() then
    raise exception 'Choose a future, valid reservation interval';
  end if;

  v_minutes := (extract(epoch from (p_ends_at-p_starts_at))/60)::integer;
  if p_ends_at-p_starts_at <> make_interval(mins=>v_minutes)
     or v_minutes not between 30 and 180 or mod(v_minutes,30)<>0 then
    raise exception 'Reservation duration must be 30 to 180 minutes in 30-minute increments';
  end if;

  perform pg_advisory_xact_lock(hashtextextended(v_uid::text||':'||p_idempotency_key::text,0));
  v_payload := jsonb_build_object(
    'resource_id',p_resource_id,'starts_at',p_starts_at,'ends_at',p_ends_at
  );

  select * into v_existing
  from public.booking_reservations
  where customer_id=v_uid and idempotency_key=p_idempotency_key;

  if found then
    if v_existing.idempotency_payload is distinct from v_payload then
      raise exception 'Idempotency key was already used with a different payload';
    end if;
    return jsonb_build_object(
      'reservation_id',v_existing.id,'status',v_existing.status,'replayed',true
    );
  end if;

  select r.* into v_resource
  from public.booking_resources r
  join public.booking_providers p on p.id=r.provider_id
  join public.organizations o on o.id=p.organization_id
  where r.id=p_resource_id and r.is_active and p.status='active'
    and o.is_listed and o.is_verified
  for update of r;

  if v_resource.id is null then
    raise exception 'This booking resource is not available';
  end if;

  select p.* into v_provider
  from public.booking_providers p
  where p.id=v_resource.provider_id and p.status='active';
  if v_provider.id is null then raise exception 'Booking provider is not active'; end if;
  v_buffer_minutes := v_resource.buffer_minutes;

  v_local_start := p_starts_at at time zone v_provider.timezone;
  v_local_end := p_ends_at at time zone v_provider.timezone;
  if v_local_start::date<>v_local_end::date then
    raise exception 'Overnight reservations are not enabled in this pilot';
  end if;
  v_weekday := extract(dow from v_local_start)::smallint;

  select h.opens_at,h.closes_at,h.is_closed
  into v_open,v_close,v_closed
  from public.booking_resource_hours h
  where h.resource_id=p_resource_id and h.weekday=v_weekday;

  if not found then
    raise exception 'The resource has no published schedule for this day';
  end if;

  select * into v_exception
  from public.booking_resource_exceptions e
  where e.resource_id=p_resource_id and e.exception_date=v_local_start::date;

  if found then
    v_closed := v_exception.is_closed;
    v_open := v_exception.opens_at;
    v_close := v_exception.closes_at;
  end if;

  if v_closed or v_open is null or v_close is null
     or v_local_start::time<v_open or v_local_end::time>v_close then
    raise exception 'The requested time is outside the resource operating hours';
  end if;

  select pr.hourly_rate,pr.min_duration_minutes,pr.max_duration_minutes
  into v_rate,v_min_duration,v_max_duration
  from public.booking_price_rules pr
  where pr.resource_id=p_resource_id and pr.is_active
    and (pr.weekday is null or pr.weekday=v_weekday)
    and pr.starts_at<=v_local_start::time and pr.ends_at>=v_local_end::time
    and v_minutes between pr.min_duration_minutes and pr.max_duration_minutes
  order by (pr.weekday is not null) desc,pr.priority desc,pr.created_at
  limit 1;

  if v_rate is null then
    raise exception 'No active price rule covers the selected time and duration';
  end if;

  update public.booking_reservations
  set status='expired',updated_at=now()
  where resource_id=p_resource_id and status='pending'
    and hold_expires_at<=now();

  v_amount := round(v_rate*(v_minutes::numeric/60),2);

  insert into public.booking_reservations(
    resource_id,customer_id,starts_at,ends_at,blocked_starts_at,blocked_ends_at,status,price_amount,
    policy_snapshot,idempotency_key,idempotency_payload,hold_expires_at
  ) values (
    p_resource_id,v_uid,p_starts_at,p_ends_at,
    p_starts_at-make_interval(mins=>v_buffer_minutes),
    p_ends_at+make_interval(mins=>v_buffer_minutes),
    'pending',v_amount,v_provider.cancellation_policy,p_idempotency_key,v_payload,now()+interval '10 minutes'
  ) returning * into v_reservation;

  insert into public.booking_reservation_events(reservation_id,actor_user_id,event_type)
  values(v_reservation.id,v_uid,'created');

  return jsonb_build_object(
    'reservation_id',v_reservation.id,'status',v_reservation.status,
    'price_amount',v_reservation.price_amount,'currency',v_reservation.currency,
    'hold_expires_at',v_reservation.hold_expires_at,'replayed',false
  );
exception
  when exclusion_violation then
    raise exception 'The selected time was just reserved by someone else; refresh availability';
end;
$function$;

create or replace function public.booking_owner_decide(
  p_reservation_id uuid,
  p_decision text,
  p_reason text default null
) returns jsonb
language plpgsql
security definer
set search_path=''
as $function$
declare
  v_uid uuid := (select auth.uid());
  v_booking public.booking_reservations;
  v_org_id uuid;
  v_next_status text;
begin
  if v_uid is null then raise exception 'Sign in is required' using errcode='42501'; end if;
  if p_decision is null or p_decision not in ('confirm','reject') then raise exception 'Invalid booking decision'; end if;

  select b.* into v_booking
  from public.booking_reservations b
  join public.booking_resources r on r.id=b.resource_id
  join public.booking_providers p on p.id=r.provider_id
  where b.id=p_reservation_id
  for update of b;

  if not found then raise exception 'Reservation not found'; end if;

  select p.organization_id into v_org_id
  from public.booking_resources r
  join public.booking_providers p on p.id=r.provider_id
  where r.id=v_booking.resource_id;

  if not private.has_org_role(v_org_id,array['owner','admin','manager','staff']) then
    raise exception 'Venue staff access required' using errcode='42501';
  end if;
  if v_booking.status<>'pending' or v_booking.hold_expires_at is null or v_booking.hold_expires_at<=now() then
    raise exception 'Reservation is no longer awaiting confirmation';
  end if;

  v_next_status := case when p_decision='confirm' then 'confirmed' else 'rejected' end;
  update public.booking_reservations
  set status=v_next_status,hold_expires_at=null,updated_at=now()
  where id=p_reservation_id;

  insert into public.booking_reservation_events(reservation_id,actor_user_id,event_type,reason)
  values(p_reservation_id,v_uid,v_next_status,p_reason);

  return jsonb_build_object('reservation_id',p_reservation_id,'status',v_next_status);
end;
$function$;

create or replace function public.booking_customer_cancel(p_reservation_id uuid)
returns jsonb
language plpgsql
security definer
set search_path=''
as $function$
declare
  v_uid uuid := (select auth.uid());
  v_booking public.booking_reservations;
begin
  if v_uid is null then raise exception 'Sign in is required' using errcode='42501'; end if;

  select * into v_booking
  from public.booking_reservations
  where id=p_reservation_id and customer_id=v_uid
  for update;

  if not found then raise exception 'Reservation not found' using errcode='42501'; end if;
  if v_booking.status not in ('pending','confirmed') or v_booking.starts_at<=now() then
    raise exception 'This reservation can no longer be cancelled';
  end if;

  update public.booking_reservations
  set status='cancelled',hold_expires_at=null,updated_at=now()
  where id=p_reservation_id;

  insert into public.booking_reservation_events(reservation_id,actor_user_id,event_type)
  values(p_reservation_id,v_uid,'cancelled');

  return jsonb_build_object('reservation_id',p_reservation_id,'status','cancelled');
end;
$function$;

revoke all on function public.booking_create_reservation(uuid,timestamptz,timestamptz,uuid) from public,anon;
revoke all on function public.booking_owner_decide(uuid,text,text) from public,anon;
revoke all on function public.booking_customer_cancel(uuid) from public,anon;
grant execute on function public.booking_create_reservation(uuid,timestamptz,timestamptz,uuid) to authenticated;
grant execute on function public.booking_owner_decide(uuid,text,text) to authenticated;
grant execute on function public.booking_customer_cancel(uuid) to authenticated;

comment on table public.booking_providers is
  'Shared booking engine provider registration; sports pilot first, other verticals later.';
comment on table public.booking_reservations is
  'Server-priced reservations; overlapping pending/confirmed intervals are rejected by a database exclusion constraint.';
