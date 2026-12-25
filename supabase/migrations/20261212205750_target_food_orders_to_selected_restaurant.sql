
alter table public.service_requests
  add column if not exists targeted_provider_organization_id uuid
  references public.organizations(id) on delete restrict;

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conrelid='public.service_requests'::regclass
      and conname='service_requests_targeted_provider_food_order_check'
  ) then
    alter table public.service_requests
      add constraint service_requests_targeted_provider_food_order_check
      check (targeted_provider_organization_id is null or request_type='food_order');
  end if;
end $$;

create or replace function public.match_service_requests_for_provider(p_provider_organization_id uuid)
returns table(
 request_id uuid, request_title text, request_type text, request_details text,
 request_city text, budget_min numeric, budget_max numeric,
 created_at timestamptz, match_reason text
)
language plpgsql
stable
set search_path = ''
as $function$
declare
 v_city text;
 v_specialties text[];
 v_service_areas text[];
 v_account_type text;
begin
 if (select auth.uid()) is null
    or not private.is_org_member(p_provider_organization_id) then
   raise exception 'Provider organization access required';
 end if;

 select o.city,o.specialties,o.service_areas,o.account_type
 into v_city,v_specialties,v_service_areas,v_account_type
 from public.organizations o where o.id=p_provider_organization_id;

 if v_account_type is null then raise exception 'Provider organization not found'; end if;

 return query
 select r.id,r.title,r.request_type,r.details,r.city,r.budget_min,r.budget_max,r.created_at,
  case
   when private.normalize_maaref_city(r.city)=private.normalize_maaref_city(v_city) then 'same_city'
   when exists (
    select 1 from unnest(coalesce(v_service_areas,'{}'::text[])) a
    where length(trim(a))>=2 and (
     private.normalize_maaref_city(r.city)=private.normalize_maaref_city(a)
     or private.normalize_maaref_city(r.city) like '%'||private.normalize_maaref_city(a)||'%'
     or private.normalize_maaref_city(a) like '%'||private.normalize_maaref_city(r.city)||'%'
    )
   ) then 'service_area'
   else 'specialty'
  end
 from public.service_requests r
 where r.is_public=true and r.status='open'
   and r.organization_id<>p_provider_organization_id
   and (r.targeted_provider_organization_id is null or r.targeted_provider_organization_id=p_provider_organization_id)
   and (
    (v_account_type='restaurant' and r.request_type='food_order')
    or (v_account_type='delivery_company' and r.request_type='delivery')
    or (v_account_type not in ('restaurant','delivery_company') and r.request_type not in ('food_order','delivery'))
   )
   and (
    (nullif(trim(coalesce(r.city,'')),'') is not null and nullif(trim(coalesce(v_city,'')),'') is not null
      and private.normalize_maaref_city(r.city)=private.normalize_maaref_city(v_city))
    or (nullif(trim(coalesce(r.city,'')),'') is not null and exists (
      select 1 from unnest(coalesce(v_service_areas,'{}'::text[])) a
      where length(trim(a))>=2 and (
       private.normalize_maaref_city(r.city)=private.normalize_maaref_city(a)
       or private.normalize_maaref_city(r.city) like '%'||private.normalize_maaref_city(a)||'%'
       or private.normalize_maaref_city(a) like '%'||private.normalize_maaref_city(r.city)||'%'
      )
    ))
    or exists (
      select 1 from unnest(coalesce(v_specialties,'{}'::text[])) s
      where length(trim(s))>=2 and (r.details ilike '%'||trim(s)||'%' or r.title ilike '%'||trim(s)||'%')
    )
   )
 order by
  case
   when private.normalize_maaref_city(r.city)=private.normalize_maaref_city(v_city) then 0
   when exists (
    select 1 from unnest(coalesce(v_service_areas,'{}'::text[])) a
    where length(trim(a))>=2 and (
     private.normalize_maaref_city(r.city)=private.normalize_maaref_city(a)
     or private.normalize_maaref_city(r.city) like '%'||private.normalize_maaref_city(a)||'%'
     or private.normalize_maaref_city(a) like '%'||private.normalize_maaref_city(r.city)||'%'
    )
   ) then 1
   else 2
  end,r.created_at desc
 limit 100;
end;
$function$;
