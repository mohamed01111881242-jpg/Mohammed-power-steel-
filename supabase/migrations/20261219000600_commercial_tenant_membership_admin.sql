-- Commercial tenant membership administration (draft on release branch only).
-- Supports adding an already-registered account as an invited member.
-- This does NOT send email or create an auth invitation; delivery is a separate workflow.

create or replace function public.commercial_admin_add_existing_member(
  p_tenant_id uuid,
  p_user_id uuid,
  p_member_role text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_actor uuid := (select auth.uid());
  v_tenant_owner uuid;
  v_actor_is_platform_owner boolean;
  v_actor_role text;
  v_membership_id uuid;
begin
  if v_actor is null then
    raise exception 'Authentication required';
  end if;
  if p_tenant_id is null or p_user_id is null then
    raise exception 'Tenant and user IDs are required';
  end if;
  if p_member_role not in (
    'company_admin','supervisor','support_agent',
    'merchant_manager','merchant_staff','courier','finance_viewer'
  ) then
    raise exception 'Role is not assignable through this operation';
  end if;
  if not exists (select 1 from auth.users u where u.id = p_user_id) then
    raise exception 'User must already have a registered account';
  end if;

  select t.owner_user_id into v_tenant_owner
  from public.commercial_tenants t
  where t.id = p_tenant_id
    and t.lifecycle_status not in ('suspended','closed')
  for update;
  if not found then
    raise exception 'Tenant not found or not eligible';
  end if;

  v_actor_is_platform_owner := coalesce(private.is_platform_admin(), false);
  if not v_actor_is_platform_owner then
    select m.member_role into v_actor_role
    from public.commercial_tenant_memberships m
    where m.tenant_id = p_tenant_id
      and m.user_id = v_actor
      and m.membership_status = 'active'
      and m.member_role in ('tenant_owner','company_admin');

    if v_actor_role is null then
      raise exception 'Tenant owner or company administrator permission required';
    end if;
    if p_member_role = 'company_admin' then
      raise exception 'Only the platform owner can appoint a company administrator';
    end if;
  end if;

  if p_user_id = v_tenant_owner then
    raise exception 'Tenant owner is managed through the tenant ownership process';
  end if;
  if exists (
    select 1 from public.commercial_tenant_memberships m
    where m.tenant_id = p_tenant_id and m.user_id = p_user_id
  ) then
    raise exception 'This account already has a membership record; use the membership update workflow';
  end if;

  insert into public.commercial_tenant_memberships
    (tenant_id,user_id,member_role,membership_status,invited_by)
  values
    (p_tenant_id,p_user_id,p_member_role,'invited',v_actor)
  returning id into v_membership_id;

  insert into public.commercial_tenant_audit_log
    (tenant_id,actor_user_id,action_code,entity_type,entity_id,details)
  values
    (p_tenant_id,v_actor,'member.invited','commercial_tenant_membership',v_membership_id::text,
     jsonb_build_object('target_user_id',p_user_id,'member_role',p_member_role,
                        'membership_status','invited'));

  return v_membership_id;
end;
$function$;

create or replace function public.commercial_admin_update_member_role(
  p_tenant_id uuid,
  p_membership_id uuid,
  p_new_role text
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_actor uuid := (select auth.uid());
  v_target_user uuid;
  v_old_role text;
  v_actor_role text;
  v_platform_owner boolean;
begin
  if v_actor is null then
    raise exception 'Authentication required';
  end if;
  if p_tenant_id is null or p_membership_id is null then
    raise exception 'Tenant and membership IDs are required';
  end if;
  if p_new_role not in (
    'company_admin','supervisor','support_agent',
    'merchant_manager','merchant_staff','courier','finance_viewer'
  ) then
    raise exception 'Role is not assignable through this operation';
  end if;

  perform 1 from public.commercial_tenants t
  where t.id = p_tenant_id and t.lifecycle_status not in ('suspended','closed')
  for update;
  if not found then
    raise exception 'Tenant not found or not eligible';
  end if;

  v_platform_owner := coalesce(private.is_platform_admin(), false);
  if not v_platform_owner then
    select m.member_role into v_actor_role
    from public.commercial_tenant_memberships m
    where m.tenant_id = p_tenant_id and m.user_id = v_actor
      and m.membership_status = 'active'
      and m.member_role in ('tenant_owner','company_admin');
    if v_actor_role is null then
      raise exception 'Tenant owner or company administrator permission required';
    end if;
    if p_new_role = 'company_admin' then
      raise exception 'Only the platform owner can appoint a company administrator';
    end if;
  end if;

  select m.user_id,m.member_role into v_target_user,v_old_role
  from public.commercial_tenant_memberships m
  where m.id = p_membership_id and m.tenant_id = p_tenant_id
  for update;
  if not found then
    raise exception 'Membership not found in this tenant';
  end if;
  if v_old_role = 'tenant_owner' then
    raise exception 'Tenant owner role cannot be changed here';
  end if;
  if v_old_role = 'company_admin' and not v_platform_owner then
    raise exception 'Only the platform owner can change a company administrator';
  end if;

  update public.commercial_tenant_memberships
  set member_role = p_new_role, updated_at = now()
  where id = p_membership_id and tenant_id = p_tenant_id;

  insert into public.commercial_tenant_audit_log
    (tenant_id,actor_user_id,action_code,entity_type,entity_id,details)
  values
    (p_tenant_id,v_actor,'member.role_changed','commercial_tenant_membership',p_membership_id::text,
     jsonb_build_object('target_user_id',v_target_user,'old_role',v_old_role,'new_role',p_new_role));

  return true;
end;
$function$;

create or replace function public.commercial_admin_revoke_member(
  p_tenant_id uuid,
  p_membership_id uuid,
  p_reason text
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_actor uuid := (select auth.uid());
  v_target_user uuid;
  v_target_role text;
  v_actor_role text;
  v_platform_owner boolean;
begin
  if v_actor is null then
    raise exception 'Authentication required';
  end if;
  if p_tenant_id is null or p_membership_id is null then
    raise exception 'Tenant and membership IDs are required';
  end if;
  if p_reason is null or char_length(trim(p_reason)) not between 3 and 500 then
    raise exception 'A revocation reason between 3 and 500 characters is required';
  end if;

  perform 1 from public.commercial_tenants t
  where t.id = p_tenant_id and t.lifecycle_status not in ('suspended','closed')
  for update;
  if not found then
    raise exception 'Tenant not found or not eligible';
  end if;

  v_platform_owner := coalesce(private.is_platform_admin(), false);
  if not v_platform_owner then
    select m.member_role into v_actor_role
    from public.commercial_tenant_memberships m
    where m.tenant_id = p_tenant_id and m.user_id = v_actor
      and m.membership_status = 'active'
      and m.member_role in ('tenant_owner','company_admin');
    if v_actor_role is null then
      raise exception 'Tenant owner or company administrator permission required';
    end if;
  end if;

  select m.user_id,m.member_role into v_target_user,v_target_role
  from public.commercial_tenant_memberships m
  where m.id = p_membership_id and m.tenant_id = p_tenant_id
  for update;
  if not found then
    raise exception 'Membership not found in this tenant';
  end if;
  if v_target_role = 'tenant_owner' then
    raise exception 'Tenant owner membership cannot be revoked here';
  end if;
  if v_target_role = 'company_admin' and not v_platform_owner then
    raise exception 'Only the platform owner can revoke a company administrator';
  end if;

  update public.commercial_tenant_memberships
  set membership_status = 'revoked', updated_at = now()
  where id = p_membership_id and tenant_id = p_tenant_id
    and membership_status <> 'revoked';

  if not found then
    raise exception 'Membership is already revoked';
  end if;

  insert into public.commercial_tenant_audit_log
    (tenant_id,actor_user_id,action_code,entity_type,entity_id,details)
  values
    (p_tenant_id,v_actor,'member.revoked','commercial_tenant_membership',p_membership_id::text,
     jsonb_build_object('target_user_id',v_target_user,'target_role',v_target_role,
                        'reason',trim(p_reason)));

  return true;
end;
$function$;

revoke all on function public.commercial_admin_add_existing_member(uuid,uuid,text) from public, anon, authenticated;
revoke all on function public.commercial_admin_update_member_role(uuid,uuid,text) from public, anon, authenticated;
revoke all on function public.commercial_admin_revoke_member(uuid,uuid,text) from public, anon, authenticated;
grant execute on function public.commercial_admin_add_existing_member(uuid,uuid,text) to authenticated;
grant execute on function public.commercial_admin_update_member_role(uuid,uuid,text) to authenticated;
grant execute on function public.commercial_admin_revoke_member(uuid,uuid,text) to authenticated;
