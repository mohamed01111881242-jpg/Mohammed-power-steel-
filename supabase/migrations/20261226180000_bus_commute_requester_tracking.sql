-- Requester-facing, passenger-level tracking for recurring group commute requests.
-- Exposes only the signed-in organization's own roster and the latest allocation
-- per passenger; driver account IDs and passenger auth IDs are never returned.

create or replace function public.bus_commute_requester_list_status()
returns table (
  request_id uuid,
  request_name text,
  organization_name text,
  direction text,
  starts_on date,
  ends_on date,
  request_status text,
  passenger_id uuid,
  passenger_name text,
  service_date date,
  allocation_id uuid,
  allocation_status text,
  driver_name text,
  vehicle_type text,
  plate_number text,
  vehicle_seats integer,
  accepted_seats integer,
  offered_seats integer,
  remaining_seats integer,
  offer_expires_at timestamptz
)
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_uid uuid := (select auth.uid());
begin
  if v_uid is null then
    raise exception 'سجل الدخول أولاً' using errcode='42501';
  end if;

  return query
  select
    r.id,
    r.request_name,
    r.organization_name,
    r.direction,
    r.starts_on,
    r.ends_on,
    r.status,
    p.id,
    p.display_name,
    latest.service_date,
    latest.allocation_id,
    latest.allocation_status,
    latest.driver_name,
    latest.vehicle_type,
    latest.plate_number,
    latest.vehicle_seats,
    coalesce(latest.accepted_seats,0),
    coalesce(latest.offered_seats,0),
    greatest(coalesce(latest.vehicle_seats,0)
      - coalesce(latest.accepted_seats,0)
      - coalesce(latest.offered_seats,0),0),
    latest.offer_expires_at
  from public.bus_commute_requests r
  join public.bus_commute_passengers p on p.commute_request_id=r.id
  left join lateral (
    select
      a.id as allocation_id,
      o.service_date,
      case
        when a.status='offered' and a.expires_at<=now() then 'expired'
        else a.status
      end as allocation_status,
      coalesce(nullif(btrim(d.full_name),''),'سائق بدون اسم') as driver_name,
      d.vehicle_type,
      d.plate_number,
      d.vehicle_seats,
      (select count(*)::integer
       from public.bus_commute_allocation_passengers ap2
       join public.bus_commute_allocations a2
         on a2.id=ap2.allocation_id and a2.occurrence_id=ap2.occurrence_id
       where ap2.allocation_id=a.id and a2.status='accepted') as accepted_seats,
      (select count(*)::integer
       from public.bus_commute_allocation_passengers ap2
       join public.bus_commute_allocations a2
         on a2.id=ap2.allocation_id and a2.occurrence_id=ap2.occurrence_id
       where ap2.allocation_id=a.id and a2.status='offered' and a2.expires_at>now()) as offered_seats,
      a.expires_at as offer_expires_at
    from public.bus_commute_allocation_passengers ap
    join public.bus_commute_allocations a
      on a.id=ap.allocation_id and a.occurrence_id=ap.occurrence_id
    join public.bus_commute_occurrences o on o.id=a.occurrence_id
    join public.bus_driver_profiles d on d.user_id=a.driver_id
    where ap.passenger_id=p.id
    order by a.offered_at desc, a.created_at desc, a.id desc
    limit 1
  ) latest on true
  where r.requester_user_id=v_uid
  order by r.created_at desc, p.created_at, p.id;
end;
$function$;

revoke all on function public.bus_commute_requester_list_status()
  from public, anon;
grant execute on function public.bus_commute_requester_list_status()
  to authenticated;

comment on function public.bus_commute_requester_list_status() is
  'Returns passenger-level recurring commute request status to its owning requester, including latest offer/driver and vehicle seat availability without exposing account identifiers.';
