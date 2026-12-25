create or replace function public.get_delivery_pricing_rules(p_organization_id uuid default null)
returns table(
  pricing_rule_id uuid,
  organization_id uuid,
  trip_type text,
  base_fee_egp numeric,
  price_per_km_egp numeric,
  minimum_fee_egp numeric,
  is_active boolean,
  effective_from timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if p_organization_id is null then
    if not private.is_platform_admin() then
      raise exception 'Platform administrator access required' using errcode='42501';
    end if;
  elsif not private.has_org_role(p_organization_id,array['owner','admin','manager'])
    or not exists(select 1 from public.organizations where id=p_organization_id and account_type='delivery_company') then
    raise exception 'Delivery company manager access required' using errcode='42501';
  end if;

  return query
  select r.id,r.organization_id,r.trip_type,r.base_fee_egp,r.price_per_km_egp,
         r.minimum_fee_egp,r.is_active,r.effective_from
  from public.delivery_pricing_rules r
  where r.is_active
    and (r.organization_id is not distinct from p_organization_id
      or (p_organization_id is not null and r.organization_id is null))
  order by (r.organization_id is not null) desc,r.trip_type,r.effective_from desc;
end;
$function$;

revoke all on function public.get_delivery_pricing_rules(uuid) from public,anon;
grant execute on function public.get_delivery_pricing_rules(uuid) to authenticated;