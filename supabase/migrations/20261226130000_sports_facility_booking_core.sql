-- Sports facilities and court reservations: isolated, server-authoritative MVP.
-- No payment integration. Customer requests require facility-owner approval.
create extension if not exists btree_gist;

create table if not exists public.sports_facilities (
 id uuid primary key default gen_random_uuid(),
 owner_user_id uuid not null references auth.users(id) on delete restrict,
 name text not null check (char_length(trim(name)) between 2 and 120),
 description text not null default '',
 phone text,
 address text not null check (char_length(trim(address)) between 5 and 300),
 city text not null,
 latitude double precision,
 longitude double precision,
 is_active boolean not null default true,
 is_approved boolean not null default false,
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 constraint sports_facilities_coordinates_pair check ((latitude is null)=(longitude is null)),
 constraint sports_facilities_latitude_range check (latitude is null or latitude between -90 and 90),
 constraint sports_facilities_longitude_range check (longitude is null or longitude between -180 and 180)
);
create index if not exists sports_facilities_public_idx on public.sports_facilities(city,created_at desc) where is_active and is_approved;
create index if not exists sports_facilities_owner_idx on public.sports_facilities(owner_user_id,created_at desc);

create table if not exists public.sports_courts (
 id uuid primary key default gen_random_uuid(),
 facility_id uuid not null references public.sports_facilities(id) on delete cascade,
 name text not null check (char_length(trim(name)) between 2 and 100),
 sport_type text not null check (sport_type in ('football','padel','tennis','basketball','volleyball','other')),
 surface_type text not null default '',
 capacity integer not null default 10 check (capacity between 1 and 100),
 description text not null default '',
 is_active boolean not null default true,
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 unique(facility_id,id)
);
create index if not exists sports_courts_facility_idx on public.sports_courts(facility_id,is_active);

-- One row per weekday. Hours are local Cairo wall-clock times; overnight windows
-- are intentionally unsupported in this first release.
create table if not exists public.sports_court_hours (
 id uuid primary key default gen_random_uuid(),
 court_id uuid not null references public.sports_courts(id) on delete cascade,
 weekday smallint not null check (weekday between 0 and 6),
 opens_at time not null,
 closes_at time not null,
 is_closed boolean not null default false,
 updated_at timestamptz not null default now(),
 check (is_closed or closes_at > opens_at),
 unique(court_id,weekday)
);
create table if not exists public.sports_court_pricing (
 id uuid primary key default gen_random_uuid(),
 court_id uuid not null references public.sports_courts(id) on delete cascade,
 weekday smallint not null check (weekday between 0 and 6),
 starts_at time not null,
 ends_at time not null,
 duration_minutes integer not null check (duration_minutes in (30,60,90,120,150,180)),
 price numeric(10,2) not null check (price > 0),
 currency text not null default 'EGP' check (currency='EGP'),
 is_active boolean not null default true,
 created_at timestamptz not null default now(),
 check (ends_at > starts_at)
);
alter table public.sports_court_pricing
 add constraint sports_court_pricing_no_same_duration_overlap
 exclude using gist (
  court_id with =,
  weekday with =,
  duration_minutes with =,
  tsrange(timestamp '2000-01-01' + (starts_at - time '00:00'),timestamp '2000-01-01' + (ends_at - time '00:00'),'[)') with &&
 ) where (is_active);
create index if not exists sports_court_pricing_lookup_idx on public.sports_court_pricing(court_id,weekday,is_active,starts_at,ends_at);

create table if not exists public.sports_court_blackouts (
 id uuid primary key default gen_random_uuid(),
 court_id uuid not null references public.sports_courts(id) on delete cascade,
 starts_at timestamptz not null,
 ends_at timestamptz not null,
 reason text not null default 'maintenance',
 created_by uuid not null default auth.uid() references auth.users(id) on delete restrict,
 created_at timestamptz not null default now(),
 check (ends_at > starts_at)
);
create index if not exists sports_court_blackouts_period_idx on public.sports_court_blackouts using gist (tstzrange(starts_at,ends_at,'[)'));

create or replace function public.sports_guard_blackout_actor()
returns trigger language plpgsql set search_path=''
as $$
begin
 if tg_op='INSERT' then
  new.created_by:=auth.uid();
 elsif new.created_by is distinct from old.created_by then
  raise exception 'Blackout creator cannot be changed';
 end if;
 return new;
end $$;
drop trigger if exists sports_blackout_actor_guard on public.sports_court_blackouts;
create trigger sports_blackout_actor_guard before insert or update on public.sports_court_blackouts
for each row execute function public.sports_guard_blackout_actor();

create table if not exists public.sports_bookings (
 id uuid primary key default gen_random_uuid(),
 court_id uuid not null references public.sports_courts(id) on delete restrict,
 customer_user_id uuid not null references auth.users(id) on delete restrict,
 starts_at timestamptz not null,
 ends_at timestamptz not null,
 amount numeric(10,2) not null check (amount > 0),
 currency text not null default 'EGP' check (currency='EGP'),
 status text not null default 'requested' check (status in ('requested','confirmed','rejected','cancelled','completed')),
 customer_note text not null default '',
 owner_note text not null default '',
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 check (ends_at > starts_at)
);
-- A requested or confirmed booking owns its time window. [) allows adjacent slots.
alter table public.sports_bookings
 add constraint sports_bookings_no_active_overlap
 exclude using gist (court_id with =, tstzrange(starts_at,ends_at,'[)') with &&)
 where (status in ('requested','confirmed'));
create index if not exists sports_bookings_customer_idx on public.sports_bookings(customer_user_id,starts_at desc);
create index if not exists sports_bookings_court_idx on public.sports_bookings(court_id,starts_at desc);

create table if not exists public.sports_booking_events (
 id bigint generated always as identity primary key,
 booking_id uuid not null references public.sports_bookings(id) on delete restrict,
 actor_user_id uuid references auth.users(id) on delete set null,
 old_status text,
 new_status text not null,
 note text not null default '',
 created_at timestamptz not null default now()
);
create index if not exists sports_booking_events_booking_idx on public.sports_booking_events(booking_id,created_at);

-- Owner identity and approval flags are immutable through ordinary row updates.
create or replace function public.sports_guard_facility_update()
returns trigger language plpgsql security definer set search_path=''
as $$
begin
 if tg_op='INSERT' then
  if new.is_approved and not exists(select 1 from public.platform_admins a where a.user_id=auth.uid()) then
   raise exception 'Only platform administrators can approve facilities' using errcode='42501';
  end if;
  if new.owner_user_id is distinct from auth.uid()
   and not exists(select 1 from public.platform_admins a where a.user_id=auth.uid()) then
   raise exception 'Facility owner must be the signed-in user' using errcode='42501';
  end if;
 else
  if new.owner_user_id is distinct from old.owner_user_id then
   raise exception 'Facility owner cannot be changed';
  end if;
  if new.is_approved is distinct from old.is_approved
   and not exists(select 1 from public.platform_admins a where a.user_id=auth.uid()) then
   raise exception 'Only platform administrators can approve facilities' using errcode='42501';
  end if;
 end if;
 new.updated_at:=now();
 return new;
end $$;
drop trigger if exists sports_facility_guard_update on public.sports_facilities;
create trigger sports_facility_guard_update before insert or update on public.sports_facilities
for each row execute function public.sports_guard_facility_update();

create or replace function public.sports_touch_updated_at()
returns trigger language plpgsql set search_path=''
as $$ begin new.updated_at:=now(); return new; end $$;
drop trigger if exists sports_court_touch_updated_at on public.sports_courts;
create trigger sports_court_touch_updated_at before update on public.sports_courts
for each row execute function public.sports_touch_updated_at();
drop trigger if exists sports_booking_touch_updated_at on public.sports_bookings;
create trigger sports_booking_touch_updated_at before update on public.sports_bookings
for each row execute function public.sports_touch_updated_at();

create or replace function public.sports_log_booking_event()
returns trigger language plpgsql security definer set search_path=''
as $$
begin
 if tg_op='INSERT' then
  insert into public.sports_booking_events(booking_id,actor_user_id,old_status,new_status,note)
  values(new.id,auth.uid(),'',new.status,'Booking request created');
 else
  if new.status is distinct from old.status then
   insert into public.sports_booking_events(booking_id,actor_user_id,old_status,new_status,note)
   values(new.id,auth.uid(),old.status,new.status,coalesce(nullif(new.owner_note,''),nullif(new.customer_note,''), ''));
  end if;
 end if;
 return new;
end $$;
drop trigger if exists sports_booking_event_after_write on public.sports_bookings;
create trigger sports_booking_event_after_write after insert or update on public.sports_bookings
for each row execute function public.sports_log_booking_event();

alter table public.sports_facilities enable row level security;
alter table public.sports_courts enable row level security;
alter table public.sports_court_hours enable row level security;
alter table public.sports_court_pricing enable row level security;
alter table public.sports_court_blackouts enable row level security;
alter table public.sports_bookings enable row level security;
alter table public.sports_booking_events enable row level security;

drop policy if exists sports_facilities_public_read on public.sports_facilities;
create policy sports_facilities_public_read on public.sports_facilities for select to anon,authenticated
 using (is_active and is_approved);
drop policy if exists sports_facilities_admin_read on public.sports_facilities;
create policy sports_facilities_admin_read on public.sports_facilities for select to authenticated
 using (exists(select 1 from public.platform_admins a where a.user_id=auth.uid()));
drop policy if exists sports_facilities_owner_all on public.sports_facilities;
create policy sports_facilities_owner_all on public.sports_facilities for all to authenticated
 using (owner_user_id=auth.uid()) with check (owner_user_id=auth.uid());

drop policy if exists sports_courts_public_read on public.sports_courts;
create policy sports_courts_public_read on public.sports_courts for select to anon,authenticated
 using (is_active and exists(select 1 from public.sports_facilities f where f.id=facility_id and f.is_active and f.is_approved));
drop policy if exists sports_courts_owner_all on public.sports_courts;
create policy sports_courts_owner_all on public.sports_courts for all to authenticated
 using (exists(select 1 from public.sports_facilities f where f.id=facility_id and f.owner_user_id=auth.uid()))
 with check (exists(select 1 from public.sports_facilities f where f.id=facility_id and f.owner_user_id=auth.uid()));

drop policy if exists sports_hours_public_read on public.sports_court_hours;
create policy sports_hours_public_read on public.sports_court_hours for select to anon,authenticated
 using (exists(select 1 from public.sports_courts c join public.sports_facilities f on f.id=c.facility_id where c.id=court_id and c.is_active and f.is_active and f.is_approved));
drop policy if exists sports_hours_owner_all on public.sports_court_hours;
create policy sports_hours_owner_all on public.sports_court_hours for all to authenticated
 using (exists(select 1 from public.sports_courts c join public.sports_facilities f on f.id=c.facility_id where c.id=court_id and f.owner_user_id=auth.uid()))
 with check (exists(select 1 from public.sports_courts c join public.sports_facilities f on f.id=c.facility_id where c.id=court_id and f.owner_user_id=auth.uid()));

drop policy if exists sports_pricing_public_read on public.sports_court_pricing;
create policy sports_pricing_public_read on public.sports_court_pricing for select to anon,authenticated
 using (is_active and exists(select 1 from public.sports_courts c join public.sports_facilities f on f.id=c.facility_id where c.id=court_id and c.is_active and f.is_active and f.is_approved));
drop policy if exists sports_pricing_owner_all on public.sports_court_pricing;
create policy sports_pricing_owner_all on public.sports_court_pricing for all to authenticated
 using (exists(select 1 from public.sports_courts c join public.sports_facilities f on f.id=c.facility_id where c.id=court_id and f.owner_user_id=auth.uid()))
 with check (exists(select 1 from public.sports_courts c join public.sports_facilities f on f.id=c.facility_id where c.id=court_id and f.owner_user_id=auth.uid()));

drop policy if exists sports_blackouts_owner_all on public.sports_court_blackouts;
create policy sports_blackouts_owner_all on public.sports_court_blackouts for all to authenticated
 using (exists(select 1 from public.sports_courts c join public.sports_facilities f on f.id=c.facility_id where c.id=court_id and f.owner_user_id=auth.uid()))
 with check (exists(select 1 from public.sports_courts c join public.sports_facilities f on f.id=c.facility_id where c.id=court_id and f.owner_user_id=auth.uid()));

-- Booking and audit tables are accessible only through the validated RPCs below.
drop policy if exists sports_bookings_no_direct_access on public.sports_bookings;
create policy sports_bookings_no_direct_access on public.sports_bookings for all to authenticated using(false) with check(false);
drop policy if exists sports_events_no_direct_access on public.sports_booking_events;
create policy sports_events_no_direct_access on public.sports_booking_events for all to authenticated using(false) with check(false);
revoke all on public.sports_bookings,public.sports_booking_events from anon,authenticated;
revoke all on public.sports_facilities,public.sports_courts,public.sports_court_hours,public.sports_court_pricing,public.sports_court_blackouts from anon;
grant select on public.sports_facilities,public.sports_courts,public.sports_court_hours,public.sports_court_pricing to anon,authenticated;
grant insert,update,delete on public.sports_facilities,public.sports_courts,public.sports_court_hours,public.sports_court_pricing,public.sports_court_blackouts to authenticated;
grant select,insert,update,delete on public.sports_court_blackouts to authenticated;

create or replace function public.sports_admin_set_facility_approval(p_facility_id uuid,p_approved boolean)
returns void language plpgsql security definer set search_path=''
as $$
begin
 if auth.uid() is null or not exists(select 1 from public.platform_admins a where a.user_id=auth.uid()) then
  raise exception 'Platform administrator access required' using errcode='42501';
 end if;
 update public.sports_facilities set is_approved=coalesce(p_approved,false),updated_at=now() where id=p_facility_id;
 if not found then raise exception 'Facility not found'; end if;
end $$;

create or replace function public.sports_admin_list_facilities()
returns table(
 id uuid,owner_user_id uuid,name text,description text,phone text,address text,city text,
 latitude double precision,longitude double precision,is_active boolean,is_approved boolean,created_at timestamptz
)
language plpgsql stable security definer set search_path=''
as $$
begin
 if auth.uid() is null or not exists(select 1 from public.platform_admins a where a.user_id=auth.uid()) then
  raise exception 'Platform administrator access required' using errcode='42501';
 end if;
 return query
 select f.id,f.owner_user_id,f.name,f.description,f.phone,f.address,f.city,
  f.latitude,f.longitude,f.is_active,f.is_approved,f.created_at
 from public.sports_facilities f
 order by f.is_approved asc,f.created_at desc;
end $$;

create or replace function public.sports_admin_list_facilities()
returns table(id uuid,name text,city text,address text,owner_user_id uuid,is_approved boolean,is_active boolean,created_at timestamptz)
language plpgsql stable security definer set search_path=''
as $
begin
 if auth.uid() is null or not exists(select 1 from public.platform_admins a where a.user_id=auth.uid()) then
  raise exception 'Platform administrator access required' using errcode='42501';
 end if;
 return query
 select f.id,f.name,f.city,f.address,f.owner_user_id,f.is_approved,f.is_active,f.created_at
 from public.sports_facilities f
 order by f.is_approved asc,f.created_at asc;
end $;

create or replace function public.sports_create_booking(p_court_id uuid,p_starts_at timestamptz,p_ends_at timestamptz,p_customer_note text default '')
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
 values(p_court_id,auth.uid(),p_starts_at,p_ends_at,v_price,left(trim(coalesce(p_customer_note,'')),500),'requested')
 returning id into v_booking_id;
 return v_booking_id;
exception when exclusion_violation then
 raise exception 'This court time was just booked by someone else; choose another time' using errcode='23P01';
end $$;

create or replace function public.sports_get_court_availability(p_court_id uuid,p_date date)
returns table(starts_at timestamptz,ends_at timestamptz,amount numeric,currency text)
language sql stable security definer set search_path=''
as $$
 select
  (slots.slot_start at time zone 'Africa/Cairo') as starts_at,
  ((slots.slot_start+make_interval(mins=>p.duration_minutes)) at time zone 'Africa/Cairo') as ends_at,
  p.price,p.currency
 from public.sports_courts c
 join public.sports_facilities f on f.id=c.facility_id
 join public.sports_court_hours h on h.court_id=c.id
 join public.sports_court_pricing p on p.court_id=c.id and p.weekday=h.weekday
 cross join lateral generate_series(
  date_trunc('hour',(p_date+greatest(h.opens_at,p.starts_at))::timestamp)
   + ceil(extract(minute from (p_date+greatest(h.opens_at,p.starts_at))::timestamp)/30.0)*interval '30 minutes',
  ((p_date+least(h.closes_at,p.ends_at))-make_interval(mins=>p.duration_minutes))::timestamp,
  interval '30 minutes'
 ) as slots(slot_start)
 where c.id=p_court_id and c.is_active and f.is_active and f.is_approved
  and p_date is not null
  and h.weekday=extract(dow from p_date)::integer and not h.is_closed
  and p.is_active
  and p.duration_minutes in (30,60,90,120,150,180)
  and (slots.slot_start at time zone 'Africa/Cairo')>now()
  and not exists(
   select 1 from public.sports_bookings b
   where b.court_id=c.id and b.status in ('requested','confirmed')
    and tstzrange(b.starts_at,b.ends_at,'[)') &&
        tstzrange(slots.slot_start at time zone 'Africa/Cairo',
          (slots.slot_start+make_interval(mins=>p.duration_minutes)) at time zone 'Africa/Cairo','[)')
  )
  and not exists(
   select 1 from public.sports_court_blackouts x
   where x.court_id=c.id
    and tstzrange(x.starts_at,x.ends_at,'[)') &&
        tstzrange(slots.slot_start at time zone 'Africa/Cairo',
          (slots.slot_start+make_interval(mins=>p.duration_minutes)) at time zone 'Africa/Cairo','[)')
  )
 order by slots.slot_start,p.duration_minutes,p.price
$$;

create or replace function public.sports_list_my_bookings()
returns table(id uuid,court_id uuid,facility_name text,court_name text,starts_at timestamptz,ends_at timestamptz,amount numeric,currency text,status text,customer_note text,owner_note text,customer_user_id uuid)
language sql stable security definer set search_path=''
as $$
 select b.id,b.court_id,f.name,c.name,b.starts_at,b.ends_at,b.amount,b.currency,b.status,b.customer_note,b.owner_note,b.customer_user_id
 from public.sports_bookings b join public.sports_courts c on c.id=b.court_id join public.sports_facilities f on f.id=c.facility_id
 where auth.uid() is not null and (b.customer_user_id=auth.uid() or f.owner_user_id=auth.uid())
 order by b.starts_at desc
$$;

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
 if (v_current='requested' and p_status not in ('confirmed','rejected')) or (v_current='confirmed' and p_status<>'completed') then
  raise exception 'Invalid booking status transition';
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
 if v_status not in ('requested','confirmed') or v_starts_at<=now() then raise exception 'This booking can no longer be cancelled'; end if;
 update public.sports_bookings set status='cancelled',customer_note=left(trim(coalesce(p_note,'')),500),updated_at=now() where id=p_booking_id;
end $$;

revoke all on function public.sports_admin_set_facility_approval(uuid,boolean) from public,anon,authenticated;
revoke all on function public.sports_admin_list_facilities() from public,anon,authenticated;
revoke all on function public.sports_admin_list_facilities() from public,anon,authenticated;
revoke all on function public.sports_create_booking(uuid,timestamptz,timestamptz,text) from public,anon,authenticated;
revoke all on function public.sports_get_court_availability(uuid,date) from public,anon,authenticated;
revoke all on function public.sports_list_my_bookings() from public,anon,authenticated;
revoke all on function public.sports_owner_update_booking(uuid,text,text) from public,anon,authenticated;
revoke all on function public.sports_customer_cancel_booking(uuid,text) from public,anon,authenticated;
grant execute on function public.sports_admin_set_facility_approval(uuid,boolean) to authenticated;
grant execute on function public.sports_admin_list_facilities() to authenticated;
grant execute on function public.sports_admin_list_facilities() to authenticated;
grant execute on function public.sports_create_booking(uuid,timestamptz,timestamptz,text) to authenticated;
grant execute on function public.sports_get_court_availability(uuid,date) to anon,authenticated;
grant execute on function public.sports_list_my_bookings() to authenticated;
grant execute on function public.sports_owner_update_booking(uuid,text,text) to authenticated;
grant execute on function public.sports_customer_cancel_booking(uuid,text) to authenticated;
