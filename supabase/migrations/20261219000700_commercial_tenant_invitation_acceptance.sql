-- Commercial tenant invitation acceptance (draft on release branch only).
-- An invited user may activate only their own pending membership.

create or replace function public.commercial_accept_tenant_invitation(
  p_tenant_id uuid,
  p_membership_id uuid
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_actor uuid := (select auth.uid());
  v_role text;
begin
  if v_actor is null then
    raise exception 'Authentication required';
  end if;
  if p_tenant_id is null or p_membership_id is null then
    raise exception 'Tenant and membership IDs are required';
  end if;

  perform 1 from public.commercial_tenants t
  where t.id = p_tenant_id and t.lifecycle_status not in ('suspended','closed')
  for update;
  if not found then
    raise exception 'Tenant not found or not eligible';
  end if;

  select m.member_role into v_role
  from public.commercial_tenant_memberships m
  where m.id = p_membership_id
    and m.tenant_id = p_tenant_id
    and m.user_id = v_actor
    and m.membership_status = 'invited'
  for update;
  if not found then
    raise exception 'No pending invitation exists for this account';
  end if;

  update public.commercial_tenant_memberships
  set membership_status = 'active',
      activated_at = now(),
      updated_at = now()
  where id = p_membership_id
    and tenant_id = p_tenant_id
    and user_id = v_actor
    and membership_status = 'invited';

  if not found then
    raise exception 'Invitation could not be activated';
  end if;

  insert into public.commercial_tenant_audit_log
    (tenant_id,actor_user_id,action_code,entity_type,entity_id,details)
  values
    (p_tenant_id,v_actor,'member.invitation_accepted',
     'commercial_tenant_membership',p_membership_id::text,
     jsonb_build_object('member_role',v_role));

  return true;
end;
$function$;

revoke all on function public.commercial_accept_tenant_invitation(uuid,uuid) from public, anon, authenticated;
grant execute on function public.commercial_accept_tenant_invitation(uuid,uuid) to authenticated;
