-- Owner-managed product and plan catalog controls.
-- Feature branch only. Requires isolated database tests before any deployment.

begin;

create or replace function public.commercial_owner_create_product(
  p_code text,
  p_name text,
  p_description text default '',
  p_product_kind text default 'module',
  p_lifecycle_status text default 'planned',
  p_version text default '1.0.0'
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare v_id uuid;
begin
  if not private.is_platform_admin() then
    raise exception 'platform owner permission required' using errcode = '42501';
  end if;
  if p_code is null or p_code !~ '^[a-z][a-z0-9_]{1,63}$'
     or pg_catalog.char_length(pg_catalog.btrim(coalesce(p_name,''))) not between 2 and 120
     or p_product_kind is null or p_product_kind not in ('platform','module','standalone','bundle','integration')
     or p_lifecycle_status is null or p_lifecycle_status not in ('planned','in_development','pilot','available','retired')
     or pg_catalog.char_length(pg_catalog.btrim(coalesce(p_version,''))) not between 1 and 40
     or pg_catalog.char_length(coalesce(p_description,'')) > 2000 then
    raise exception 'invalid product details' using errcode = '22023';
  end if;
  insert into commercial.products(code,name,description,product_kind,lifecycle_status,version)
  values(p_code,pg_catalog.btrim(p_name),coalesce(p_description,''),p_product_kind,p_lifecycle_status,pg_catalog.btrim(p_version))
  returning id into v_id;
  insert into commercial.audit_log(actor_user_id,action,entity_table,entity_id,metadata)
  values(auth.uid(),'product_created','products',v_id,
    pg_catalog.jsonb_build_object('code',p_code,'name',pg_catalog.btrim(p_name),'lifecycle_status',p_lifecycle_status));
  return v_id;
end;
$$;

create or replace function public.commercial_owner_update_product(
  p_product_id uuid,
  p_name text,
  p_description text,
  p_product_kind text,
  p_lifecycle_status text,
  p_version text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare v_before jsonb; v_after jsonb;
begin
  if not private.is_platform_admin() then
    raise exception 'platform owner permission required' using errcode = '42501';
  end if;
  if pg_catalog.char_length(pg_catalog.btrim(coalesce(p_name,''))) not between 2 and 120
     or p_product_kind is null or p_product_kind not in ('platform','module','standalone','bundle','integration')
     or p_lifecycle_status is null or p_lifecycle_status not in ('planned','in_development','pilot','available','retired')
     or pg_catalog.char_length(pg_catalog.btrim(coalesce(p_version,''))) not between 1 and 40
     or pg_catalog.char_length(coalesce(p_description,'')) > 2000 then
    raise exception 'invalid product details' using errcode = '22023';
  end if;
  select pg_catalog.jsonb_build_object('name',name,'description',description,'product_kind',product_kind,
    'lifecycle_status',lifecycle_status,'version',version)
  into v_before from commercial.products where id=p_product_id for update;
  if not found then raise exception 'product not found' using errcode = '22023'; end if;
  update commercial.products set name=pg_catalog.btrim(p_name),description=coalesce(p_description,''),
    product_kind=p_product_kind,lifecycle_status=p_lifecycle_status,version=pg_catalog.btrim(p_version),
    updated_at=now() where id=p_product_id;
  v_after:=pg_catalog.jsonb_build_object('name',pg_catalog.btrim(p_name),'description',coalesce(p_description,''),
    'product_kind',p_product_kind,'lifecycle_status',p_lifecycle_status,'version',pg_catalog.btrim(p_version));
  insert into commercial.audit_log(actor_user_id,action,entity_table,entity_id,metadata)
  values(auth.uid(),'product_updated','products',p_product_id,
    pg_catalog.jsonb_build_object('before',v_before,'after',v_after));
end;
$$;

create or replace function public.commercial_owner_update_product_plan(
  p_plan_id uuid,
  p_name text,
  p_currency text,
  p_price numeric,
  p_billing_period text,
  p_is_active boolean
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare v_before jsonb; v_product_id uuid; v_after jsonb;
begin
  if not private.is_platform_admin() then
    raise exception 'platform owner permission required' using errcode = '42501';
  end if;
  if pg_catalog.char_length(pg_catalog.btrim(coalesce(p_name,''))) not between 2 and 120
     or p_currency is null or p_currency !~ '^[A-Z]{3}$'
     or p_price is null or p_price < 0
     or p_billing_period is null or p_billing_period not in ('monthly','quarterly','yearly','one_time','custom')
     or p_is_active is null then
    raise exception 'invalid product plan details' using errcode = '22023';
  end if;
  select pg_catalog.jsonb_build_object('name',pp.name,'currency',pp.currency,'price',pp.price,
    'billing_period',pp.billing_period,'is_active',pp.is_active),pp.product_id
  into v_before,v_product_id
  from commercial.product_plans pp where pp.id=p_plan_id for update;
  if not found then raise exception 'product plan not found' using errcode = '22023'; end if;
  update commercial.product_plans set name=pg_catalog.btrim(p_name),currency=p_currency,
    price=pg_catalog.round(p_price,2),billing_period=p_billing_period,is_active=p_is_active,
    updated_at=now() where id=p_plan_id;
  v_after:=pg_catalog.jsonb_build_object('name',pg_catalog.btrim(p_name),'currency',p_currency,
    'price',pg_catalog.round(p_price,2),'billing_period',p_billing_period,'is_active',p_is_active);
  insert into commercial.audit_log(actor_user_id,action,entity_table,entity_id,metadata)
  values(auth.uid(),'product_plan_updated','product_plans',p_plan_id,
    pg_catalog.jsonb_build_object('product_id',v_product_id,'before',v_before,'after',v_after));
end;
$$;

create or replace function public.commercial_owner_dashboard()
returns jsonb language plpgsql security definer set search_path = ''
as $$
declare v_result jsonb;
begin
  if not private.is_platform_admin() then
    raise exception 'platform owner permission required' using errcode = '42501';
  end if;
  select pg_catalog.jsonb_build_object(
    'resellers',coalesce((
      select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
        'id',r.id,'owner_user_id',r.owner_user_id,'legal_name',r.legal_name,'status',r.status,
        'collection_mode',r.collection_mode,'contract_starts_at',r.contract_starts_at,
        'contract_ends_at',r.contract_ends_at,'created_at',r.created_at,
        'grants',coalesce((select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
          'id',g.id,'product_id',g.product_id,'product_name',p.name,'product_code',p.code,
          'product_status',p.lifecycle_status,'max_business_tenants',g.max_business_tenants,
          'max_discount_percent',g.max_discount_percent,'may_set_customer_price',g.may_set_customer_price,
          'valid_from',g.valid_from,'valid_until',g.valid_until,'revoked_at',g.revoked_at
        ) order by g.valid_from desc) from commercial.reseller_product_grants g
          join commercial.products p on p.id=g.product_id where g.reseller_id=r.id),'[]'::jsonb),
        'tenant_count',(select pg_catalog.count(*) from commercial.business_tenants t where t.reseller_id=r.id)
      ) order by r.created_at desc) from commercial.resellers r
    ),'[]'::jsonb),
    'products',coalesce((
      select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
        'id',p.id,'code',p.code,'name',p.name,'description',p.description,
        'product_kind',p.product_kind,'version',p.version,'lifecycle_status',p.lifecycle_status,
        'plans',coalesce((select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
          'id',pp.id,'code',pp.code,'name',pp.name,'price',pp.price,'currency',pp.currency,
          'billing_period',pp.billing_period,'is_active',pp.is_active
        ) order by pp.price,pp.created_at) from commercial.product_plans pp where pp.product_id=p.id),'[]'::jsonb)
      ) order by p.name) from commercial.products p
    ),'[]'::jsonb)
  ) into v_result;
  return v_result;
end;
$$;

revoke all on function public.commercial_owner_create_product(text,text,text,text,text,text) from public,anon,authenticated;
revoke all on function public.commercial_owner_update_product(uuid,text,text,text,text,text) from public,anon,authenticated;
revoke all on function public.commercial_owner_update_product_plan(uuid,text,text,numeric,text,boolean) from public,anon,authenticated;
revoke all on function public.commercial_owner_dashboard() from public,anon,authenticated;
grant execute on function public.commercial_owner_create_product(text,text,text,text,text,text) to authenticated;
grant execute on function public.commercial_owner_update_product(uuid,text,text,text,text,text) to authenticated;
grant execute on function public.commercial_owner_update_product_plan(uuid,text,text,numeric,text,boolean) to authenticated;
grant execute on function public.commercial_owner_dashboard() to authenticated;

commit;
