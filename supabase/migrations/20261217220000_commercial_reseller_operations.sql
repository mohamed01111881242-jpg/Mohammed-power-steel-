-- Reseller lifecycle controls and atomic reseller tenant onboarding.
-- Feature branch only. Do not apply to production before isolated PostgreSQL/RLS tests.

begin;

create or replace function public.commercial_owner_set_reseller_status(
  p_reseller_id uuid,
  p_status text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_current_status text;
begin
  if not private.is_platform_admin() then
    raise exception 'platform owner permission required' using errcode = '42501';
  end if;
  if p_status not in ('active','suspended','terminated') then
    raise exception 'invalid reseller status transition' using errcode = '22023';
  end if;

  select r.status into v_current_status
  from commercial.resellers r
  where r.id = p_reseller_id
  for update;

  if not found then
    raise exception 'reseller not found' using errcode = '22023';
  end if;
  if v_current_status = 'terminated' and p_status <> 'terminated' then
    raise exception 'terminated reseller cannot be reactivated; create a new contract' using errcode = '22023';
  end if;
  if p_status = 'active' and exists (
    select 1 from commercial.resellers r
    where r.id = p_reseller_id
      and ((r.contract_starts_at is not null and r.contract_starts_at > now())
        or (r.contract_ends_at is not null and r.contract_ends_at <= now()))
  ) then
    raise exception 'reseller contract is outside its active window' using errcode = '22023';
  end if;

  update commercial.resellers
  set status = p_status, updated_at = now()
  where id = p_reseller_id;
end;
$$;

create or replace function public.commercial_owner_set_reseller_collection_mode(
  p_reseller_id uuid,
  p_collection_mode text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not private.is_platform_admin() then
    raise exception 'platform owner permission required' using errcode = '42501';
  end if;
  if p_collection_mode not in ('central','reseller') then
    raise exception 'invalid collection mode' using errcode = '22023';
  end if;
  update commercial.resellers
  set collection_mode = p_collection_mode, updated_at = now()
  where id = p_reseller_id
    and status <> 'terminated';
  if not found then
    raise exception 'reseller not found or terminated' using errcode = '22023';
  end if;
  -- Existing licenses retain their collection_mode_snapshot unchanged.
end;
$$;

create or replace function public.commercial_reseller_create_tenant_with_license(
  p_display_name text,
  p_tenant_owner_user_id uuid,
  p_product_id uuid,
  p_plan_id uuid,
  p_customer_price numeric,
  p_contact_email text default null,
  p_contact_phone text default null,
  p_license_status text default 'pending',
  p_starts_at timestamptz default now(),
  p_ends_at timestamptz default null,
  p_grace_ends_at timestamptz default null
)
returns table(tenant_id uuid, license_id uuid)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_reseller_id uuid;
  v_collection_mode text;
  v_grant_id uuid;
  v_max_tenants integer;
  v_max_discount numeric;
  v_may_set_price boolean;
  v_base_price numeric;
  v_currency text;
  v_used_tenants bigint;
  v_tenant_id uuid;
  v_license_id uuid;
  v_discount numeric;
begin
  if auth.uid() is null then
    raise exception 'authentication required' using errcode = '42501';
  end if;
  if p_tenant_owner_user_id is null
     or char_length(btrim(coalesce(p_display_name,''))) not between 2 and 180
     or p_product_id is null or p_plan_id is null
     or p_customer_price is null or p_customer_price < 0 then
    raise exception 'valid tenant, owner, product, plan and customer price are required' using errcode = '22023';
  end if;
  if p_license_status not in ('pending','trialing','active') then
    raise exception 'invalid initial license status' using errcode = '22023';
  end if;
  if p_ends_at is not null and p_starts_at is not null and p_ends_at <= p_starts_at then
    raise exception 'license end must be after start' using errcode = '22023';
  end if;
  if p_grace_ends_at is not null and (p_ends_at is null or p_grace_ends_at < p_ends_at) then
    raise exception 'grace end must be on or after license end' using errcode = '22023';
  end if;

  select r.id, r.collection_mode
    into v_reseller_id, v_collection_mode
  from commercial.resellers r
  where r.owner_user_id = auth.uid()
    and r.status = 'active'
    and (r.contract_starts_at is null or r.contract_starts_at <= now())
    and (r.contract_ends_at is null or r.contract_ends_at > now())
  for update;

  if not found then
    raise exception 'no active reseller contract for current user' using errcode = '42501';
  end if;

  -- Serialize quota checks for this reseller/product to prevent concurrent over-issuance.
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_reseller_id::text || ':' || p_product_id::text, 0)
  );

  select g.id, g.max_business_tenants, g.max_discount_percent, g.may_set_customer_price
    into v_grant_id, v_max_tenants, v_max_discount, v_may_set_price
  from commercial.reseller_product_grants g
  where g.reseller_id = v_reseller_id
    and g.product_id = p_product_id
    and g.valid_from <= now()
    and (g.valid_until is null or g.valid_until > now())
  order by g.valid_from desc
  limit 1;

  if not found then
    raise exception 'no effective product grant' using errcode = '42501';
  end if;

  select pp.price, pp.currency
    into v_base_price, v_currency
  from commercial.product_plans pp
  join commercial.products p on p.id = pp.product_id
  where pp.id = p_plan_id
    and pp.product_id = p_product_id
    and pp.is_active = true
    and p.lifecycle_status in ('pilot','available');

  if not found then
    raise exception 'active plan for a pilot or available product is required' using errcode = '22023';
  end if;

  if v_may_set_price then
    if p_customer_price > v_base_price then
      raise exception 'customer price cannot exceed the published plan price' using errcode = '22023';
    end if;
    v_discount := case when v_base_price = 0 then 0
      else ((v_base_price - p_customer_price) / v_base_price) * 100 end;
    if v_discount > v_max_discount then
      raise exception 'requested discount exceeds reseller grant ceiling' using errcode = '42501';
    end if;
  else
    if p_customer_price <> v_base_price then
      raise exception 'reseller is not authorized to set a customer price' using errcode = '42501';
    end if;
    v_discount := 0;
  end if;

  select count(distinct l.tenant_id)
    into v_used_tenants
  from commercial.tenant_licenses l
  where l.reseller_id = v_reseller_id
    and l.product_id = p_product_id
    and l.status in ('pending','trialing','active','grace','suspended');

  if v_used_tenants >= v_max_tenants then
    raise exception 'reseller product tenant quota reached' using errcode = '42501';
  end if;

  if exists (
    select 1
    from commercial.tenant_licenses l
    where l.tenant_id in (
      select t.id from commercial.business_tenants t
      where t.created_by = auth.uid() and t.reseller_id = v_reseller_id
    )
      and l.product_id = p_product_id
      and l.status in ('pending','trialing','active','grace','suspended')
      and l.tenant_id in (
        select t.id from commercial.business_tenants t
        where t.display_name = btrim(p_display_name) and t.reseller_id = v_reseller_id
      )
  ) then
    raise exception 'tenant already has an effective license for this product' using errcode = '23505';
  end if;

  insert into commercial.business_tenants(
    display_name, source_type, reseller_id, created_by, status,
    contact_email, contact_phone
  )
  values (
    btrim(p_display_name), 'reseller', v_reseller_id, auth.uid(),
    case when p_license_status in ('trialing','active') then 'active' else 'pending' end,
    nullif(btrim(coalesce(p_contact_email,'')), ''),
    nullif(btrim(coalesce(p_contact_phone,'')), '')
  )
  returning id into v_tenant_id;

  insert into commercial.tenant_memberships(
    tenant_id, user_id, member_role, membership_status, invited_by, activated_at
  )
  values (
    v_tenant_id, p_tenant_owner_user_id, 'owner', 'active', auth.uid(), now()
  );

  insert into commercial.tenant_licenses(
    tenant_id, product_id, plan_id, reseller_id, status,
    starts_at, ends_at, grace_ends_at, currency, purchased_price,
    collection_mode_snapshot, contract_snapshot, created_by
  )
  values (
    v_tenant_id, p_product_id, p_plan_id, v_reseller_id, p_license_status,
    p_starts_at, p_ends_at, p_grace_ends_at, v_currency, p_customer_price,
    v_collection_mode,
    pg_catalog.jsonb_build_object(
      'source_type','reseller',
      'reseller_id',v_reseller_id,
      'grant_id',v_grant_id,
      'collection_mode_snapshot',v_collection_mode,
      'product_id',p_product_id,
      'plan_id',p_plan_id,
      'published_plan_price',v_base_price,
      'customer_price',p_customer_price,
      'discount_percent',v_discount,
      'max_discount_percent',v_max_discount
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

  return query select v_tenant_id, v_license_id;
end;
$$;

revoke all on function public.commercial_owner_set_reseller_status(uuid,text) from public, anon, authenticated;
revoke all on function public.commercial_owner_set_reseller_collection_mode(uuid,text) from public, anon, authenticated;
revoke all on function public.commercial_reseller_create_tenant_with_license(text,uuid,uuid,uuid,numeric,text,text,text,timestamptz,timestamptz,timestamptz) from public, anon, authenticated;

grant execute on function public.commercial_owner_set_reseller_status(uuid,text) to authenticated;
grant execute on function public.commercial_owner_set_reseller_collection_mode(uuid,text) to authenticated;
grant execute on function public.commercial_reseller_create_tenant_with_license(text,uuid,uuid,uuid,numeric,text,text,text,timestamptz,timestamptz,timestamptz) to authenticated;

commit;
