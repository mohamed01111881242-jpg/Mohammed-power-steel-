-- Keep marketplace matching inside the provider's business sector.
-- Restaurants receive food orders; delivery companies receive delivery requests;
-- other provider sectors do not receive either specialized request type.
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
begin
  if (select auth.uid()) is null
     or not private.is_org_member(p_provider_organization_id) then
    raise exception 'Provider organization access required';
  end if;

  select o.city, o.specialties, o.account_type
    into v_city, v_specialties, v_account_type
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
      when v_city is not null and lower(coalesce(r.city, '')) = lower(v_city)
        then 'same_city'
      else 'specialty'
    end
  from public.service_requests r
  where r.is_public = true
    and r.status = 'open'
    and r.organization_id <> p_provider_organization_id
    and (
      (v_account_type = 'restaurant' and r.request_type = 'food_order')
      or (v_account_type = 'delivery_company' and r.request_type = 'delivery')
      or (
        v_account_type not in ('restaurant', 'delivery_company')
        and r.request_type not in ('food_order', 'delivery')
      )
    )
    and (
      (v_city is not null and lower(coalesce(r.city, '')) = lower(v_city))
      or exists (
        select 1
        from unnest(coalesce(v_specialties, '{}'::text[])) s
        where length(trim(s)) >= 2
          and r.details ilike '%' || trim(s) || '%'
      )
      or exists (
        select 1
        from unnest(coalesce(v_specialties, '{}'::text[])) s
        where length(trim(s)) >= 2
          and r.title ilike '%' || trim(s) || '%'
      )
    )
  order by
    case
      when v_city is not null and lower(coalesce(r.city, '')) = lower(v_city)
        then 0
      else 1
    end,
    r.created_at desc
  limit 100;
end;
$$;

revoke all on function public.match_service_requests_for_provider(uuid) from public, anon;
grant execute on function public.match_service_requests_for_provider(uuid) to authenticated;
