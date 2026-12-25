-- Restrict each food order to the restaurant explicitly selected by the customer.
-- Delivery requests remain independently matched by active delivery coverage.
-- Create a separate, linked delivery request for each restaurant food order.
-- This lets restaurants quote the meal while delivery companies quote the delivery fee.
alter table public.service_requests
  add column if not exists parent_request_id uuid
  references public.service_requests(id) on delete cascade;

create unique index if not exists service_requests_one_delivery_child_idx
  on public.service_requests(parent_request_id)
  where parent_request_id is not null and request_type = 'delivery';

create or replace function private.create_delivery_request_for_food_order()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.request_type = 'food_order' then
    insert into public.service_requests (
      organization_id, created_by, request_type, title, details, city, status, is_public, parent_request_id
    )
    values (
      new.organization_id,
      new.created_by,
      'delivery',
      'توصيل طلب مطعم: ' || coalesce(new.title, 'طلب وجبة'),
      'طلب توصيل مرتبط بطلب الوجبة رقم ' || new.id::text || E'\n' ||
        coalesce(new.details, '') ||
        E'\nمطلوب عرض رسوم التوصيل والمدة المتوقعة. لا يشمل هذا الطلب قيمة الطعام.',
      new.city,
      'open',
      true,
      new.id
    )
    on conflict (parent_request_id)
      where parent_request_id is not null and request_type = 'delivery'
    do nothing;
  end if;
  return new;
end;
$$;

drop trigger if exists create_delivery_request_after_food_order on public.service_requests;
create trigger create_delivery_request_after_food_order
after insert on public.service_requests
for each row execute function private.create_delivery_request_for_food_order();

-- Delivery companies are matched by active delivery coverage, not just their profile city.
create or replace function public.match_service_requests_for_provider(
  p_provider_organization_id uuid
)
returns table(
  request_id uuid,
  request_title text,
  request_type text,
  request_details text,
  request_city text,
  budget_min numeric,
  budget_max numeric,
  created_at timestamptz,
  match_reason text
)
language plpgsql
stable
security invoker
set search_path = ''
as $$
declare
  v_city text;
  v_specialties text[];
  v_account_type text;
  v_provider_name text;
begin
  if (select auth.uid()) is null
     or not private.is_org_member(p_provider_organization_id) then
    raise exception 'Provider organization access required';
  end if;

  select o.city, o.specialties, o.account_type, o.name
    into v_city, v_specialties, v_account_type, v_provider_name
  from public.organizations o
  where o.id = p_provider_organization_id;

  if v_account_type is null then
    raise exception 'Provider organization not found';
  end if;

  return query
  select
    r.id,
    r.title,
    r.request_type,
    r.details,
    r.city,
    r.budget_min,
    r.budget_max,
    r.created_at,
    case
      when v_account_type = 'delivery_company' and exists (
        select 1 from public.delivery_service_areas a
        where a.organization_id = p_provider_organization_id
          and a.is_active
          and a.service_type = 'food'
          and lower(trim(a.city)) = lower(trim(coalesce(r.city, '')))
          and (a.district is null or trim(a.district) = ''
               or r.details ilike '%' || trim(a.district) || '%')
      ) then 'delivery_area'
      when v_city is not null and lower(coalesce(r.city, '')) = lower(v_city)
        then 'same_city'
      else 'specialty'
    end
  from public.service_requests r
  where r.is_public = true
    and r.status = 'open'
    and r.organization_id <> p_provider_organization_id
    and (
      (v_account_type = 'restaurant' and r.request_type = 'food_order'
       and r.details ilike ('%المطعم: ' || coalesce(v_provider_name, '') || '%'))
      or (
        v_account_type = 'delivery_company'
        and r.request_type = 'delivery'
        and exists (
          select 1 from public.delivery_service_areas a
          where a.organization_id = p_provider_organization_id
            and a.is_active
            and a.service_type = 'food'
            and lower(trim(a.city)) = lower(trim(coalesce(r.city, '')))
            and (a.district is null or trim(a.district) = ''
                 or r.details ilike '%' || trim(a.district) || '%')
        )
      )
      or (
        v_account_type not in ('restaurant', 'delivery_company')
        and r.request_type not in ('food_order', 'delivery')
      )
    )
    and (
      (v_account_type = 'delivery_company' and exists (
        select 1 from public.delivery_service_areas a
        where a.organization_id = p_provider_organization_id
          and a.is_active
          and a.service_type = 'food'
          and lower(trim(a.city)) = lower(trim(coalesce(r.city, '')))
          and (a.district is null or trim(a.district) = ''
               or r.details ilike '%' || trim(a.district) || '%')
      ))
      or (v_city is not null and lower(coalesce(r.city, '')) = lower(v_city))
      or exists (
        select 1 from unnest(coalesce(v_specialties, '{}'::text[])) s
        where length(trim(s)) >= 2
          and (r.details ilike '%' || trim(s) || '%' or r.title ilike '%' || trim(s) || '%')
      )
    )
  order by
    case when v_account_type = 'delivery_company' then 0
         when v_city is not null and lower(coalesce(r.city, '')) = lower(v_city) then 0
         else 1 end,
    r.created_at desc
  limit 100;
end;
$$;

revoke all on function public.match_service_requests_for_provider(uuid) from public, anon;
grant execute on function public.match_service_requests_for_provider(uuid) to authenticated;
