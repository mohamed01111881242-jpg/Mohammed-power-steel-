-- Owner direct-company onboarding and tenant lifecycle controls.
-- Feature branch only. Do not apply to production before isolated DB/RLS tests.

begin;

create or replace function public.commercial_owner_create_direct_tenant_for_email(
  p_display_name text,
  p_owner_email text,
  p_contact_phone text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_owner_user_id uuid;
  v_tenant_id uuid;
  v_email text := lower(btrim(coalesce(p_owner_email,'')));
begin
  if not private.is_platform_admin() then
    raise exception 'platform owner permission required' using errcode = '42501';
  end if;
  if char_length(btrim(coalesce(p_display_name,''))) not between 2 and 180
     or v_email = '' or position('@' in v_email) < 2 then
    raise exception 'valid company name and registered owner email are required' using errcode = '22023';
  end if;

  select u.id into v_owner_user_id
  from auth.users u
  where lower(u.email) = v_email
  order by u.created_at desc
  limit 1;

  if v_owner_user_id is null then
    raise exception 'email is not registered; ask the customer to create a Maaref account first' using errcode = '22023';
  end if;

  insert into commercial.business_tenants(
    display_name, source_type, reseller_id, created_by, status,
    contact_email, contact_phone
  ) values (
    btrim(p_display_name), 'direct', null, auth.uid(), 'pending',
    v_email, nullif(btrim(coalesce(p_contact_phone,'')), '')
  ) returning id into v_tenant_id;

  insert into commercial.tenant_memberships(
    tenant_id, user_id, member_role, membership_status, invited_by, activated_at
  ) values (
    v_tenant_id, v_owner_user_id, 'owner', 'active', auth.uid(), now()
  );

  return v_tenant_id;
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
  if p_status not in ('pending','active','suspended','closed') then
    raise exception 'invalid tenant status' using errcode = '22023';
  end if;

  select t.status into v_current
  from commercial.business_tenants t
  where t.id = p_tenant_id
  for update;

  if not found then
    raise exception 'company not found' using errcode = '22023';
  end if;
  if v_current = 'closed' and p_status <> 'closed' then
    raise exception 'closed company cannot be reactivated; create a new commercial record' using errcode = '22023';
  end if;

  update commercial.business_tenants
  set status = p_status, updated_at = now()
  where id = p_tenant_id;

  -- A suspended/closed tenant must not retain active commercial entitlements.
  -- Reactivating the tenant does not silently reactivate old licenses; the owner
  -- must issue or explicitly restore a license through a separately audited flow.
  if p_status = 'suspended' then
    update commercial.tenant_licenses
    set status = 'suspended', updated_at = now()
    where tenant_id = p_tenant_id
      and status in ('pending','trialing','active','grace');
  elsif p_status = 'closed' then
    update commercial.tenant_licenses
    set status = 'cancelled', updated_at = now()
    where tenant_id = p_tenant_id
      and status in ('pending','trialing','active','grace','suspended');
  end if;
end;
$$;

revoke all on function public.commercial_owner_create_direct_tenant_for_email(text,text,text) from public, anon, authenticated;
revoke all on function public.commercial_owner_set_tenant_status(uuid,text) from public, anon, authenticated;
grant execute on function public.commercial_owner_create_direct_tenant_for_email(text,text,text) to authenticated;
grant execute on function public.commercial_owner_set_tenant_status(uuid,text) to authenticated;

commit;
