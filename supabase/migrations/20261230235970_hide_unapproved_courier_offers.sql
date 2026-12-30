-- Hide stale/new offers from unapproved couriers while preserving already
-- accepted deliveries so a courier can complete an in-progress customer handoff.
begin;

create or replace function public.list_my_delivery_tasks()
returns table(
  assignment_id uuid,
  delivery_request_id uuid,
  request_title text,
  request_details text,
  request_city text,
  assignment_status text,
  offered_at timestamptz,
  provider_organization_id uuid,
  provider_name text
)
language sql
stable
set search_path = ''
as $function$
  select a.id,a.delivery_request_id,r.title,r.details,r.city,a.status,a.offered_at,
    a.provider_organization_id,o.name
  from public.delivery_courier_assignments a
  join public.service_requests r on r.id=a.delivery_request_id
  join public.organizations o on o.id=a.provider_organization_id
  where a.courier_user_id=(select auth.uid())
    and (
      exists (
        select 1
        from public.memberships m
        join public.delivery_courier_profiles cp
          on cp.organization_id=m.organization_id
         and cp.courier_user_id=m.user_id
        where m.organization_id=a.provider_organization_id
          and m.user_id=(select auth.uid())
          and m.member_role='staff'
          and m.courier_platform_approval_status='approved'
          and cp.company_status='active'
      )
      or a.status in ('accepted','heading_to_pickup','picked_up','heading_to_customer')
    )
    and (a.status<>'offered' or a.offered_at>now()-interval '45 seconds')
  order by a.offered_at desc
  limit 50;
$function$;

create or replace function public.list_my_platform_delivery_tasks()
returns table(
  assignment_id uuid,
  delivery_request_id uuid,
  request_title text,
  request_details text,
  request_city text,
  delivery_priority text,
  assignment_status text,
  offered_at timestamptz,
  attempt_expires_at timestamptz,
  attempt_number integer
)
language sql
stable
security definer
set search_path = ''
as $function$
 select a.id,a.delivery_request_id,r.title,r.details,r.city,r.delivery_priority,
  a.status,a.offered_at,d.expires_at,d.attempt_number
 from public.platform_delivery_assignments a
 join public.service_requests r on r.id=a.delivery_request_id
 left join lateral (
  select x.expires_at,x.attempt_number from public.platform_delivery_dispatch_attempts x
  where x.assignment_id=a.id and x.courier_user_id=(select auth.uid())
  order by x.attempt_number desc limit 1
 ) d on true
 where a.courier_user_id=(select auth.uid())
   and (
     exists (
       select 1 from public.platform_courier_profiles p
       where p.user_id=(select auth.uid()) and p.approval_status='approved'
     )
     or a.status in ('accepted','heading_to_pickup','picked_up','heading_to_customer')
   )
   and (a.status<>'offered' or d.expires_at>now())
 order by a.offered_at desc limit 50;
$function$;

create or replace function public.get_platform_courier_route(p_delivery_request_id uuid)
returns table(
  pickup_address text,
  pickup_latitude double precision,
  pickup_longitude double precision,
  dropoff_address text,
  dropoff_latitude double precision,
  dropoff_longitude double precision,
  destination_visible boolean
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_status text;
  v_approval text;
begin
  select a.status,p.approval_status into v_status,v_approval
  from public.platform_delivery_assignments a
  left join public.platform_courier_profiles p on p.user_id=a.courier_user_id
  where a.delivery_request_id=p_delivery_request_id
    and a.courier_user_id=(select auth.uid());

  if v_status is null then
    raise exception 'لا تملك صلاحية عرض مسار هذا الطلب' using errcode='42501';
  end if;
  if v_status not in ('accepted','heading_to_pickup','picked_up','heading_to_customer','delivered') then
    raise exception 'لا يمكن عرض مسار مهمة لم يتم قبولها' using errcode='42501';
  end if;
  if v_approval is distinct from 'approved'
     and v_status not in ('accepted','heading_to_pickup','picked_up','heading_to_customer') then
    raise exception 'حساب المندوب غير معتمد لعرض هذه المهمة' using errcode='42501';
  end if;

  return query
  select coalesce(rd.pickup_address,pl.pickup_address,'نقطة الاستلام'),
    coalesce(rd.pickup_latitude,pl.pickup_latitude),
    coalesce(rd.pickup_longitude,pl.pickup_longitude),
    case when v_status in ('picked_up','heading_to_customer','delivered') then coalesce(rd.dropoff_address,h.dropoff_address) else null end,
    case when v_status in ('picked_up','heading_to_customer','delivered') then coalesce(rd.dropoff_latitude,h.dropoff_latitude) else null end,
    case when v_status in ('picked_up','heading_to_customer','delivered') then coalesce(rd.dropoff_longitude,h.dropoff_longitude) else null end,
    v_status in ('picked_up','heading_to_customer','delivered')
  from public.service_requests r
  left join public.delivery_route_details rd on rd.delivery_request_id=r.id
  left join public.delivery_request_pickup_locations pl on pl.delivery_request_id=r.id
  left join public.delivery_handoff_details h on h.request_id=r.id
  where r.id=p_delivery_request_id;
end;
$function$;

revoke all on function public.list_my_platform_delivery_tasks() from public,anon;
grant execute on function public.list_my_platform_delivery_tasks() to authenticated;
revoke all on function public.get_platform_courier_route(uuid) from public,anon;
grant execute on function public.get_platform_courier_route(uuid) to authenticated;

commit;
