-- Owner controls for reseller contracts, permission grant versioning and audit trail.
begin;

create or replace function public.commercial_owner_update_reseller_contract(
  p_reseller_id uuid,
  p_legal_name text,
  p_contract_starts_at timestamptz,
  p_contract_ends_at timestamptz
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare v_row commercial.resellers%rowtype;
begin
  if not private.is_platform_admin() then
    raise exception 'platform owner permission required' using errcode='42501';
  end if;
  if p_legal_name is null or char_length(btrim(p_legal_name)) not between 2 and 180
     or (p_contract_ends_at is not null and p_contract_starts_at is not null and p_contract_ends_at <= p_contract_starts_at) then
    raise exception 'invalid reseller name or contract dates' using errcode='22023';
  end if;
  select * into v_row from commercial.resellers where id=p_reseller_id for update;
  if not found then raise exception 'reseller not found' using errcode='22023'; end if;
  if v_row.status='terminated' then
    raise exception 'terminated reseller contract is immutable; create a new reseller contract' using errcode='22023';
  end if;
  update commercial.resellers
  set legal_name=btrim(p_legal_name), contract_starts_at=p_contract_starts_at,
      contract_ends_at=p_contract_ends_at, updated_at=now()
  where id=p_reseller_id;
  insert into commercial.audit_log(actor_user_id,action,entity_table,entity_id,metadata)
  values(auth.uid(),'reseller_contract_updated','resellers',p_reseller_id,
    pg_catalog.jsonb_build_object(
      'before',pg_catalog.jsonb_build_object('legal_name',v_row.legal_name,'contract_starts_at',v_row.contract_starts_at,'contract_ends_at',v_row.contract_ends_at),
      'after',pg_catalog.jsonb_build_object('legal_name',btrim(p_legal_name),'contract_starts_at',p_contract_starts_at,'contract_ends_at',p_contract_ends_at)
    ));
end;
$$;

create or replace function public.commercial_owner_replace_reseller_product_grant(
  p_grant_id uuid,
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
  v_old commercial.reseller_product_grants%rowtype;
  v_new_id uuid;
  v_from timestamptz;
begin
  if not private.is_platform_admin() then
    raise exception 'platform owner permission required' using errcode='42501';
  end if;
  if p_max_business_tenants is null or p_max_business_tenants < 0
     or p_max_discount_percent is null or p_max_discount_percent not between 0 and 100
     or p_may_set_customer_price is null then
    raise exception 'invalid reseller grant limits' using errcode='22023';
  end if;
  select * into v_old from commercial.reseller_product_grants where id=p_grant_id for update;
  if not found or v_old.revoked_at is not null then
    raise exception 'active product grant not found' using errcode='22023';
  end if;
  if not exists(select 1 from commercial.resellers r where r.id=v_old.reseller_id and r.status <> 'terminated') then
    raise exception 'reseller not found or terminated' using errcode='22023';
  end if;
  if not exists(select 1 from commercial.products p where p.id=v_old.product_id and p.lifecycle_status <> 'retired') then
    raise exception 'product is retired or missing' using errcode='22023';
  end if;
  v_from := greatest(coalesce(p_valid_from,now()),v_old.valid_from + interval '1 microsecond');
  if p_valid_until is not null and p_valid_until <= v_from then
    raise exception 'grant end must be after its effective start' using errcode='22023';
  end if;

  update commercial.reseller_product_grants
  set revoked_at=now(),revoked_by=auth.uid(),revocation_reason='Replaced by a new owner-issued grant'
  where id=p_grant_id;

  insert into commercial.reseller_product_grants(
    reseller_id,product_id,max_business_tenants,max_discount_percent,
    may_set_customer_price,valid_from,valid_until,granted_by
  ) values(
    v_old.reseller_id,v_old.product_id,p_max_business_tenants,p_max_discount_percent,
    p_may_set_customer_price,v_from,p_valid_until,auth.uid()
  ) returning id into v_new_id;

  insert into commercial.audit_log(actor_user_id,action,entity_table,entity_id,metadata)
  values(auth.uid(),'reseller_product_grant_replaced','reseller_product_grants',v_new_id,
    pg_catalog.jsonb_build_object('replaced_grant_id',p_grant_id,'reseller_id',v_old.reseller_id,
      'product_id',v_old.product_id,'max_business_tenants',p_max_business_tenants,
      'max_discount_percent',p_max_discount_percent,'may_set_customer_price',p_may_set_customer_price,
      'valid_from',v_from,'valid_until',p_valid_until));
  return v_new_id;
end;
$$;

create or replace function public.commercial_owner_set_reseller_status(
  p_reseller_id uuid,
  p_status text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare v_row commercial.resellers%rowtype;
begin
  if not private.is_platform_admin() then raise exception 'platform owner permission required' using errcode='42501'; end if;
  if p_status is null or p_status not in ('active','suspended','terminated') then
    raise exception 'invalid reseller status transition' using errcode='22023';
  end if;
  select * into v_row from commercial.resellers where id=p_reseller_id for update;
  if not found then raise exception 'reseller not found' using errcode='22023'; end if;
  if v_row.status='terminated' and p_status<>'terminated' then
    raise exception 'terminated reseller cannot be reactivated; create a new contract' using errcode='22023';
  end if;
  if p_status='active' and ((v_row.contract_starts_at is not null and v_row.contract_starts_at>now())
     or (v_row.contract_ends_at is not null and v_row.contract_ends_at<=now())) then
    raise exception 'reseller contract is outside its active window' using errcode='22023';
  end if;
  update commercial.resellers set status=p_status,updated_at=now() where id=p_reseller_id;
  insert into commercial.audit_log(actor_user_id,action,entity_table,entity_id,metadata)
  values(auth.uid(),'reseller_status_changed','resellers',p_reseller_id,
    pg_catalog.jsonb_build_object('before',v_row.status,'after',p_status));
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
declare v_old text;
begin
  if not private.is_platform_admin() then raise exception 'platform owner permission required' using errcode='42501'; end if;
  if p_collection_mode is null or p_collection_mode not in ('central','reseller') then
    raise exception 'invalid collection mode' using errcode='22023';
  end if;
  select collection_mode into v_old from commercial.resellers
  where id=p_reseller_id and status <> 'terminated' for update;
  if not found then raise exception 'reseller not found or terminated' using errcode='22023'; end if;
  update commercial.resellers set collection_mode=p_collection_mode,updated_at=now() where id=p_reseller_id;
  insert into commercial.audit_log(actor_user_id,action,entity_table,entity_id,metadata)
  values(auth.uid(),'reseller_collection_mode_changed','resellers',p_reseller_id,
    pg_catalog.jsonb_build_object('before',v_old,'after',p_collection_mode,
      'applies_to','future licenses only'));
end;
$$;

create or replace function public.commercial_owner_revoke_reseller_product_grant(
  p_grant_id uuid,
  p_reason text default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare v_grant commercial.reseller_product_grants%rowtype;
begin
  if not private.is_platform_admin() then raise exception 'platform owner permission required' using errcode='42501'; end if;
  update commercial.reseller_product_grants
  set revoked_at=now(),revoked_by=auth.uid(),revocation_reason=nullif(btrim(coalesce(p_reason,'')),'')
  where id=p_grant_id and revoked_at is null
  returning * into v_grant;
  if not found then raise exception 'active product grant not found' using errcode='22023'; end if;
  insert into commercial.audit_log(actor_user_id,action,entity_table,entity_id,metadata)
  values(auth.uid(),'reseller_product_grant_revoked','reseller_product_grants',p_grant_id,
    pg_catalog.jsonb_build_object('reseller_id',v_grant.reseller_id,'product_id',v_grant.product_id,
      'reason',v_grant.revocation_reason));
end;
$$;

revoke all on function public.commercial_owner_update_reseller_contract(uuid,text,timestamptz,timestamptz) from public,anon,authenticated;
revoke all on function public.commercial_owner_replace_reseller_product_grant(uuid,integer,numeric,boolean,timestamptz,timestamptz) from public,anon,authenticated;
grant execute on function public.commercial_owner_update_reseller_contract(uuid,text,timestamptz,timestamptz) to authenticated;
grant execute on function public.commercial_owner_replace_reseller_product_grant(uuid,integer,numeric,boolean,timestamptz,timestamptz) to authenticated;

commit;
