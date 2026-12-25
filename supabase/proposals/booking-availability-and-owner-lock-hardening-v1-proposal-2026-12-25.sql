-- PROPOSAL ONLY — DO NOT APPLY TO PRODUCTION.
-- Phase 1 hardening for sports booking:
-- 1) Availability returns public slot facts only (never customer identity/details).
-- 2) Expired pending holds do not block slots.
-- 3) Owner decision checks organization membership BEFORE acquiring a booking row lock,
--    then re-checks after locking to avoid stale authorization.
-- Phase 1 deliberately exposes 30-minute slots only. The base create RPC currently
-- enforces 30-minute increments; 15/60-minute resource increments must remain disabled
-- until that RPC is revised and tested consistently.

create or replace function public.booking_list_available_slots(
  p_resource_id uuid,
  p_local_date date
) returns jsonb
language plpgsql
stable
security definer
set search_path=''
as $function$
declare
  v_resource public.booking_resources;
  v_provider public.booking_providers;
  v_open time;
  v_close time;
  v_closed boolean := false;
  v_exception public.booking_resource_exceptions;
  v_slots jsonb;
begin
  if p_resource_id is null or p_local_date is null then
    raise exception 'Resource and date are required';
  end if;

  select r.* into v_resource
  from public.booking_resources r
  join public.booking_providers p on p.id=r.provider_id
  join public.organizations o on o.id=p.organization_id
  where r.id=p_resource_id and r.is_active and r.slot_increment_minutes=30
    and p.status='active' and o.is_listed and o.is_verified;

  if not found then
    raise exception 'This resource is not publicly bookable';
  end if;

  select p.* into v_provider
  from public.booking_providers p
  where p.id=v_resource.provider_id and p.status='active';

  if not found then raise exception 'Booking provider is not active'; end if;
  if not exists(select 1 from pg_catalog.pg_timezone_names where name=v_provider.timezone) then
    raise exception 'Venue timezone is invalid';
  end if;

  select h.opens_at,h.closes_at,h.is_closed
  into v_open,v_close,v_closed
  from public.booking_resource_hours h
  where h.resource_id=p_resource_id
    and h.weekday=extract(dow from p_local_date)::smallint;

  if not found then
    return jsonb_build_object('resource_id',p_resource_id,'date',p_local_date,'slots','[]'::jsonb);
  end if;

  select * into v_exception
  from public.booking_resource_exceptions e
  where e.resource_id=p_resource_id and e.exception_date=p_local_date;

  if found then
    v_open := v_exception.opens_at;
    v_close := v_exception.closes_at;
    v_closed := v_exception.is_closed;
  end if;

  if v_closed or v_open is null or v_close is null or v_open>=v_close then
    return jsonb_build_object('resource_id',p_resource_id,'date',p_local_date,'slots','[]'::jsonb);
  end if;
  if ((p_local_date::timestamp at time zone v_provider.timezone)
        - (p_local_date::timestamp at time zone 'UTC'))
     <> (((p_local_date+1)::timestamp at time zone v_provider.timezone)
        - ((p_local_date+1)::timestamp at time zone 'UTC')) then
    return jsonb_build_object('resource_id',p_resource_id,'date',p_local_date,
      'timezone',v_provider.timezone,'slots','[]'::jsonb,
      'notice','Bookings are unavailable on timezone transition dates');
  end if;

  select coalesce(jsonb_agg(
    jsonb_build_object(
      'starts_at',x.slot_start,
      'ends_at',x.slot_end,
      'price_amount',round(x.hourly_rate::numeric/2,2),
      'currency','EGP'
    ) order by x.slot_start
  ),'[]'::jsonb)
  into v_slots
  from (
    select
      g.slot_local at time zone v_provider.timezone as slot_start,
      (g.slot_local + interval '30 minutes') at time zone v_provider.timezone as slot_end,
      pr.hourly_rate
    from generate_series(
      p_local_date + v_open,
      p_local_date + v_close - interval '30 minutes',
      interval '30 minutes'
    ) as g(slot_local)
    join lateral (
      select r.hourly_rate
      from public.booking_price_rules r
      where r.resource_id=p_resource_id and r.is_active
        and (r.weekday is null or r.weekday=extract(dow from p_local_date)::smallint)
        and r.starts_at<=g.slot_local::time
        and r.ends_at>=g.slot_local::time + interval '30 minutes'
        and 30 between r.min_duration_minutes and r.max_duration_minutes
      order by (r.weekday is not null) desc,r.priority desc,r.created_at,r.id
      limit 1
    ) pr on true
    where g.slot_local at time zone v_provider.timezone > now()
      and not exists (
        select 1
        from public.booking_reservations b
        where b.resource_id=p_resource_id
          and b.status in ('pending','confirmed')
          and (b.status='confirmed' or b.hold_expires_at>now())
          and b.blocked_during && tstzrange(
            g.slot_local at time zone v_provider.timezone,
            (g.slot_local + interval '30 minutes') at time zone v_provider.timezone,
            '[)'
          )
      )
  ) x;

  return jsonb_build_object(
    'resource_id',p_resource_id,
    'date',p_local_date,
    'timezone',v_provider.timezone,
    'slot_minutes',30,
    'slots',v_slots
  );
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
  v_org_id uuid;
  v_locked_org_id uuid;
  v_booking public.booking_reservations;
  v_next_status text;
begin
  if v_uid is null then
    raise exception 'Sign in is required' using errcode='42501';
  end if;
  if p_reservation_id is null or p_decision is null
     or p_decision not in ('confirm','reject') then
    raise exception 'Invalid booking decision';
  end if;

  -- Authorization preflight: do not lock a reservation before proving org access.
  select p.organization_id into v_org_id
  from public.booking_reservations b
  join public.booking_resources r on r.id=b.resource_id
  join public.booking_providers p on p.id=r.provider_id
  where b.id=p_reservation_id;

  if not found then raise exception 'Reservation not found'; end if;
  if not private.has_org_role(v_org_id,array['owner','admin','manager','staff']) then
    raise exception 'Venue staff access required' using errcode='42501';
  end if;

  -- Lock and re-check scope/status after lock acquisition.
  select b.* into v_booking
  from public.booking_reservations b
  where b.id=p_reservation_id
  for update;

  if not found then raise exception 'Reservation not found'; end if;

  select p.organization_id into v_locked_org_id
  from public.booking_resources r
  join public.booking_providers p on p.id=r.provider_id
  where r.id=v_booking.resource_id;

  if v_locked_org_id is distinct from v_org_id
     or not private.has_org_role(v_locked_org_id,array['owner','admin','manager','staff']) then
    raise exception 'Venue staff access required' using errcode='42501';
  end if;

  if v_booking.status<>'pending'
     or v_booking.hold_expires_at is null
     or v_booking.hold_expires_at<=now() then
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

revoke all on function public.booking_list_available_slots(uuid,date) from public,anon;
grant execute on function public.booking_list_available_slots(uuid,date) to anon,authenticated;
revoke all on function public.booking_owner_decide(uuid,text,text) from public,anon;
grant execute on function public.booking_owner_decide(uuid,text,text) to authenticated;

comment on function public.booking_list_available_slots(uuid,date) is
  'Returns public 30-minute availability and server prices only; excludes live holds, confirmed bookings and configured buffers.';
