create or replace function public.enqueue_restaurant_external_delivery_partners()
returns trigger
language plpgsql
security definer
set search_path to ''
as $function$
begin
  -- Legacy hook retained for compatibility. Automatic routing runs after the
  -- pickup and drop-off route details have both been persisted.
  return new;
end;
$function$;

create or replace function public.enqueue_restaurant_delivery_companies_for_route()
returns trigger
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_request public.service_requests%rowtype;
  v_company record;
begin
  select * into v_request
  from public.service_requests
  where id = new.delivery_request_id
    and request_type = 'delivery'
    and title like 'طلب توصيل خارجي:%';

  if v_request.id is null
     or not exists (
       select 1 from public.organizations o
       where o.id = v_request.organization_id
         and o.account_type = 'restaurant'
     ) then
    return new;
  end if;

  for v_company in
    select d.id as company_id,
      row_number() over (
        order by
          (select count(*)
           from public.restaurant_external_delivery_dispatch active
           where active.delivery_organization_id = d.id
             and active.status = 'pending'),
          d.created_at,
          d.id
      )::integer as dispatch_priority
    from public.organizations d
    where d.account_type = 'delivery_company'
      and d.is_listed = true
      and exists (
        select 1
        from public.delivery_coverage_areas pickup_area
        where pickup_area.organization_id = d.id
          and pickup_area.is_active
          and lower(trim(pickup_area.city)) = lower(trim(v_request.city))
      )
      and (
        new.trip_type <> 'intercity'
        or exists (
          select 1
          from public.delivery_coverage_areas dropoff_area
          where dropoff_area.organization_id = d.id
            and dropoff_area.is_active
            and lower(trim(dropoff_area.city)) = lower(trim(new.dropoff_city))
        )
      )
    order by
      (select count(*)
       from public.restaurant_external_delivery_dispatch active
       where active.delivery_organization_id = d.id
         and active.status = 'pending'),
      d.created_at,
      d.id
    limit 20
  loop
    insert into public.restaurant_external_delivery_dispatch(
      delivery_request_id,
      restaurant_organization_id,
      delivery_organization_id,
      partner_priority
    ) values (
      new.delivery_request_id,
      v_request.organization_id,
      v_company.company_id,
      v_company.dispatch_priority
    )
    on conflict (delivery_request_id, delivery_organization_id) do nothing;
  end loop;

  return new;
end;
$function$;

drop trigger if exists route_restaurant_delivery_to_companies
  on public.delivery_route_details;

create trigger route_restaurant_delivery_to_companies
after insert on public.delivery_route_details
for each row
execute function public.enqueue_restaurant_delivery_companies_for_route();