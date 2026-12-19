-- Commercial tenant administration RPCs (draft on release branch only).
-- Authorization is delegated to the existing private.is_platform_admin() helper.
-- That helper requires the platform-owner allowlist check AND a row in platform_admins.
-- No direct table grants or client-controlled role claims are used.

create or replace function public.commercial_admin_create_tenant(
  p_tenant_key text,
  p_display_name text,
  p_tenant_kind text,
  p_owner_user_id uuid
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_actor uuid := (select auth.uid());
  v_tenant_id uuid;
begin
  if v_actor is null then
    raise exception 'Authentication required';
  end if;
  if not coalesce(private.is_platform_admin(), false) then
    raise exception 'Platform owner permission required';
  end if;
  if p_tenant_key is null or p_tenant_key !~ '^[a-z0-9][a-z0-9-]{2,47}$' then
    raise exception 'Invalid tenant key';
  end if;
  if p_display_name is null or char_length(trim(p_display_name)) not between 2 and 120 then
    raise exception 'Invalid tenant display name';
  end if;
  if p_tenant_kind not in ('direct_company','reseller') then
    raise exception 'Invalid tenant kind';
  end if;
  if p_owner_user_id is null or not exists (
    select 1 from auth.users u where u.id = p_owner_user_id
  ) then
    raise exception 'A valid existing owner account is required';
  end if;

  insert into public.commercial_tenants
    (tenant_key, display_name, tenant_kind, lifecycle_status, owner_user_id, created_by)
  values
    (p_tenant_key, trim(p_display_name), p_tenant_kind, 'draft', p_owner_user_id, v_actor)
  returning id into v_tenant_id;

  insert into public.commercial_tenant_memberships
    (tenant_id, user_id, member_role, membership_status, invited_by, activated_at)
  values
    (v_tenant_id, p_owner_user_id, 'tenant_owner', 'active', v_actor, now());

  insert into public.commercial_tenant_audit_log
    (tenant_id, actor_user_id, action_code, entity_type, entity_id, details)
  values
    (v_tenant_id, v_actor, 'tenant.created', 'commercial_tenant', v_tenant_id::text,
     jsonb_build_object('tenant_kind', p_tenant_kind, 'tenant_key', p_tenant_key,
                        'owner_user_id', p_owner_user_id));

  return v_tenant_id;
end;
$function$;

create or replace function public.commercial_admin_assign_reseller(
  p_reseller_tenant_id uuid,
  p_client_tenant_id uuid,
  p_collection_method text,
  p_reseller_commission_bps integer
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_actor uuid := (select auth.uid());
  v_assignment_id uuid;
begin
  if v_actor is null then
    raise exception 'Authentication required';
  end if;
  if not coalesce(private.is_platform_admin(), false) then
    raise exception 'Platform owner permission required';
  end if;
  if p_reseller_tenant_id is null or p_client_tenant_id is null
     or p_reseller_tenant_id = p_client_tenant_id then
    raise exception 'Two different tenant IDs are required';
  end if;
  if p_collection_method not in ('platform_direct','reseller_collects','manual_invoice') then
    raise exception 'Invalid collection method';
  end if;
  if p_reseller_commission_bps is null or p_reseller_commission_bps not between 0 and 10000 then
    raise exception 'Commission must be between 0 and 10000 basis points';
  end if;
  if not exists (
    select 1 from public.commercial_tenants r
    where r.id = p_reseller_tenant_id and r.tenant_kind = 'reseller'
      and r.lifecycle_status not in ('suspended','closed')
  ) then
    raise exception 'Reseller tenant not found or not eligible';
  end if;
  if not exists (
    select 1 from public.commercial_tenants c
    where c.id = p_client_tenant_id and c.tenant_kind = 'direct_company'
      and c.lifecycle_status not in ('suspended','closed')
  ) then
    raise exception 'Client tenant not found or not eligible';
  end if;
  if exists (
    select 1 from public.commercial_reseller_assignments a
    where a.client_tenant_id = p_client_tenant_id
      and a.assignment_status in ('pending','active','paused')
  ) then
    raise exception 'Client already has a current reseller assignment';
  end if;

  insert into public.commercial_reseller_assignments
    (reseller_tenant_id, client_tenant_id, assignment_status,
     collection_method, reseller_commission_bps, assigned_by)
  values
    (p_reseller_tenant_id, p_client_tenant_id, 'pending',
     p_collection_method, p_reseller_commission_bps, v_actor)
  returning id into v_assignment_id;

  insert into public.commercial_tenant_audit_log
    (tenant_id, actor_user_id, action_code, entity_type, entity_id, details)
  values
    (p_client_tenant_id, v_actor, 'reseller.assignment_created',
     'commercial_reseller_assignment', v_assignment_id::text,
     jsonb_build_object('reseller_tenant_id', p_reseller_tenant_id,
                        'collection_method', p_collection_method,
                        'reseller_commission_bps', p_reseller_commission_bps));

  return v_assignment_id;
end;
$function$;

revoke all on function public.commercial_admin_create_tenant(text,text,text,uuid) from public, anon, authenticated;
revoke all on function public.commercial_admin_assign_reseller(uuid,uuid,text,integer) from public, anon, authenticated;
grant execute on function public.commercial_admin_create_tenant(text,text,text,uuid) to authenticated;
grant execute on function public.commercial_admin_assign_reseller(uuid,uuid,text,integer) to authenticated;
