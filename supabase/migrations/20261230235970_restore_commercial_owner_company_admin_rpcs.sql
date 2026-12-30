-- Reproducibly provision the commercial owner company directory and lifecycle RPCs.
-- These functions existed in the hosted database but were missing from the migration chain.
create or replace function public.commercial_owner_admin_directory()
returns jsonb
language plpgsql
security definer
set search_path=''
as $function$
declare v_result jsonb;
begin
  if not private.is_platform_admin() then
    raise exception 'platform owner permission required' using errcode='42501';
  end if;
  select pg_catalog.jsonb_build_object(
    'direct_companies',coalesce((
      select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
        'tenant_id',t.id,'display_name',t.display_name,'status',t.status,
        'contact_email',t.contact_email,'contact_phone',t.contact_phone,
        'mapped_organization_id',t.mapped_organization_id,'created_at',t.created_at,
        'licenses',coalesce((
          select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
            'license_id',l.id,'product_id',p.id,'product_code',p.code,
            'product_name',p.name,'product_status',p.lifecycle_status,
            'plan_id',pl.id,'plan_name',pl.name,'license_status',l.status,
            'starts_at',l.starts_at,'ends_at',l.ends_at,'grace_ends_at',l.grace_ends_at,
            'purchased_price',l.purchased_price,'currency',l.currency,
            'collection_mode_snapshot',l.collection_mode_snapshot
          ) order by l.created_at desc)
          from commercial.tenant_licenses l
          join commercial.products p on p.id=l.product_id
          join commercial.product_plans pl on pl.id=l.plan_id and pl.product_id=l.product_id
          where l.tenant_id=t.id
        ),'[]'::jsonb)
      ) order by t.created_at desc)
      from commercial.business_tenants t
      where t.source_type='direct' and t.reseller_id is null
    ),'[]'::jsonb),
    'reseller_companies',coalesce((
      select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
        'tenant_id',t.id,'display_name',t.display_name,'status',t.status,
        'contact_email',t.contact_email,'contact_phone',t.contact_phone,
        'mapped_organization_id',t.mapped_organization_id,'created_at',t.created_at,
        'reseller_id',r.id,'reseller_name',r.legal_name,'reseller_status',r.status,
        'licenses',coalesce((
          select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
            'license_id',l.id,'product_id',p.id,'product_code',p.code,
            'product_name',p.name,'product_status',p.lifecycle_status,
            'plan_id',pl.id,'plan_name',pl.name,'license_status',l.status,
            'starts_at',l.starts_at,'ends_at',l.ends_at,'grace_ends_at',l.grace_ends_at,
            'purchased_price',l.purchased_price,'currency',l.currency,
            'collection_mode_snapshot',l.collection_mode_snapshot
          ) order by l.created_at desc)
          from commercial.tenant_licenses l
          join commercial.products p on p.id=l.product_id
          join commercial.product_plans pl on pl.id=l.plan_id and pl.product_id=l.product_id
          where l.tenant_id=t.id
        ),'[]'::jsonb)
      ) order by t.created_at desc)
      from commercial.business_tenants t
      join commercial.resellers r on r.id=t.reseller_id
      where t.source_type='reseller' and t.reseller_id is not null
    ),'[]'::jsonb),
    'resellers',coalesce((
      select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
        'reseller_id',r.id,'legal_name',r.legal_name,'status',r.status,
        'collection_mode',r.collection_mode,'contract_starts_at',r.contract_starts_at,
        'contract_ends_at',r.contract_ends_at,
        'company_count',(select count(*) from commercial.business_tenants t where t.reseller_id=r.id)
      ) order by r.created_at desc)
      from commercial.resellers r
    ),'[]'::jsonb),
    'products',coalesce((
      select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
        'product_id',p.id,'code',p.code,'name',p.name,'description',p.description,
        'lifecycle_status',p.lifecycle_status,
        'active_licenses',(select count(*) from commercial.tenant_licenses l
          where l.product_id=p.id and l.status in ('trialing','active','grace')),
        'all_licenses',(select count(*) from commercial.tenant_licenses l where l.product_id=p.id)
      ) order by p.name)
      from commercial.products p
    ),'[]'::jsonb)
  ) into v_result;
  return v_result;
end;
$function$;

create or replace function public.commercial_owner_create_direct_tenant_for_email(
  p_display_name text,p_owner_email text,p_contact_phone text default null
)
returns uuid
language plpgsql
security definer
set search_path=''
as $function$
declare
  v_owner_user_id uuid;
  v_tenant_id uuid;
  v_email text:=lower(btrim(coalesce(p_owner_email,'')));
begin
  if not private.is_platform_admin() then
    raise exception 'platform owner permission required' using errcode='42501';
  end if;
  if char_length(btrim(coalesce(p_display_name,''))) not between 2 and 180
     or v_email='' or position('@' in v_email)<2 then
    raise exception 'valid company name and registered owner email are required' using errcode='22023';
  end if;
  select u.id into v_owner_user_id from auth.users u
  where lower(u.email)=v_email order by u.created_at desc limit 1;
  if v_owner_user_id is null then
    raise exception 'email is not registered; ask the customer to create a Maaref account first' using errcode='22023';
  end if;
  insert into commercial.business_tenants(
    display_name,source_type,reseller_id,created_by,status,contact_email,contact_phone
  ) values (
    btrim(p_display_name),'direct',null,auth.uid(),'pending',
    v_email,nullif(btrim(coalesce(p_contact_phone,'')),'')
  ) returning id into v_tenant_id;
  insert into commercial.tenant_memberships(
    tenant_id,user_id,member_role,membership_status,invited_by,activated_at
  ) values(v_tenant_id,v_owner_user_id,'owner','active',auth.uid(),now());
  return v_tenant_id;
end;
$function$;

create or replace function public.commercial_owner_set_tenant_status(p_tenant_id uuid,p_status text)
returns void
language plpgsql
security definer
set search_path=''
as $function$
declare v_current text;
begin
  if not private.is_platform_admin() then
    raise exception 'platform owner permission required' using errcode='42501';
  end if;
  if p_status is null or p_status not in ('pending','active','suspended','closed') then
    raise exception 'invalid tenant status' using errcode='22023';
  end if;
  select t.status into v_current from commercial.business_tenants t
  where t.id=p_tenant_id for update;
  if not found then raise exception 'company not found' using errcode='22023'; end if;
  if v_current='closed' and p_status<>'closed' then
    raise exception 'closed company cannot be reactivated; create a new commercial record' using errcode='22023';
  end if;
  update commercial.business_tenants set status=p_status,updated_at=now() where id=p_tenant_id;
  if p_status='suspended' then
    update commercial.tenant_licenses set status='suspended',updated_at=now()
    where tenant_id=p_tenant_id and status in ('pending','trialing','active','grace');
  elsif p_status='closed' then
    update commercial.tenant_licenses set status='cancelled',updated_at=now()
    where tenant_id=p_tenant_id and status in ('pending','trialing','active','grace','suspended');
  end if;
  insert into commercial.audit_log(actor_user_id,action,entity_table,entity_id,metadata)
  values(auth.uid(),'tenant_status_changed','business_tenants',p_tenant_id,
    pg_catalog.jsonb_build_object('before',pg_catalog.jsonb_build_object('status',v_current),
      'after',pg_catalog.jsonb_build_object('status',p_status)));
end;
$function$;

create or replace function public.commercial_owner_update_license(
  p_license_id uuid,p_status text,p_starts_at timestamptz,p_ends_at timestamptz,p_grace_ends_at timestamptz
)
returns void
language plpgsql
security definer
set search_path=''
as $function$
declare
  v_license commercial.tenant_licenses%rowtype;
  v_tenant_status text;
  v_before jsonb;
  v_after jsonb;
begin
  if not private.is_platform_admin() then
    raise exception 'platform owner permission required' using errcode='42501';
  end if;
  if p_status is null or p_status not in ('pending','trialing','active','grace','suspended','expired','cancelled') then
    raise exception 'invalid license status' using errcode='22023';
  end if;
  if p_ends_at is not null and p_starts_at is not null and p_ends_at<=p_starts_at then
    raise exception 'license end must be after start' using errcode='22023';
  end if;
  if p_grace_ends_at is not null and (p_ends_at is null or p_grace_ends_at<p_ends_at) then
    raise exception 'grace end must be on or after license end' using errcode='22023';
  end if;
  select * into v_license from commercial.tenant_licenses where id=p_license_id for update;
  if not found then raise exception 'license not found' using errcode='22023'; end if;
  select t.status into v_tenant_status from commercial.business_tenants t
  where t.id=v_license.tenant_id for update;
  if v_license.status in ('cancelled','expired') and p_status<>v_license.status then
    raise exception 'cancelled or expired licenses cannot be reactivated; issue a new license' using errcode='22023';
  end if;
  if v_tenant_status is distinct from 'active' and p_status in ('trialing','active','grace') then
    raise exception 'company must be active before activating its license' using errcode='22023';
  end if;
  v_before:=pg_catalog.jsonb_build_object('status',v_license.status,'starts_at',v_license.starts_at,
    'ends_at',v_license.ends_at,'grace_ends_at',v_license.grace_ends_at);
  update commercial.tenant_licenses set status=p_status,starts_at=p_starts_at,ends_at=p_ends_at,
    grace_ends_at=p_grace_ends_at,updated_at=now() where id=p_license_id;
  v_after:=pg_catalog.jsonb_build_object('status',p_status,'starts_at',p_starts_at,
    'ends_at',p_ends_at,'grace_ends_at',p_grace_ends_at);
  insert into commercial.audit_log(actor_user_id,action,entity_table,entity_id,metadata)
  values(auth.uid(),'license_updated','tenant_licenses',p_license_id,
    pg_catalog.jsonb_build_object('before',v_before,'after',v_after,'tenant_id',v_license.tenant_id));
end;
$function$;

revoke all on function public.commercial_owner_admin_directory() from public,anon;
revoke all on function public.commercial_owner_create_direct_tenant_for_email(text,text,text) from public,anon;
revoke all on function public.commercial_owner_set_tenant_status(uuid,text) from public,anon;
revoke all on function public.commercial_owner_update_license(uuid,text,timestamptz,timestamptz,timestamptz) from public,anon;
grant execute on function public.commercial_owner_admin_directory() to authenticated;
grant execute on function public.commercial_owner_create_direct_tenant_for_email(text,text,text) to authenticated;
grant execute on function public.commercial_owner_set_tenant_status(uuid,text) to authenticated;
grant execute on function public.commercial_owner_update_license(uuid,text,timestamptz,timestamptz,timestamptz) to authenticated;
