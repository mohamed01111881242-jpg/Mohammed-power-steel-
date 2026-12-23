-- Harden owner license issuance: only pending tenants may receive pending licenses;
-- active/trialing/grace use requires an active tenant. Preserve immutable commercial terms.
-- Feature branch only. Test on isolated PostgreSQL before any production rollout.
begin;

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
as $$
declare
  v_license_id uuid;
  v_currency text;
  v_source_type text;
  v_tenant_reseller_id uuid;
  v_tenant_status text;
  v_collection_mode text;
  v_plan_code text;
  v_plan_name text;
  v_plan_price numeric;
  v_billing_period text;
  v_plan_terms jsonb;
  v_product_code text;
  v_product_lifecycle text;
  v_reseller_grant_id uuid;
  v_reseller_max_tenants integer;
  v_reseller_used_tenants bigint;
  v_contract_snapshot jsonb;
begin
  if not private.is_platform_admin() then
    raise exception 'platform owner permission required' using errcode = '42501';
  end if;
  if p_tenant_id is null or p_product_id is null or p_plan_id is null
     or p_purchased_price is null or p_purchased_price < 0
     or p_status is null or p_status not in ('pending','trialing','active') then
    raise exception 'valid tenant, product, plan, price and initial status are required' using errcode = '22023';
  end if;
  if p_ends_at is not null and p_starts_at is not null and p_ends_at <= p_starts_at then
    raise exception 'license end must be after start' using errcode = '22023';
  end if;
  if p_grace_ends_at is not null and (p_ends_at is null or p_grace_ends_at < p_ends_at) then
    raise exception 'grace end must be on or after license end' using errcode = '22023';
  end if;

  select t.source_type, t.reseller_id, t.status
    into v_source_type, v_tenant_reseller_id, v_tenant_status
  from commercial.business_tenants t
  where t.id = p_tenant_id
  for update;
  if not found then
    raise exception 'tenant not found' using errcode = '22023';
  end if;
  if v_tenant_status not in ('pending','active') then
    raise exception 'company must be pending or active before license issuance' using errcode = '22023';
  end if;
  if v_tenant_status = 'pending' and p_status <> 'pending' then
    raise exception 'pending company can receive only a pending license' using errcode = '22023';
  end if;

  select pp.currency, pp.code, pp.name, pp.price, pp.billing_period, pp.terms_snapshot,
         p.code, p.lifecycle_status
    into v_currency, v_plan_code, v_plan_name, v_plan_price, v_billing_period, v_plan_terms,
         v_product_code, v_product_lifecycle
  from commercial.product_plans pp
  join commercial.products p on p.id = pp.product_id
  where pp.id = p_plan_id
    and pp.product_id = p_product_id
    and pp.is_active = true
    and p.lifecycle_status in ('pilot','available')
  for update of pp, p;
  if not found then
    raise exception 'active plan for a pilot or available product is required' using errcode = '22023';
  end if;

  if v_source_type = 'reseller' then
    select r.collection_mode into v_collection_mode
    from commercial.resellers r
    where r.id = v_tenant_reseller_id and r.status = 'active'
      and (r.contract_starts_at is null or r.contract_starts_at <= now())
      and (r.contract_ends_at is null or r.contract_ends_at > now())
    for update;
    if not found then
      raise exception 'tenant reseller is not active within its contract window' using errcode = '22023';
    end if;
    -- Serialize owner-issued licenses with reseller self-service onboarding so the
    -- same grant quota cannot be exceeded through concurrent paths.
    perform pg_catalog.pg_advisory_xact_lock(
      pg_catalog.hashtextextended(v_tenant_reseller_id::text || ':' || p_product_id::text, 0)
    );

    select g.id, g.max_business_tenants
      into v_reseller_grant_id, v_reseller_max_tenants
    from commercial.reseller_product_grants g
    where g.reseller_id = v_tenant_reseller_id
      and g.product_id = p_product_id
      and g.valid_from <= now()
      and (g.valid_until is null or g.valid_until > now())
      and g.revoked_at is null
    order by g.valid_from desc
    limit 1
    for share;
    if not found then
      raise exception 'reseller has no effective grant for this product' using errcode = '42501';
    end if;

    select count(distinct l.tenant_id)
      into v_reseller_used_tenants
    from commercial.tenant_licenses l
    where l.reseller_id = v_tenant_reseller_id
      and l.product_id = p_product_id
      and l.status in ('pending','trialing','active','grace','suspended');

    if not exists (
      select 1 from commercial.tenant_licenses l
      where l.tenant_id = p_tenant_id
        and l.reseller_id = v_tenant_reseller_id
        and l.product_id = p_product_id
        and l.status in ('pending','trialing','active','grace','suspended')
    ) and v_reseller_used_tenants >= coalesce(v_reseller_max_tenants, 0) then
      raise exception 'reseller product tenant quota reached' using errcode = '42501';
    end if;
  else
    v_collection_mode := 'direct';
  end if;

  v_contract_snapshot := coalesce(v_plan_terms, '{}'::jsonb) || jsonb_build_object(
    'contract_snapshot_version', 1,
    'source_type', v_source_type,
    'collection_mode_snapshot', v_collection_mode,
    'reseller_id', v_tenant_reseller_id,
    'tenant_status_at_issue', v_tenant_status,
    'product_id', p_product_id,
    'product_code', v_product_code,
    'product_lifecycle_at_issue', v_product_lifecycle,
    'plan_id', p_plan_id,
    'plan_code', v_plan_code,
    'plan_name', v_plan_name,
    'plan_list_price', v_plan_price,
    'plan_currency', v_currency,
    'billing_period', v_billing_period,
    'purchased_price', p_purchased_price,
    'starts_at', p_starts_at,
    'ends_at', p_ends_at,
    'grace_ends_at', p_grace_ends_at
  );

  insert into commercial.tenant_licenses(
    tenant_id, product_id, plan_id, reseller_id, status,
    starts_at, ends_at, grace_ends_at, currency, purchased_price,
    collection_mode_snapshot, contract_snapshot, created_by
  )
  values (
    p_tenant_id, p_product_id, p_plan_id, v_tenant_reseller_id, p_status,
    p_starts_at, p_ends_at, p_grace_ends_at, v_currency, p_purchased_price,
    v_collection_mode, v_contract_snapshot, auth.uid()
  )
  returning id into v_license_id;

  insert into commercial.license_entitlements(
    license_id, entitlement_key, entitlement_value, source_plan_entitlement_id
  )
  select v_license_id, pe.entitlement_key, pe.entitlement_value, pe.id
  from commercial.plan_entitlements pe
  where pe.plan_id = p_plan_id;

  insert into commercial.audit_log(actor_user_id, action, entity_table, entity_id, metadata)
  values (
    auth.uid(), 'license_issued', 'tenant_licenses', v_license_id,
    jsonb_build_object(
      'tenant_id', p_tenant_id,
      'product_id', p_product_id,
      'plan_id', p_plan_id,
      'reseller_grant_id', v_reseller_grant_id,
      'status', p_status,
      'currency', v_currency,
      'purchased_price', p_purchased_price,
      'contract_snapshot_version', 1
    )
  );

  return v_license_id;
end;
$$;

-- Keep the historical one-argument RPC callable, but route it through the
-- audited implementation so revoked_by and the audit log are always populated.
create or replace function public.commercial_owner_revoke_reseller_product_grant(
  p_grant_id uuid
)
returns void
language plpgsql
security definer
set search_path = ''
as $
begin
  perform public.commercial_owner_revoke_reseller_product_grant(
    p_grant_id,
    'Revoked through legacy compatibility endpoint'
  );
end;
$;

revoke all on function public.commercial_owner_revoke_reseller_product_grant(uuid) from public, anon, authenticated;
grant execute on function public.commercial_owner_revoke_reseller_product_grant(uuid) to authenticated;

revoke all on function public.commercial_owner_issue_license(uuid,uuid,uuid,numeric,text,timestamptz,timestamptz,timestamptz) from public, anon, authenticated;
grant execute on function public.commercial_owner_issue_license(uuid,uuid,uuid,numeric,text,timestamptz,timestamptz,timestamptz) to authenticated;

commit;
