-- Owner controls for commercial tenant licenses and auditable tenant lifecycle changes.
-- Feature branch only. Run against an isolated database before any production rollout.
begin;

create or replace function public.commercial_owner_update_license(
  p_license_id uuid,
  p_status text,
  p_starts_at timestamptz,
  p_ends_at timestamptz,
  p_grace_ends_at timestamptz
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_license commercial.tenant_licenses%rowtype;
  v_tenant_status text;
  v_before jsonb;
  v_after jsonb;
begin
  if not private.is_platform_admin() then
    raise exception 'platform owner permission required' using errcode = '42501';
  end if;
  if p_status is null or p_status not in ('pending','trialing','active','grace','suspended','expired','cancelled') then
    raise exception 'invalid license status' using errcode = '22023';
  end if;
  if p_ends_at is not null and p_starts_at is not null and p_ends_at <= p_starts_at then
    raise exception 'license end must be after start' using errcode = '22023';
  end if;
  if p_grace_ends_at is not null and (p_ends_at is null or p_grace_ends_at < p_ends_at) then
    raise exception 'grace end must be on or after license end' using errcode = '22023';
  end if;

  select * into v_license
  from commercial.tenant_licenses
  where id = p_license_id
  for update;
  if not found then
    raise exception 'license not found' using errcode = '22023';
  end if;

  select t.status into v_tenant_status
  from commercial.business_tenants t
  where t.id = v_license.tenant_id
  for update;

  if v_license.status in ('cancelled','expired') and p_status not in (v_license.status) then
    raise exception 'cancelled or expired licenses cannot be reactivated; issue a new license' using errcode = '22023';
  end if;
  if v_tenant_status <> 'active' and p_status in ('trialing','active','grace') then
    raise exception 'company must be active before activating its license' using errcode = '22023';
  end if;

  v_before := pg_catalog.jsonb_build_object(
    'status',v_license.status,'starts_at',v_license.starts_at,
    'ends_at',v_license.ends_at,'grace_ends_at',v_license.grace_ends_at
  );

  update commercial.tenant_licenses
  set status=p_status, starts_at=p_starts_at, ends_at=p_ends_at,
      grace_ends_at=p_grace_ends_at, updated_at=now()
  where id=p_license_id;

  v_after := pg_catalog.jsonb_build_object(
    'status',p_status,'starts_at',p_starts_at,
    'ends_at',p_ends_at,'grace_ends_at',p_grace_ends_at
  );
  insert into commercial.audit_log(actor_user_id,action,entity_table,entity_id,metadata)
  values(auth.uid(),'license_updated','tenant_licenses',p_license_id,
    pg_catalog.jsonb_build_object('before',v_before,'after',v_after,'tenant_id',v_license.tenant_id));
end;
$$;

create or replace function public.commercial_owner_set_tenant_status(
  p_tenant_id uuid,
  p_status text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_current text;
begin
  if not private.is_platform_admin() then
    raise exception 'platform owner permission required' using errcode = '42501';
  end if;
  if p_status is null or p_status not in ('pending','active','suspended','closed') then
    raise exception 'invalid tenant status' using errcode = '22023';
  end if;

  select t.status into v_current
  from commercial.business_tenants t
  where t.id=p_tenant_id
  for update;
  if not found then
    raise exception 'company not found' using errcode = '22023';
  end if;
  if v_current='closed' and p_status<>'closed' then
    raise exception 'closed company cannot be reactivated; create a new commercial record' using errcode = '22023';
  end if;

  update commercial.business_tenants
  set status=p_status,updated_at=now()
  where id=p_tenant_id;

  if p_status='suspended' then
    update commercial.tenant_licenses
    set status='suspended',updated_at=now()
    where tenant_id=p_tenant_id and status in ('pending','trialing','active','grace');
  elsif p_status='closed' then
    update commercial.tenant_licenses
    set status='cancelled',updated_at=now()
    where tenant_id=p_tenant_id and status in ('pending','trialing','active','grace','suspended');
  end if;

  insert into commercial.audit_log(actor_user_id,action,entity_table,entity_id,metadata)
  values(auth.uid(),'tenant_status_changed','business_tenants',p_tenant_id,
    pg_catalog.jsonb_build_object('before',pg_catalog.jsonb_build_object('status',v_current),
      'after',pg_catalog.jsonb_build_object('status',p_status)));
end;
$$;

revoke all on function public.commercial_owner_update_license(uuid,text,timestamptz,timestamptz,timestamptz) from public,anon,authenticated;
grant execute on function public.commercial_owner_update_license(uuid,text,timestamptz,timestamptz,timestamptz) to authenticated;
revoke all on function public.commercial_owner_set_tenant_status(uuid,text) from public,anon,authenticated;
grant execute on function public.commercial_owner_set_tenant_status(uuid,text) to authenticated;

commit;
