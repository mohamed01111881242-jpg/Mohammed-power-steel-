-- A commercial license may be staged as pending, but cannot be trialing
-- or active until the tenant itself has been approved and activated.
create or replace function public.commercial_owner_issue_license(
  p_tenant_id uuid,
  p_product_id uuid,
  p_plan_id uuid,
  p_purchased_price numeric,
  p_status text default 'pending',
  p_starts_at timestamptz default null,
  p_ends_at timestamptz default null,
  p_grace_ends_at timestamptz default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_license_id uuid;
  v_currency text;
  v_source_type text;
  v_tenant_reseller_id uuid;
  v_collection_mode text;
  v_tenant_status text;
begin
  if not private.is_platform_admin() then
    raise exception 'platform owner permission required' using errcode='42501';
  end if;
  if p_purchased_price is null or p_purchased_price < 0
     or p_status not in ('pending','trialing','active') then
    raise exception 'invalid license price or initial status' using errcode='22023';
  end if;
  if p_ends_at is not null and p_starts_at is not null and p_ends_at <= p_starts_at then
    raise exception 'license end must be after start' using errcode='22023';
  end if;
  if p_grace_ends_at is not null and (p_ends_at is null or p_grace_ends_at < p_ends_at) then
    raise exception 'grace end must be on or after license end' using errcode='22023';
  end if;

  select t.source_type,t.reseller_id,t.status
    into v_source_type,v_tenant_reseller_id,v_tenant_status
  from commercial.business_tenants t
  where t.id=p_tenant_id
  for update;
  if not found then
    raise exception 'tenant not found' using errcode='22023';
  end if;
  if v_tenant_status='closed' then
    raise exception 'closed company cannot receive a new license' using errcode='22023';
  end if;
  if v_tenant_status is distinct from 'active' and p_status in ('trialing','active') then
    raise exception 'company must be active before issuing a trial or active license' using errcode='22023';
  end if;

  select pp.currency into v_currency
  from commercial.product_plans pp
  join commercial.products p on p.id=pp.product_id
  where pp.id=p_plan_id
    and pp.product_id=p_product_id
    and pp.is_active=true
    and p.lifecycle_status in ('pilot','available');
  if not found then
    raise exception 'active plan for a pilot or available product is required' using errcode='22023';
  end if;

  if v_source_type='reseller' then
    select r.collection_mode into v_collection_mode
    from commercial.resellers r
    where r.id=v_tenant_reseller_id and r.status='active'
      and (r.contract_starts_at is null or r.contract_starts_at<=now())
      and (r.contract_ends_at is null or r.contract_ends_at>now());
    if not found then
      raise exception 'tenant reseller is not active within its contract window' using errcode='22023';
    end if;
    if not exists(
      select 1 from commercial.reseller_product_grants g
      where g.reseller_id=v_tenant_reseller_id
        and g.product_id=p_product_id
        and g.valid_from<=now()
        and (g.valid_until is null or g.valid_until>now())
        and g.revoked_at is null
    ) then
      raise exception 'reseller has no effective grant for this product' using errcode='42501';
    end if;
  else
    v_collection_mode:='direct';
  end if;

  insert into commercial.tenant_licenses(
    tenant_id,product_id,plan_id,reseller_id,status,
    starts_at,ends_at,grace_ends_at,currency,purchased_price,
    collection_mode_snapshot,contract_snapshot,created_by
  ) values (
    p_tenant_id,p_product_id,p_plan_id,v_tenant_reseller_id,p_status,
    p_starts_at,p_ends_at,p_grace_ends_at,v_currency,p_purchased_price,
    v_collection_mode,
    jsonb_build_object(
      'source_type',v_source_type,
      'collection_mode_snapshot',v_collection_mode,
      'product_id',p_product_id,
      'plan_id',p_plan_id
    ),
    auth.uid()
  )
  returning id into v_license_id;

  insert into commercial.license_entitlements(
    license_id,entitlement_key,entitlement_value,source_plan_entitlement_id
  )
  select v_license_id,pe.entitlement_key,pe.entitlement_value,pe.id
  from commercial.plan_entitlements pe
  where pe.plan_id=p_plan_id;

  return v_license_id;
end;
$function$;

revoke all on function public.commercial_owner_issue_license(uuid,uuid,uuid,numeric,text,timestamptz,timestamptz,timestamptz) from public,anon;
grant execute on function public.commercial_owner_issue_license(uuid,uuid,uuid,numeric,text,timestamptz,timestamptz,timestamptz) to authenticated;
