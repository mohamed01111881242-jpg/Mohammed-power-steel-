-- Owner-controlled commercial operations RPCs.
-- Feature branch only. Never apply to production without isolated RLS/RPC tests.
-- Functions are exposed through public RPCs, but execute is restricted to authenticated
-- and every function checks the existing platform-owner helper internally.

begin;

create or replace function public.commercial_owner_create_reseller(
  p_owner_user_id uuid,
  p_legal_name text,
  p_collection_mode text,
  p_contract_starts_at timestamptz default null,
  p_contract_ends_at timestamptz default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id uuid;
begin
  if not private.is_platform_admin() then
    raise exception 'platform owner permission required' using errcode = '42501';
  end if;
  if p_owner_user_id is null or char_length(btrim(coalesce(p_legal_name,''))) not between 2 and 180 then
    raise exception 'valid reseller owner and legal name are required' using errcode = '22023';
  end if;
  if p_collection_mode not in ('central','reseller') then
    raise exception 'invalid collection mode' using errcode = '22023';
  end if;
  if p_contract_ends_at is not null and p_contract_starts_at is not null
     and p_contract_ends_at <= p_contract_starts_at then
    raise exception 'contract end must be after contract start' using errcode = '22023';
  end if;

  insert into commercial.resellers(
    owner_user_id, legal_name, status, collection_mode,
    contract_starts_at, contract_ends_at
  )
  values (
    p_owner_user_id, btrim(p_legal_name), 'pending', p_collection_mode,
    p_contract_starts_at, p_contract_ends_at
  )
  returning id into v_id;

  return v_id;
end;
$$;

create or replace function public.commercial_owner_grant_reseller_product(
  p_reseller_id uuid,
  p_product_id uuid,
  p_max_business_tenants integer,
  p_max_discount_percent numeric,
  p_may_set_customer_price boolean,
  p_valid_from timestamptz default now(),
  p_valid_until timestamptz default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id uuid;
begin
  if not private.is_platform_admin() then
    raise exception 'platform owner permission required' using errcode = '42501';
  end if;
  if p_max_business_tenants is null or p_max_business_tenants < 0
     or p_max_discount_percent is null or p_max_discount_percent not between 0 and 100
     or p_valid_from is null
     or (p_valid_until is not null and p_valid_until <= p_valid_from) then
    raise exception 'invalid reseller grant limits or validity window' using errcode = '22023';
  end if;
  if not exists (
    select 1 from commercial.resellers r
    where r.id = p_reseller_id and r.status <> 'terminated'
  ) then
    raise exception 'reseller not found or terminated' using errcode = '22023';
  end if;
  if not exists (
    select 1 from commercial.products p
    where p.id = p_product_id and p.lifecycle_status <> 'retired'
  ) then
    raise exception 'product not found or retired' using errcode = '22023';
  end if;

  insert into commercial.reseller_product_grants(
    reseller_id, product_id, max_business_tenants, max_discount_percent,
    may_set_customer_price, valid_from, valid_until, granted_by
  )
  values (
    p_reseller_id, p_product_id, p_max_business_tenants, p_max_discount_percent,
    coalesce(p_may_set_customer_price,false), p_valid_from, p_valid_until, auth.uid()
  )
  returning id into v_id;

  return v_id;
end;
$$;

create or replace function public.commercial_owner_create_tenant(
  p_display_name text,
  p_source_type text,
  p_tenant_owner_user_id uuid,
  p_reseller_id uuid default null,
  p_contact_email text default null,
  p_contact_phone text default null,
  p_mapped_organization_id uuid default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_tenant_id uuid;
begin
  if not private.is_platform_admin() then
    raise exception 'platform owner permission required' using errcode = '42501';
  end if;
  if char_length(btrim(coalesce(p_display_name,''))) not between 2 and 180
     or p_tenant_owner_user_id is null then
    raise exception 'valid tenant name and owner user are required' using errcode = '22023';
  end if;
  if p_source_type not in ('direct','reseller') then
    raise exception 'invalid tenant source type' using errcode = '22023';
  end if;
  if (p_source_type = 'direct' and p_reseller_id is not null)
     or (p_source_type = 'reseller' and p_reseller_id is null) then
    raise exception 'tenant source and reseller assignment do not match' using errcode = '22023';
  end if;
  if p_reseller_id is not null and not exists (
    select 1 from commercial.resellers r
    where r.id = p_reseller_id and r.status = 'active'
      and (r.contract_starts_at is null or r.contract_starts_at <= now())
      and (r.contract_ends_at is null or r.contract_ends_at > now())
  ) then
    raise exception 'reseller is not active within its contract window' using errcode = '22023';
  end if;

  insert into commercial.business_tenants(
    display_name, source_type, reseller_id, created_by, status,
    contact_email, contact_phone, mapped_organization_id
  )
  values (
    btrim(p_display_name), p_source_type, p_reseller_id, auth.uid(), 'pending',
    nullif(btrim(coalesce(p_contact_email,'')), ''),
    nullif(btrim(coalesce(p_contact_phone,'')), ''),
    p_mapped_organization_id
  )
  returning id into v_tenant_id;

  insert into commercial.tenant_memberships(
    tenant_id, user_id, member_role, membership_status, invited_by, activated_at
  )
  values (v_tenant_id, p_tenant_owner_user_id, 'owner', 'active', auth.uid(), now());

  return v_tenant_id;
end;
$$;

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
  v_collection_mode text;
begin
  if not private.is_platform_admin() then
    raise exception 'platform owner permission required' using errcode = '42501';
  end if;
  if p_purchased_price is null or p_purchased_price < 0
     or p_status not in ('pending','trialing','active') then
    raise exception 'invalid license price or initial status' using errcode = '22023';
  end if;
  if p_ends_at is not null and p_starts_at is not null and p_ends_at <= p_starts_at then
    raise exception 'license end must be after start' using errcode = '22023';
  end if;
  if p_grace_ends_at is not null and (p_ends_at is null or p_grace_ends_at < p_ends_at) then
    raise exception 'grace end must be on or after license end' using errcode = '22023';
  end if;

  select t.source_type, t.reseller_id
    into v_source_type, v_tenant_reseller_id
  from commercial.business_tenants t
  where t.id = p_tenant_id;
  if not found then
    raise exception 'tenant not found' using errcode = '22023';
  end if;

  select pp.currency into v_currency
  from commercial.product_plans pp
  join commercial.products p on p.id = pp.product_id
  where pp.id = p_plan_id
    and pp.product_id = p_product_id
    and pp.is_active = true
    and p.lifecycle_status in ('pilot','available');
  if not found then
    raise exception 'active plan for a pilot or available product is required' using errcode = '22023';
  end if;

  if v_source_type = 'reseller' then
    select r.collection_mode into v_collection_mode
    from commercial.resellers r
    where r.id = v_tenant_reseller_id and r.status = 'active'
      and (r.contract_starts_at is null or r.contract_starts_at <= now())
      and (r.contract_ends_at is null or r.contract_ends_at > now());
    if not found then
      raise exception 'tenant reseller is not active within its contract window' using errcode = '22023';
    end if;
    if not exists (
      select 1 from commercial.reseller_product_grants g
      where g.reseller_id = v_tenant_reseller_id
        and g.product_id = p_product_id
        and g.valid_from <= now()
        and (g.valid_until is null or g.valid_until > now())
    ) then
      raise exception 'reseller has no effective grant for this product' using errcode = '42501';
    end if;
  else
    v_collection_mode := 'direct';
  end if;

  insert into commercial.tenant_licenses(
    tenant_id, product_id, plan_id, reseller_id, status,
    starts_at, ends_at, grace_ends_at, currency, purchased_price,
    collection_mode_snapshot, contract_snapshot, created_by
  )
  values (
    p_tenant_id, p_product_id, p_plan_id, v_tenant_reseller_id, p_status,
    p_starts_at, p_ends_at, p_grace_ends_at, v_currency, p_purchased_price,
    v_collection_mode,
    jsonb_build_object(
      'source_type', v_source_type,
      'collection_mode_snapshot', v_collection_mode,
      'product_id', p_product_id,
      'plan_id', p_plan_id
    ),
    auth.uid()
  )
  returning id into v_license_id;

  insert into commercial.license_entitlements(
    license_id, entitlement_key, entitlement_value, source_plan_entitlement_id
  )
  select v_license_id, pe.entitlement_key, pe.entitlement_value, pe.id
  from commercial.plan_entitlements pe
  where pe.plan_id = p_plan_id;

  return v_license_id;
end;
$$;

revoke all on function public.commercial_owner_create_reseller(uuid,text,text,timestamptz,timestamptz) from public, anon, authenticated;
revoke all on function public.commercial_owner_grant_reseller_product(uuid,uuid,integer,numeric,boolean,timestamptz,timestamptz) from public, anon, authenticated;
revoke all on function public.commercial_owner_create_tenant(text,text,uuid,uuid,text,text,uuid) from public, anon, authenticated;
revoke all on function public.commercial_owner_issue_license(uuid,uuid,uuid,numeric,text,timestamptz,timestamptz,timestamptz) from public, anon, authenticated;

grant execute on function public.commercial_owner_create_reseller(uuid,text,text,timestamptz,timestamptz) to authenticated;
grant execute on function public.commercial_owner_grant_reseller_product(uuid,uuid,integer,numeric,boolean,timestamptz,timestamptz) to authenticated;
grant execute on function public.commercial_owner_create_tenant(text,text,uuid,uuid,text,text,uuid) to authenticated;
grant execute on function public.commercial_owner_issue_license(uuid,uuid,uuid,numeric,text,timestamptz,timestamptz,timestamptz) to authenticated;

commit;
