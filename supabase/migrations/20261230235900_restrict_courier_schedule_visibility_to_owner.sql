-- Keep organization courier schedules within their organization boundary.
-- Legacy platform delivery.manage staff must not gain cross-organization or
-- platform-wide courier schedule visibility. Self and organization managers
-- retain their existing schedule checks; platform-wide override is owner-only.
create or replace function public.is_courier_scheduled_now(p_organization_id uuid, p_courier_user_id uuid)
returns boolean
language plpgsql
stable
security definer
set search_path to ''
as $function$
declare
  v_row public.courier_operating_hours%rowtype;
  v_local timestamp;
  v_dow integer;
  v_prev integer;
  v_tz text;
begin
  if auth.uid() is not null
     and auth.uid() <> p_courier_user_id
     and not private.has_org_role(p_organization_id, array['owner','admin','manager'])
     and not private.is_platform_admin() then
    raise exception 'Courier schedule access denied' using errcode='42501';
  end if;

  if exists(
    select 1 from public.courier_shift_requests s
    where s.organization_id=p_organization_id
      and s.requester_user_id=p_courier_user_id
      and s.request_type='swap_shift' and s.status='approved'
      and s.starts_at<=now() and s.ends_at>now()
  ) then return false; end if;

  if exists(
    select 1 from public.courier_shift_requests s
    where s.organization_id=p_organization_id
      and s.status='approved' and s.starts_at<=now() and s.ends_at>now()
      and ((s.request_type='extra_shift' and s.requester_user_id=p_courier_user_id)
        or (s.request_type='swap_shift' and s.counterpart_user_id=p_courier_user_id))
  ) then return true; end if;

  select coalesce((
    select timezone from public.courier_operating_hours
    where organization_id=p_organization_id and courier_user_id=p_courier_user_id limit 1
  ),'Africa/Cairo') into v_tz;
  v_local:=now() at time zone v_tz;
  v_dow:=extract(dow from v_local)::integer;
  v_prev:=(v_dow+6)%7;

  select * into v_row from public.courier_operating_hours
  where organization_id=p_organization_id and courier_user_id=p_courier_user_id and weekday=v_dow;
  if found and not v_row.is_off then
    if v_row.closes_at>v_row.opens_at and v_local::time>=v_row.opens_at and v_local::time<v_row.closes_at then return true; end if;
    if v_row.closes_at<v_row.opens_at and v_local::time>=v_row.opens_at then return true; end if;
  end if;

  select * into v_row from public.courier_operating_hours
  where organization_id=p_organization_id and courier_user_id=p_courier_user_id and weekday=v_prev;
  return found and not v_row.is_off and v_row.closes_at<v_row.opens_at and v_local::time<v_row.closes_at;
end;
$function$;

create or replace function public.is_platform_courier_scheduled_now(p_courier_user_id uuid)
returns boolean
language plpgsql
stable
security definer
set search_path to ''
as $function$
begin
  if auth.uid() is not null
     and auth.uid() <> p_courier_user_id
     and not private.is_platform_admin() then
    raise exception 'Platform courier schedule access denied' using errcode='42501';
  end if;

  return (
    with local_now as (select now() at time zone 'Africa/Cairo' as ts)
    select
      exists(
        select 1 from public.platform_courier_profiles p
        where p.user_id=p_courier_user_id and p.approval_status='approved'
      )
      and not exists(
        select 1 from public.courier_shift_requests s,local_now n
        where s.requester_user_id=p_courier_user_id and s.courier_source='platform'
          and s.request_type='swap_shift' and s.status='approved'
          and s.starts_at<=now() and s.ends_at>now()
      )
      and (
        exists(
          select 1 from public.platform_courier_profiles p
          join public.platform_courier_operating_hours h on h.user_id=p.user_id,local_now n
          where p.user_id=p_courier_user_id and p.approval_status='approved' and not h.is_off and (
            (h.weekday=extract(dow from n.ts)::smallint and (
              (h.opens_at<=h.closes_at and n.ts::time>=h.opens_at and n.ts::time<h.closes_at)
              or (h.opens_at>h.closes_at and n.ts::time>=h.opens_at)
            ))
            or (h.weekday=((extract(dow from n.ts)::integer+6)%7)::smallint and h.opens_at>h.closes_at and n.ts::time<h.closes_at)
          )
        )
        or exists(
          select 1 from public.courier_shift_requests s,local_now n
          where s.courier_source='platform' and s.status='approved' and s.starts_at<=now() and s.ends_at>now()
            and ((s.request_type='extra_shift' and s.requester_user_id=p_courier_user_id)
              or (s.request_type='swap_shift' and s.counterpart_user_id=p_courier_user_id))
        )
      )
      and not exists(
        select 1 from public.platform_courier_leave_requests l
        where l.courier_user_id=p_courier_user_id and l.status='approved'
          and l.starts_at<=now() and l.ends_at>now()
      )
  );
end;
$function$;
