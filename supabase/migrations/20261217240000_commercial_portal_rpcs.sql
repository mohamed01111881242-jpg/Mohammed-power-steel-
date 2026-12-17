-- Commercial owner and reseller portal read APIs plus email-based onboarding.
-- All reads remain behind SECURITY DEFINER RPCs; no commercial table grants.

begin;

create or replace function public.commercial_owner_dashboard()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_result jsonb;
begin
  if not private.is_platform_admin() then
    raise exception 'platform owner permission required' using errcode = '42501';
  end if;

  select pg_catalog.jsonb_build_object(
    'resellers', coalesce((
      select pg_catalog.jsonb_agg(
        pg_catalog.jsonb_build_object(
          'id', r.id, 'owner_user_id', r.owner_user_id, 'legal_name', r.legal_name,
          'status', r.status, 'collection_mode', r.collection_mode,
          'contract_starts_at', r.contract_starts_at, 'contract_ends_at', r.contract_ends_at,
          'created_at', r.created_at,
          'grants', coalesce((
            select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
              'id', g.id, 'product_id', g.product_id, 'product_name', p.name,
              'product_code', p.code, 'product_status', p.lifecycle_status,
              'max_business_tenants', g.max_business_tenants,
              'max_discount_percent', g.max_discount_percent,
              'may_set_customer_price', g.may_set_customer_price,
              'valid_from', g.valid_from, 'valid_until', g.valid_until, 'revoked_at', g.revoked_at
            ) order by g.valid_from desc)
            from commercial.reseller_product_grants g
            join commercial.products p on p.id = g.product_id
            where g.reseller_id = r.id
          ), '[]'::jsonb),
          'tenant_count', (
            select count(*) from commercial.business_tenants t where t.reseller_id = r.id
          )
        ) order by r.created_at desc
      ) from commercial.resellers r
    ), '[]'::jsonb),
    'products', coalesce((
      select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
        'id', p.id, 'code', p.code, 'name', p.name, 'lifecycle_status', p.lifecycle_status,
        'plans', coalesce((
          select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
            'id', pp.id, 'code', pp.code, 'name', pp.name, 'price', pp.price,
            'currency', pp.currency, 'billing_period', pp.billing_period
          ) order by pp.price)
          from commercial.product_plans pp
          where pp.product_id = p.id and pp.is_active = true
        ), '[]'::jsonb)
      ) order by p.name)
      from commercial.products p
      where p.lifecycle_status <> 'retired'
    ), '[]'::jsonb)
  ) into v_result;

  return v_result;
end;
$$;

create or replace function public.commercial_reseller_dashboard()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_reseller_id uuid;
  v_result jsonb;
begin
  if auth.uid() is null then
    raise exception 'authentication required' using errcode = '42501';
  end if;

  select r.id into v_reseller_id
  from commercial.resellers r
  where r.owner_user_id = auth.uid()
  order by case r.status when 'active' then 0 when 'pending' then 1 when 'suspended' then 2 else 3 end,
           r.created_at desc
  limit 1;

  if v_reseller_id is null then
    raise exception 'no reseller account is linked to this user' using errcode = '42501';
  end if;

  select pg_catalog.jsonb_build_object(
    'reseller', (
      select pg_catalog.jsonb_build_object(
        'id', r.id, 'legal_name', r.legal_name, 'status', r.status,
        'collection_mode', r.collection_mode,
        'contract_starts_at', r.contract_starts_at, 'contract_ends_at', r.contract_ends_at
      ) from commercial.resellers r where r.id = v_reseller_id
    ),
    'grants', coalesce((
      select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
        'id', g.id, 'product_id', p.id, 'product_code', p.code,
        'product_name', p.name, 'product_status', p.lifecycle_status,
        'max_business_tenants', g.max_business_tenants,
        'max_discount_percent', g.max_discount_percent,
        'may_set_customer_price', g.may_set_customer_price,
        'valid_from', g.valid_from, 'valid_until', g.valid_until, 'revoked_at', g.revoked_at,
        'plans', coalesce((
          select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
            'id', pp.id, 'code', pp.code, 'name', pp.name,
            'price', pp.price, 'currency', pp.currency, 'billing_period', pp.billing_period
          ) order by pp.price)
          from commercial.product_plans pp
          where pp.product_id = p.id and pp.is_active = true
        ), '[]'::jsonb),
        'used_tenants', (
          select count(distinct l.tenant_id)
          from commercial.tenant_licenses l
          where l.reseller_id = v_reseller_id
            and l.product_id = p.id
            and l.status in ('pending','trialing','active','grace','suspended')
        )
      ) order by g.valid_from desc)
      from commercial.reseller_product_grants g
      join commercial.products p on p.id = g.product_id
      where g.reseller_id = v_reseller_id
    ), '[]'::jsonb),
    'tenants', coalesce((
      select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
        'tenant_id', t.id, 'display_name', t.display_name, 'tenant_status', t.status,
        'created_at', t.created_at,
        'licenses', coalesce((
          select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
            'license_id', l.id, 'product_id', l.product_id, 'product_name', p.name,
            'plan_id', l.plan_id, 'status', l.status, 'starts_at', l.starts_at,
            'ends_at', l.ends_at, 'grace_ends_at', l.grace_ends_at,
            'purchased_price', l.purchased_price, 'currency', l.currency,
            'collection_mode_snapshot', l.collection_mode_snapshot
          ) order by l.created_at desc)
          from commercial.tenant_licenses l
          join commercial.products p on p.id = l.product_id
          where l.tenant_id = t.id
        ), '[]'::jsonb)
      ) order by t.created_at desc)
      from commercial.business_tenants t
      where t.reseller_id = v_reseller_id
    ), '[]'::jsonb)
  ) into v_result;

  return v_result;
end;
$$;

create or replace function public.commercial_reseller_create_tenant_for_email(
  p_display_name text,
  p_tenant_owner_email text,
  p_product_id uuid,
  p_plan_id uuid,
  p_customer_price numeric,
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
  v_owner_user_id uuid;
begin
  if auth.uid() is null then
    raise exception 'authentication required' using errcode = '42501';
  end if;
  if p_tenant_owner_email is null or btrim(p_tenant_owner_email) = '' then
    raise exception 'enter a valid email for an existing Maaref account' using errcode = '22023';
  end if;

  select u.id into v_owner_user_id
  from auth.users u
  where lower(u.email) = lower(btrim(p_tenant_owner_email))
  limit 1;

  if v_owner_user_id is null then
    raise exception 'this email is not registered yet; ask the customer to create a Maaref account first' using errcode = '22023';
  end if;

  return query
  select x.tenant_id, x.license_id
  from public.commercial_reseller_create_tenant_with_license(
    p_display_name, v_owner_user_id, p_product_id, p_plan_id, p_customer_price,
    null, p_contact_phone, p_license_status, p_starts_at, p_ends_at, p_grace_ends_at
  ) x;
end;
$$;

create or replace function public.commercial_owner_create_reseller_for_email(
  p_owner_email text,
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
  v_owner_user_id uuid;
begin
  if not private.is_platform_admin() then
    raise exception 'platform owner permission required' using errcode = '42501';
  end if;
  if p_owner_email is null then
    raise exception 'owner email is required' using errcode = '22023';
  end if;

  select u.id into v_owner_user_id
  from auth.users u
  where lower(u.email) = lower(btrim(p_owner_email))
  limit 1;

  if v_owner_user_id is null then
    raise exception 'email is not registered; ask the reseller to create a Maaref account first' using errcode = '22023';
  end if;

  return public.commercial_owner_create_reseller(
    v_owner_user_id, p_legal_name, p_collection_mode,
    p_contract_starts_at, p_contract_ends_at
  );
end;
$$;

revoke all on function public.commercial_owner_dashboard() from public, anon, authenticated;
revoke all on function public.commercial_reseller_dashboard() from public, anon, authenticated;
revoke all on function public.commercial_reseller_create_tenant_for_email(text,text,uuid,uuid,numeric,text,text,timestamptz,timestamptz,timestamptz) from public, anon, authenticated;
revoke all on function public.commercial_owner_create_reseller_for_email(text,text,text,timestamptz,timestamptz) from public, anon, authenticated;

grant execute on function public.commercial_owner_dashboard() to authenticated;
grant execute on function public.commercial_reseller_dashboard() to authenticated;
grant execute on function public.commercial_reseller_create_tenant_for_email(text,text,uuid,uuid,numeric,text,text,timestamptz,timestamptz,timestamptz) to authenticated;
grant execute on function public.commercial_owner_create_reseller_for_email(text,text,text,timestamptz,timestamptz) to authenticated;

commit;
