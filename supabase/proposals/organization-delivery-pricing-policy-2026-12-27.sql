-- PROPOSAL ONLY: organization-scoped delivery pricing policy.
-- Apply only after the full disposable migration replay; never push directly to hosted production.
-- Monetary values are integer piastres (100 piastres = EGP 1).

create table if not exists public.organization_delivery_pricing_policies (
  organization_id uuid primary key references public.organizations(id) on delete cascade,
  enabled boolean not null default false,
  currency text not null default 'EGP' check (currency='EGP'),
  base_fee_piasters integer not null default 0 check (base_fee_piasters between 0 and 100000000),
  included_km numeric(8,3) not null default 0 check (included_km between 0 and 500),
  per_extra_km_piasters integer not null default 0 check (per_extra_km_piasters between 0 and 100000000),
  minimum_fee_piasters integer not null default 0 check (minimum_fee_piasters between 0 and 100000000),
  maximum_fee_piasters integer check (maximum_fee_piasters between 0 and 100000000),
  maximum_distance_km numeric(8,3) not null default 25 check (maximum_distance_km between 0.001 and 500),
  policy_version integer not null default 1 check (policy_version > 0),
  updated_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint organization_delivery_pricing_fee_bounds
    check (maximum_fee_piasters is null or maximum_fee_piasters >= minimum_fee_piasters)
);

alter table public.organization_delivery_pricing_policies enable row level security;
drop policy if exists organization_delivery_pricing_manager_read
  on public.organization_delivery_pricing_policies;
create policy organization_delivery_pricing_manager_read
  on public.organization_delivery_pricing_policies
  for select to authenticated
  using (private.has_org_role(organization_id,array['owner','admin','manager']));

revoke all on public.organization_delivery_pricing_policies from public, anon, authenticated;
grant select on public.organization_delivery_pricing_policies to authenticated, service_role;

create or replace function public.get_organization_delivery_pricing_policy(
  p_organization_id uuid
)
returns table(
  organization_id uuid,
  enabled boolean,
  currency text,
  base_fee_piasters integer,
  included_km numeric,
  per_extra_km_piasters integer,
  minimum_fee_piasters integer,
  maximum_fee_piasters integer,
  maximum_distance_km numeric,
  policy_version integer,
  updated_at timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if (select auth.uid()) is null
     or not private.has_org_role(p_organization_id,array['owner','admin','manager']) then
    raise exception 'Organization delivery pricing access required' using errcode='42501';
  end if;
  return query
  select p.organization_id,p.enabled,p.currency,p.base_fee_piasters,p.included_km,
    p.per_extra_km_piasters,p.minimum_fee_piasters,p.maximum_fee_piasters,
    p.maximum_distance_km,p.policy_version,p.updated_at
  from public.organization_delivery_pricing_policies p
  where p.organization_id=p_organization_id;
end;
$function$;

create or replace function public.save_organization_delivery_pricing_policy(
  p_organization_id uuid,
  p_enabled boolean,
  p_base_fee_piasters integer,
  p_included_km numeric,
  p_per_extra_km_piasters integer,
  p_minimum_fee_piasters integer,
  p_maximum_fee_piasters integer,
  p_maximum_distance_km numeric
)
returns integer
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_account_type text;
  v_version integer;
begin
  if (select auth.uid()) is null
     or not private.has_org_role(p_organization_id,array['owner','admin','manager']) then
    raise exception 'Organization delivery pricing management required' using errcode='42501';
  end if;

  select o.account_type into v_account_type
  from public.organizations o where o.id=p_organization_id;
  if v_account_type not in ('restaurant','delivery_company') then
    raise exception 'Delivery pricing can only be configured for a restaurant or delivery company' using errcode='22023';
  end if;

  if p_enabled is null
     or p_base_fee_piasters is null or p_base_fee_piasters not between 0 and 100000000
     or p_included_km is null or p_included_km not between 0 and 500
     or p_per_extra_km_piasters is null or p_per_extra_km_piasters not between 0 and 100000000
     or p_minimum_fee_piasters is null or p_minimum_fee_piasters not between 0 and 100000000
     or (p_maximum_fee_piasters is not null and p_maximum_fee_piasters not between p_minimum_fee_piasters and 100000000)
     or p_maximum_distance_km is null or p_maximum_distance_km not between 0.001 and 500 then
    raise exception 'Delivery pricing values are outside the allowed bounds' using errcode='22023';
  end if;

  insert into public.organization_delivery_pricing_policies(
    organization_id,enabled,base_fee_piasters,included_km,per_extra_km_piasters,
    minimum_fee_piasters,maximum_fee_piasters,maximum_distance_km,policy_version,updated_by,updated_at
  ) values (
    p_organization_id,p_enabled,p_base_fee_piasters,p_included_km,p_per_extra_km_piasters,
    p_minimum_fee_piasters,p_maximum_fee_piasters,p_maximum_distance_km,1,(select auth.uid()),now()
  )
  on conflict(organization_id) do update set
    enabled=excluded.enabled,
    base_fee_piasters=excluded.base_fee_piasters,
    included_km=excluded.included_km,
    per_extra_km_piasters=excluded.per_extra_km_piasters,
    minimum_fee_piasters=excluded.minimum_fee_piasters,
    maximum_fee_piasters=excluded.maximum_fee_piasters,
    maximum_distance_km=excluded.maximum_distance_km,
    policy_version=public.organization_delivery_pricing_policies.policy_version+1,
    updated_by=(select auth.uid()),
    updated_at=now()
  returning policy_version into v_version;

  return v_version;
end;
$function$;

revoke all on function public.get_organization_delivery_pricing_policy(uuid) from public,anon;
grant execute on function public.get_organization_delivery_pricing_policy(uuid) to authenticated;
revoke all on function public.save_organization_delivery_pricing_policy(uuid,boolean,integer,numeric,integer,integer,integer,numeric) from public,anon;
grant execute on function public.save_organization_delivery_pricing_policy(uuid,boolean,integer,numeric,integer,integer,integer,numeric) to authenticated;
